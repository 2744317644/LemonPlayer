import Foundation

/// 自动匹配编排：匹配缓存 → Bangumi（含罗马音/英文名兜底）→ TMDB → 未命中缓存。
/// 扫描与「恢复自动匹配」共用；只依赖两个数据源协议，便于用桩数据测试。
public enum LibraryAutoMatcher {
    public static func match(
        title: String,
        client: BangumiSearching,
        cache: LibraryMatchCache,
        tmdb: TMDBSearching? = nil
    ) async -> LibraryMatch? {
        // 命中缓存直接返回（含"未命中"缓存），减少 Bangumi 请求
        if let cached = await cache.lookup(for: title) {
            switch cached {
            case .match(let match):
                return await completingSummaryIfNeeded(match, title: title, client: client, cache: cache)
            case .miss:
                return nil
            }
        }

        // 演唱会/花絮这类不是番剧：Bangumi 搜不到或会乱匹配，直接交给 TMDB 兜底
        if !TitleMatcher.looksLikeNonAnime(title) {
            for keyword in searchKeywords(for: title) {
                let subjects: [BangumiSubject]
                do {
                    subjects = try await client.searchSubjects(keyword: keyword, limit: 5, type: 2)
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
                    // 分集标题拉取失败（限流/网络）：先返回匹配结果，但不写缓存，下次扫描再补全
                    guard let titles = await episodeTitles(client: client, subjectID: subject.id) else {
                        return LibraryMatch(subject: subject, episodeTitles: [:])
                    }
                    let match = LibraryMatch(subject: subject, episodeTitles: titles)
                    await cache.store(match, for: title)
                    return match
                }
            }
        }

        // Bangumi 未命中：用 TMDB 兜底（需用户在设置中填 Key）
        if let tmdb, let result = try? await tmdb.search(title, language: "zh-CN").first {
            let match = LibraryMatch(
                bangumiID: nil,
                title: result.displayTitle,
                coverURL: result.posterURL?.absoluteString,
                year: result.year,
                score: result.voteAverage,
                summary: result.overview
            )
            await cache.store(match, for: title)
            return match
        }

        await cache.store(nil, for: title)
        return nil
    }

    /// 升级前写入的匹配缓存没有简介：补取一次条目详情并更新缓存，详情页才有简介可显示。
    /// 请求失败时原样返回缓存结果（下次扫描再试）。
    static func completingSummaryIfNeeded(
        _ match: LibraryMatch,
        title: String,
        client: BangumiSearching,
        cache: LibraryMatchCache
    ) async -> LibraryMatch {
        guard match.summary == nil, let id = match.bangumiID else { return match }
        guard let subject = try? await client.subject(id: id), subject.summary != nil else { return match }
        let completed = LibraryMatch(subject: subject, episodeTitles: match.titles)
        // 手动纠正的条目要保持「已固定」
        if await cache.hasOverride(for: title) {
            await cache.storeOverride(completed, for: title)
        } else {
            await cache.store(completed, for: title)
        }
        return completed
    }

    /// 拉取 Bangumi 分集标题（中文优先）。请求失败返回 nil：调用方不要把「没有分集标题」的结果写进缓存。
    public static func episodeTitles(client: BangumiSearching, subjectID: Int) async -> [Int: String]? {
        guard let episodes = try? await client.episodes(subjectID: subjectID, type: 0, limit: 100) else {
            return nil
        }
        return titles(from: episodes)
    }

    public static func titles(from episodes: [BangumiEpisode]) -> [Int: String] {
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
    public static func searchKeywords(for title: String) -> [String] {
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
}
