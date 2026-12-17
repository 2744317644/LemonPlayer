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
    /// 刚被隐藏的番剧：界面据此显示「撤销」提示
    private(set) var lastHiddenSeries: LibrarySeries?
    @ObservationIgnored private var allSeries: [LibrarySeries] = []
    private(set) var recent: [PlaybackProgress] = []
    private(set) var phase: Phase = .idle
    private(set) var statusMessage: String?
    /// 已有媒体库时的扫描失败/不完整提示：内容继续保留，只在顶部提示。
    private(set) var scanError: String?
    /// 扫描提示上是否提供「仍要更新」（个别目录失败时，已有媒体库且保留了不完整的结果）。
    private(set) var canApplyPartialScan = false
    /// 因个别目录失败而没有应用的那次扫描结果
    @ObservationIgnored private var pendingPartialScan: GuangyaFileService.MediaScanResult?

    /// 一部番剧的观看状态汇总（海报角标、排序、详情页主按钮用）。
    struct WatchState: Equatable {
        var total: Int
        /// 看完的集数
        var finished = 0
        /// 看了一部分的集数，按进度加权
        var partial = 0.0
        var lastWatchedAt: Date?

        /// 一集都没看过
        var isUnwatched: Bool { finished == 0 && partial == 0 }

        var progressFraction: Double {
            guard total > 0 else { return 0 }
            return min(max((Double(finished) + partial) / Double(total), 0), 1)
        }
    }

    enum LibrarySort: String, CaseIterable, Identifiable {
        case title
        case recentlyWatched
        case unwatchedFirst

        var id: String { rawValue }

        var title: String {
            switch self {
            case .title: return "按标题"
            case .recentlyWatched: return "最近观看"
            case .unwatchedFirst: return "未观看优先"
            }
        }
    }

    private(set) var sort: LibrarySort = .title
    /// 每部番剧的观看状态（key 为番剧 id）
    private(set) var watchStates: [String: WatchState] = [:]
    /// 匹配进度（已完成分组 / 总分组），驱动确定性进度条。
    private(set) var scanProgress: ScanProgress?

    struct ScanProgress: Equatable {
        let done: Int
        let total: Int
    }
    /// 上次成功扫描时间（用于界面显示与缓存提示）。
    private(set) var lastScanAt: Date?

    @ObservationIgnored private let session: SessionStore
    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private let progressStore = PlaybackProgressStore()
    @ObservationIgnored private let matchCache = LibraryMatchCache()
    @ObservationIgnored private let bangumi = BangumiClient()
    @ObservationIgnored private let fileService: GuangyaFileService
    @ObservationIgnored private let defaults = AccountDefaults()
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    private static let lastScanKey = "lemonplayer.library.lastScan"
    private static let hiddenKeysKey = "lemonplayer.library.hiddenSeries"

    init(session: SessionStore) {
        self.session = session
        self.store = LibraryStore()
        self.fileService = GuangyaFileService(identity: session.identity)
        lastScanAt = defaults.object(forKey: Self.lastScanKey) as? Date
        hiddenKeys = Set(defaults.stringArray(forKey: Self.hiddenKeysKey) ?? [])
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
        let records = await progressStore.allRecords()
        recordsByFile = Dictionary(records.map { ($0.fileID, $0) }, uniquingKeysWith: { first, _ in first })
        watchStates = Self.summarize(series: allSeries, records: records)
    }

    /// 全部进度记录（fileID → 进度），供逐集查询使用
    @ObservationIgnored private var recordsByFile: [String: PlaybackProgress] = [:]

    func setSort(_ value: LibrarySort) {
        sort = value
    }

    /// 当前排序下的番剧列表。
    var sortedSeries: [LibrarySeries] {
        switch sort {
        case .title:
            return series
        case .recentlyWatched:
            return series.sorted {
                watchAt($0.id) > watchAt($1.id)
            }
        case .unwatchedFirst:
            return series.sorted {
                let lhsUnwatched = watchStates[$0.id]?.isUnwatched ?? true
                let rhsUnwatched = watchStates[$1.id]?.isUnwatched ?? true
                if lhsUnwatched != rhsUnwatched { return lhsUnwatched }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }

    private func watchAt(_ id: String) -> Date {
        watchStates[id]?.lastWatchedAt ?? .distantPast
    }

    nonisolated private static func summarize(
        series: [LibrarySeries],
        records: [PlaybackProgress]
    ) -> [String: WatchState] {
        let byFile = Dictionary(records.map { ($0.fileID, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [String: WatchState] = [:]
        for item in series {
            var state = WatchState(total: item.episodes.count)
            for episode in item.episodes {
                guard let record = byFile[episode.id] else { continue }
                if record.isFinished {
                    state.finished += 1
                } else {
                    state.partial += record.progressFraction
                }
                state.lastWatchedAt = max(state.lastWatchedAt ?? .distantPast, record.updatedAt)
            }
            result[item.id] = state
        }
        return result
    }

    /// 第一集没有任何观看记录的剧集；全部看过时为 nil。
    func nextUpIndex(for series: LibrarySeries) -> Int? {
        series.episodes.firstIndex { progress(for: $0) == nil }
    }

    /// 详情页主按钮要播放的位置：有看到一半的集就从那一集继续，否则是下一集（或第一集）。
    func resumeIndex(for series: LibrarySeries) -> Int {
        if let partial = series.episodes.firstIndex(where: { id in
            guard let record = progress(for: id) else { return false }
            return !record.isFinished
        }) {
            return partial
        }
        return nextUpIndex(for: series) ?? 0
    }

    private func progress(for episode: SeriesEpisode) -> PlaybackProgress? {
        recordsByFile[episode.id]
    }

    /// 某部番剧每一集的播放进度（fileID → 进度），剧集列表据此显示「已看 / 看到一半」。
    func episodeProgress(for series: LibrarySeries) async -> [String: PlaybackProgress] {
        var result: [String: PlaybackProgress] = [:]
        for episode in series.episodes {
            if let progress = await progressStore.progress(for: episode.id) {
                result[episode.id] = progress
            }
        }
        recordsByFile.merge(result) { _, new in new }
        return result
    }

    /// 「继续观看」卡片对应的番剧与集数：点开后进入这部番的播放队列，播完能接着连播。
    func continueWatchingTarget(for progress: PlaybackProgress) -> (series: LibrarySeries, index: Int)? {
        for item in series {
            if let index = item.episodes.firstIndex(where: { $0.id == progress.fileID }) {
                return (item, index)
            }
        }
        return nil
    }

    func scan() async {
        guard phase != .scanning else { return }
        phase = .scanning
        scanError = nil
        canApplyPartialScan = false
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
        pendingPartialScan = nil
        canApplyPartialScan = false
        do {
            let media = try await session.authorized { token in
                try await fileService.listAllMedia(
                    // 目录里已有视频时：只把发布目录/季目录当作独立内容扫描，其余子目录视为附属内容
                    isExtrasFolder: { !SeriesFolderResolver.isSeparateRelease($0) },
                    accessToken: token
                )
            }
            if Task.isCancelled {
                finishCancelledScan()
                return
            }
            let hasContent = !allSeries.isEmpty
            // 根目录请求因网络问题失败时会被当作"没有文件"返回：不要用它覆盖已有的媒体库
            if media.files.isEmpty, media.folders.isEmpty, hasContent {
                throw LemonError.unknown("扫描没有返回任何文件，已保留现有媒体库")
            }
            // 个别目录请求失败：这次的结果不完整，默认不用它覆盖已有的媒体库；
            // 结果先留着，用户可以在提示上选择「仍要更新」
            if media.failedFolderCount > 0, hasContent {
                pendingPartialScan = media
                throw LemonError.unknown("\(media.failedFolderCount) 个目录扫描失败，已保留现有媒体库")
            }
            try await buildLibrary(from: media)
        } catch is CancellationError {
            finishCancelledScan()
        } catch {
            let lemon = LemonError.wrap(error)
            await DiagnosticsCenter.shared.log(lemon, category: "library")
            let message = lemon.errorDescription ?? lemon.diagnosticDescription
            if allSeries.isEmpty {
                phase = .failed(message)
            } else {
                // 已有媒体库：下拉刷新遇到断网/限流时保留海报墙，只在顶部提示
                phase = .loaded
                scanError = message
                canApplyPartialScan = pendingPartialScan != nil
            }
            statusMessage = nil
            scanProgress = nil
        }
    }

    /// 扫描因个别目录失败而没有应用时，用已经拿到的（不完整的）结果更新媒体库。
    /// 用于某个目录一直失败、否则媒体库再也无法刷新的情况。
    func applyPartialScan() async {
        guard let media = pendingPartialScan, phase != .scanning else { return }
        pendingPartialScan = nil
        canApplyPartialScan = false
        phase = .scanning
        scanError = nil
        let task = Task { await self.buildLibrary(from: media) }
        scanTask = task
        await task.value
    }

    /// 把一次扫描结果整理成媒体库并保存。
    private func buildLibrary(from media: GuangyaFileService.MediaScanResult) async {
        do {
            if Task.isCancelled {
                finishCancelledScan()
                return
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
                await LibraryAutoMatcher.match(title: title, client: client, cache: cache, tmdb: tmdb)
            }
            progressContinuation.finish()
            progressTask.cancel()

            if Task.isCancelled {
                finishCancelledScan()
                return
            }

            allSeries = built
            applyHiddenFilter()
            await store.save(built)
            lastScanAt = Date()
            defaults.set(lastScanAt, forKey: Self.lastScanKey)
            phase = .loaded
            statusMessage = nil
            scanProgress = nil
        } catch is CancellationError {
            finishCancelledScan()
        } catch {
            let lemon = LemonError.wrap(error)
            await DiagnosticsCenter.shared.log(lemon, category: "library")
            let message = lemon.errorDescription ?? lemon.diagnosticDescription
            if allSeries.isEmpty {
                phase = .failed(message)
            } else {
                phase = .loaded
                scanError = message
            }
            statusMessage = nil
            scanProgress = nil
        }
    }

    private func finishCancelledScan() {
        phase = allSeries.isEmpty ? .idle : .loaded
        statusMessage = nil
        scanProgress = nil
    }

    /// 供「纠正匹配」选择页搜索 Bangumi 条目。
    func searchBangumi(keyword: String) async throws -> [BangumiSubject] {
        try await bangumi.searchSubjects(keyword: keyword, limit: 20)
    }

    func hasOverride(for series: LibrarySeries) async -> Bool {
        await matchCache.hasOverride(for: Self.cacheKey(for: series))
    }

    /// 改指到指定 Bangumi 条目，并固定到匹配缓存（重新扫描不会丢失）。
    /// 返回 false 表示条目已改指，但分集标题没取到（Bangumi 限流/网络问题），需要提示用户。
    @discardableResult
    func rematch(seriesID: String, to subject: BangumiSubject) async -> Bool {
        guard let index = allSeries.firstIndex(where: { $0.id == seriesID }) else { return false }
        let key = Self.cacheKey(for: allSeries[index])
        guard let titles = await LibraryAutoMatcher.episodeTitles(client: bangumi, subjectID: subject.id) else {
            // 标题没取到：先把条目改指（界面立即生效），但不写缓存，下次扫描会补全标题
            await apply(LibraryMatch(subject: subject, episodeTitles: [:]), seriesID: seriesID)
            return false
        }
        let match = LibraryMatch(subject: subject, episodeTitles: titles)
        await matchCache.storeOverride(match, for: key)
        await DiagnosticsCenter.shared.log(
            .info, "library", "手动纠正匹配：\(key) → \(subject.displayName)"
        )
        await apply(match, seriesID: seriesID)
        return true
    }

    /// 撤销手动纠正，并立即重新自动匹配该条目。
    func restoreAutomaticMatch(seriesID: String) async {
        guard let index = allSeries.firstIndex(where: { $0.id == seriesID }) else { return }
        let key = Self.cacheKey(for: allSeries[index])
        await matchCache.removeOverride(for: key)
        let match = await LibraryAutoMatcher.match(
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
        TMDBClient(apiKey: defaults.string(forKey: "lemonplayer.tmdb.key") ?? "")
    }

    private func apply(_ match: LibraryMatch?, seriesID: String) async {
        guard let index = allSeries.firstIndex(where: { $0.id == seriesID }) else { return }
        allSeries[index] = LibraryScraper.applying(match, to: allSeries[index])
        allSeries.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        applyHiddenFilter()
        await store.save(allSeries)
    }

    /// 手动纠正的数量（「清除缓存」确认框里提示）。
    func overrideCount() async -> Int {
        await matchCache.overrideCount()
    }

    /// 清除媒体库缓存。
    /// - Parameter keepingOverrides: 是否保留「纠正匹配」的结果。默认保留：清缓存不应抹掉用户的手工纠正。
    func clearAllCaches(keepingOverrides: Bool = true) async {
        guard phase != .scanning else { return }
        await store.clear()
        await matchCache.clear(keepingOverrides: keepingOverrides)
        defaults.removeObject(forKey: Self.lastScanKey)
        lastScanAt = nil
        allSeries = []
        applyHiddenFilter()
        phase = .idle
        statusMessage = nil
        scanError = nil
    }

    // MARK: - 隐藏番剧

    /// 从媒体库隐藏（重新扫描后仍然隐藏，可在「已隐藏的番剧」里恢复）。
    func hide(_ series: LibrarySeries) {
        hiddenKeys.insert(series.id)
        lastHiddenSeries = series
        persistHiddenKeys()
        applyHiddenFilter()
    }

    /// 撤销刚才的隐藏（误触后不必去「已隐藏的番剧」里找）。
    func undoHide() {
        guard let series = lastHiddenSeries else { return }
        lastHiddenSeries = nil
        unhide(series)
    }

    /// 「撤销」提示超时后调用。
    func dismissHideNotice() {
        lastHiddenSeries = nil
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
        defaults.set(hiddenKeys.sorted(), forKey: Self.hiddenKeysKey)
    }
}
