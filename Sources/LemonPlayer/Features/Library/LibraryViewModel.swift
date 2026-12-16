import Foundation
import Observation
import LemonCore
import LemonGuangya
import LemonMedia
import LemonPersistence
import LemonPlayback

/// 媒体库：扫描网盘视频 → 文件名解析分组 → Bangumi 匹配 → 缓存与展示。
@MainActor
@Observable
final class LibraryViewModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case loaded
        case failed(String)
    }

    /// 媒体库中可见的番剧（不含用户隐藏的）。
    private(set) var series: [LibrarySeries] = []
    /// 被用户隐藏的番剧，可在这里恢复显示。
    private(set) var hiddenSeries: [LibrarySeries] = []
    /// 用户隐藏的番剧 id（按分组 key 持久化，重新扫描后仍然隐藏）。
    private(set) var hiddenKeys: Set<String>
    @ObservationIgnored private var allSeries: [LibrarySeries] = []
    private(set) var recent: [PlaybackProgress] = []
    private(set) var phase: Phase = .idle
    private(set) var statusMessage: String?
    /// 匹配进度（已完成分组 / 总分组），驱动确定性进度条。
    private(set) var scanProgress: ScanProgress?

    struct ScanProgress: Equatable {
        let done: Int
        let total: Int
    }
    /// 上次成功扫描时间（用于界面显示与缓存提示）。
    private(set) var lastScanAt: Date?

    @ObservationIgnored private let session: SessionStore
    @ObservationIgnored private let store = LibraryStore()
    @ObservationIgnored private let progressStore = PlaybackProgressStore()
    @ObservationIgnored private let matchCache = LibraryMatchCache()
    @ObservationIgnored private let bangumi = BangumiClient()
    @ObservationIgnored private let fileService: GuangyaFileService
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    private static let lastScanKey = "lemonplayer.library.lastScan"
    private static let hiddenKeysKey = "lemonplayer.library.hiddenSeries"

    init(session: SessionStore) {
        self.session = session
        self.fileService = GuangyaFileService(identity: session.identity)
        self.lastScanAt = UserDefaults.standard.object(forKey: Self.lastScanKey) as? Date
        hiddenKeys = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenKeysKey) ?? [])
    }

    func loadCached() async {
        allSeries = await store.load()
        applyHiddenFilter()
        if !allSeries.isEmpty {
            phase = .loaded
        }
        await loadRecent()
    }

    func loadRecent() async {
        recent = await progressStore.recent(limit: 12)
    }

    func scan() async {
        guard phase != .scanning else { return }
        phase = .scanning
        let task = Task { await self.performScan() }
        scanTask = task
        await task.value
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
    }

    private func performScan() async {
        statusMessage = "正在枚举网盘目录…"
        scanProgress = nil
        do {
            let media = try await session.authorized { token in
                try await fileService.listAllMedia(
                    // 目录里已有视频时：只把发布目录/季目录当作独立内容扫描，其余子目录视为附属内容
                    isExtrasFolder: { !SeriesFolderResolver.isSeparateRelease($0) },
                    accessToken: token
                )
            }
            if Task.isCancelled {
                phase = .idle
                statusMessage = nil
                scanProgress = nil
                return
            }
            // 根目录请求因网络问题失败时会被当作"没有文件"返回：不要用它覆盖已有的媒体库
            if media.files.isEmpty, media.folders.isEmpty, !allSeries.isEmpty {
                throw LemonError.unknown("扫描没有返回任何文件，已保留现有媒体库")
            }

            // 还原目录树：以最底层非附属目录作为一部番剧（Fonts/OP/ED/SPs 等向上取父目录）
            let folderMap = Dictionary(
                media.folders.map {
                    ($0.id, LibraryFolderNode(id: $0.id, parentID: $0.parentID, name: $0.name))
                },
                uniquingKeysWith: { first, _ in first }
            )
            let videoFiles = media.files.filter { $0.kind == .video }
            statusMessage = "找到 \(videoFiles.count) 个视频（\(media.folders.count) 个目录），正在匹配…"

            let inputs = videoFiles.compactMap { file -> VideoFile? in
                // NCOP/NCED/OP/ED/SPs 等附属视频不算正片
                if SeriesFolderResolver.isNoiseFile(file.name) { return nil }
                if let parent = folderMap[file.parentID], SeriesFolderResolver.isNoiseFolder(parent.name) {
                    return nil
                }
                let resolved = SeriesFolderResolver.resolveSeriesFolder(
                    forFileParent: file.parentID,
                    folders: folderMap
                )
                return VideoFile(
                    id: file.id,
                    name: file.name,
                    parentID: file.parentID,
                    seriesFolderID: resolved?.id,
                    seriesFolderName: resolved?.name
                )
            }
            let client = bangumi
            let tmdb = makeTMDBClient()
            let cache = matchCache
            let (progressStream, progressContinuation) = AsyncStream<(Int, Int)>.makeStream()
            let progressTask = Task { [weak self] in
                for await (done, total) in progressStream {
                    self?.scanProgress = ScanProgress(done: done, total: total)
                    self?.statusMessage = "匹配中 \(done)/\(total)…"
                }
            }

            let built = await LibraryScraper.build(
                files: inputs,
                onProgress: { done, total in progressContinuation.yield((done, total)) }
            ) { title in
                await Self.autoMatch(title: title, client: client, cache: cache, tmdb: tmdb)
            }
            progressContinuation.finish()
            progressTask.cancel()

            if Task.isCancelled {
                phase = .idle
                statusMessage = nil
                scanProgress = nil
                return
            }

            allSeries = built
            applyHiddenFilter()
            await store.save(built)
            lastScanAt = Date()
            UserDefaults.standard.set(lastScanAt, forKey: Self.lastScanKey)
            phase = .loaded
            statusMessage = nil
            scanProgress = nil
        } catch is CancellationError {
            phase = .idle
            statusMessage = nil
            scanProgress = nil
        } catch {
            let lemon = LemonError.wrap(error)
            await DiagnosticsCenter.shared.log(lemon, category: "library")
            phase = .failed(lemon.errorDescription ?? lemon.diagnosticDescription)
        }
    }

    /// 自动匹配：匹配缓存 → Bangumi（罗马音/英文名兜底）→ TMDB。扫描与「恢复自动匹配」共用。
    nonisolated private static func autoMatch(
        title: String,
        client: BangumiClient,
        cache: LibraryMatchCache,
        tmdb: TMDBClient
    ) async -> LibraryMatch? {
        // 命中缓存直接返回（含"未命中"缓存），减少 Bangumi 请求
        if let cached = await cache.lookup(for: title) {
            switch cached {
            case .match(let match):
                return match
            case .miss:
                return nil
            }
        }

        // 罗马音/英文名兜底：先按清洗后的标题搜，再去掉标点搜一次
        if TitleMatcher.looksLikeNonAnime(title) {
            await cache.store(nil, for: title)
            return nil
        }
        for keyword in searchKeywords(for: title) {
            let subjects: [BangumiSubject]
            do {
                subjects = try await client.searchSubjects(keyword: keyword, limit: 5)
            } catch BangumiError.requestFailed(let statusCode) where statusCode == 429 {
                // 被 Bangumi 限流：直接返回但不写缓存，避免"没匹配到"被缓存 7 天
                return nil
            } catch is CancellationError {
                return nil
            } catch {
                subjects = []
            }
            let names = subjects.map(\.displayName)
            if let index = TitleMatcher.pickBest(title: title, candidates: names) {
                let subject = subjects[index]
                let match = LibraryMatch(
                    subject: subject,
                    episodeTitles: await fetchEpisodeTitles(client: client, subjectID: subject.id)
                )
                await cache.store(match, for: title)
                return match
            }
        }

        // Bangumi 未命中：用 TMDB 兜底（需用户在设置中填 Key）
        if tmdb.isConfigured,
           let result = try? await tmdb.search(title).first {
            let match = LibraryMatch(
                bangumiID: nil,
                title: result.displayTitle,
                coverURL: result.posterURL?.absoluteString,
                year: result.year,
                score: result.voteAverage
            )
            await cache.store(match, for: title)
            return match
        }

        await cache.store(nil, for: title)
        return nil
    }

    /// 拉取 Bangumi 分集标题（中文优先），失败返回空字典。
    nonisolated private static func fetchEpisodeTitles(
        client: BangumiClient,
        subjectID: Int
    ) async -> [Int: String] {
        guard let episodes = try? await client.episodes(subjectID: subjectID, type: 0) else {
            return [:]
        }
        var titles: [Int: String] = [:]
        for episode in episodes {
            // ep 是本季内集数（文件按本季编号），sort 是全系列连续集数
            let number = Int(episode.ep ?? episode.sort ?? 0)
            guard number > 0 else { continue }
            let name = (episode.nameCN?.isEmpty == false ? episode.nameCN : episode.name)
            if let name, !name.isEmpty {
                titles[number] = name
            }
        }
        return titles
    }

    /// 罗马音/英文名常见的标点差异：给出 2 个候选关键词。
    nonisolated private static func searchKeywords(for title: String) -> [String] {
        var keywords: [String] = []
        let cleaned = SeriesFolderResolver.cleanTitle(title)
        if !cleaned.isEmpty { keywords.append(cleaned) }

        let stripped = cleaned
            .replacingOccurrences(of: #"[^\p{L}\p{N}\s]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if !stripped.isEmpty, stripped != cleaned { keywords.append(stripped) }
        return keywords.isEmpty ? [title] : keywords
    }

    func clearCache() async {
        await store.clear()
        allSeries = []
        applyHiddenFilter()
        phase = .idle
    }

    // MARK: - 隐藏番剧

    /// 从媒体库隐藏（重新扫描后仍然隐藏，可在「已隐藏的番剧」里恢复）。
    func hide(_ series: LibrarySeries) {
        hiddenKeys.insert(series.id)
        persistHiddenKeys()
        applyHiddenFilter()
    }

    func unhide(_ series: LibrarySeries) {
        hiddenKeys.remove(series.id)
        persistHiddenKeys()
        applyHiddenFilter()
    }

    func unhideAll() {
        hiddenKeys.removeAll()
        persistHiddenKeys()
        applyHiddenFilter()
    }

    private func applyHiddenFilter() {
        series = allSeries.filter { !hiddenKeys.contains($0.id) }
        hiddenSeries = allSeries.filter { hiddenKeys.contains($0.id) }
    }

    private func persistHiddenKeys() {
        UserDefaults.standard.set(hiddenKeys.sorted(), forKey: Self.hiddenKeysKey)
    }

    // MARK: - 手动纠正匹配

    /// 供「纠正匹配」选择页搜索 Bangumi 条目。
    func searchBangumi(keyword: String) async throws -> [BangumiSubject] {
        try await bangumi.searchSubjects(keyword: keyword, limit: 20)
    }

    func hasOverride(for series: LibrarySeries) async -> Bool {
        await matchCache.hasOverride(for: Self.cacheKey(for: series))
    }

    /// 改指到指定 Bangumi 条目，并固定到匹配缓存（重新扫描不会丢失）。
    func rematch(seriesID: String, to subject: BangumiSubject) async {
        guard let index = allSeries.firstIndex(where: { $0.id == seriesID }) else { return }
        let key = Self.cacheKey(for: allSeries[index])
        let titles = await Self.fetchEpisodeTitles(client: bangumi, subjectID: subject.id)
        let match = LibraryMatch(subject: subject, episodeTitles: titles)
        await matchCache.storeOverride(match, for: key)
        await DiagnosticsCenter.shared.log(
            .info, "library", "手动纠正匹配：\(key) → \(subject.displayName)"
        )
        await apply(match, seriesID: seriesID)
    }

    /// 撤销手动纠正，并立即重新自动匹配该条目。
    func restoreAutomaticMatch(seriesID: String) async {
        guard let index = allSeries.firstIndex(where: { $0.id == seriesID }) else { return }
        let key = Self.cacheKey(for: allSeries[index])
        await matchCache.removeOverride(for: key)
        let match = await Self.autoMatch(
            title: key,
            client: bangumi,
            cache: matchCache,
            tmdb: makeTMDBClient()
        )
        await DiagnosticsCenter.shared.log(.info, "library", "恢复自动匹配：\(key)")
        await apply(match, seriesID: seriesID)
    }

    private static func cacheKey(for series: LibrarySeries) -> String {
        series.sourceTitle ?? series.title
    }

    private func makeTMDBClient() -> TMDBClient {
        TMDBClient(apiKey: UserDefaults.standard.string(forKey: "lemonplayer.tmdb.key") ?? "")
    }

    private func apply(_ match: LibraryMatch?, seriesID: String) async {
        guard let index = allSeries.firstIndex(where: { $0.id == seriesID }) else { return }
        allSeries[index] = LibraryScraper.applying(match, to: allSeries[index])
        allSeries.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        applyHiddenFilter()
        await store.save(allSeries)
    }

    /// 清除媒体库缓存 + Bangumi 匹配缓存（下次扫描重新匹配）。
    func clearAllCaches() async {
        guard phase != .scanning else { return }
        await store.clear()
        await matchCache.clear()
        UserDefaults.standard.removeObject(forKey: Self.lastScanKey)
        lastScanAt = nil
        allSeries = []
        applyHiddenFilter()
        phase = .idle
        statusMessage = nil
    }
}
