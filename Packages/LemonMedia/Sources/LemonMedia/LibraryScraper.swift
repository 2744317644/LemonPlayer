import Foundation

/// 刮削输入：来自网盘的视频文件。
public struct VideoFile: Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let parentID: String
    /// 由 `SeriesFolderResolver` 解析出的番剧目录（最底层非附属目录）。
    public let seriesFolderID: String?
    public let seriesFolderName: String?

    public init(
        id: String,
        name: String,
        parentID: String,
        seriesFolderID: String? = nil,
        seriesFolderName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.seriesFolderID = seriesFolderID
        self.seriesFolderName = seriesFolderName
    }
}

/// 剧集条目（一个文件的映射）。
public struct SeriesEpisode: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let episode: Int?
    public let fileName: String
    public let parentID: String
    /// Bangumi 的中文分集标题；没有时回退到「第 X 话」。
    public let title: String?

    public init(id: String, episode: Int?, fileName: String, parentID: String, title: String? = nil) {
        self.id = id
        self.episode = episode
        self.fileName = fileName
        self.parentID = parentID
        self.title = title
    }

    /// 列表里显示的名字：有分集标题时带上集号（「第1话 旅程的开始」），方便按集数查找。
    public var displayName: String {
        if let title, !title.isEmpty {
            if let episode { return "第\(episode)话 \(title)" }
            return title
        }
        if let episode { return "第\(episode)话" }
        return fileName
    }

    /// 不带集号的标题（空间有限的位置使用）。
    public var shortDisplayName: String {
        if let title, !title.isEmpty { return title }
        return displayName
    }
}

/// 媒体库中的一个系列（Bangumi 条目 + 本地文件映射）。
public struct LibrarySeries: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let bangumiID: Int?
    public let coverURL: String?
    public let year: Int?
    public let score: Double?
    public let episodes: [SeriesEpisode]
    /// 匹配时使用的本地标题（目录名/文件名解析结果），手动纠正以此为缓存 key。
    public let sourceTitle: String?
    /// 番剧所在目录（扫描时由 `SeriesFolderResolver` 解析）；旧缓存可能没有。
    public let seriesFolderID: String?
    /// 简介（Bangumi 条目简介）；旧缓存与 TMDB 兜底的结果没有，解码为 nil。
    public let summary: String?

    public init(
        id: String,
        title: String,
        bangumiID: Int? = nil,
        coverURL: String? = nil,
        year: Int? = nil,
        score: Double? = nil,
        episodes: [SeriesEpisode],
        sourceTitle: String? = nil,
        seriesFolderID: String? = nil,
        summary: String? = nil
    ) {
        self.id = id
        self.title = title
        self.bangumiID = bangumiID
        self.coverURL = coverURL
        self.year = year
        self.score = score
        self.episodes = episodes
        self.sourceTitle = sourceTitle
        self.seriesFolderID = seriesFolderID
        self.summary = summary
    }

    /// 在网盘中打开的目录：优先番剧目录，旧缓存回退到第一集所在目录。
    public var folderID: String? {
        seriesFolderID ?? episodes.first?.parentID
    }
}

/// Bangumi 匹配结果（由客户端填充，便于测试注入）。
public struct LibraryMatch: Sendable, Equatable, Codable {
    public let bangumiID: Int?
    public let title: String
    public let coverURL: String?
    public let year: Int?
    public let score: Double?
    /// Bangumi 每集标题（集数 → 中文标题）。
    public let episodeTitles: [Int: String]?
    /// 简介；旧缓存没有该字段，解码为 nil。
    public let summary: String?

    public init(
        bangumiID: Int?,
        title: String,
        coverURL: String?,
        year: Int?,
        score: Double?,
        episodeTitles: [Int: String]? = nil,
        summary: String? = nil
    ) {
        self.bangumiID = bangumiID
        self.title = title
        self.coverURL = coverURL
        self.year = year
        self.score = score
        self.episodeTitles = episodeTitles
        self.summary = summary
    }

    public var titles: [Int: String] { episodeTitles ?? [:] }

    /// 由 Bangumi 条目构造（扫描自动匹配与手动纠正共用）。
    public init(subject: BangumiSubject, episodeTitles: [Int: String]) {
        self.init(
            bangumiID: subject.id,
            title: subject.displayName,
            coverURL: subject.coverURL?.absoluteString,
            year: Int(String(subject.date?.prefix(4) ?? "")),
            score: subject.rating?.score,
            episodeTitles: episodeTitles,
            summary: subject.summary
        )
    }
}

/// 刮削编排：文件名解析 → 按标题/季分组 → Bangumi 匹配 → 生成媒体库条目。
public enum LibraryScraper {
    public struct Group: Sendable, Equatable {
        public let key: String
        public let title: String
        public let season: Int?
        public let files: [VideoFile]
    }

    /// 分组：同一标题 + 同一季归为一个系列。
    /// 有「番剧目录」时按目录分组；同一个目录里直接放了多部作品（扁平目录）时再按文件名里的标题拆开。
    public static func group(_ files: [VideoFile]) -> [Group] {
        var buckets: [String: [VideoFile]] = [:]
        var meta: [String: (title: String, season: Int?)] = [:]

        for file in files {
            let parsed = MediaNameParser.parse(file.name)
            guard !parsed.title.isEmpty else { continue }
            let season = parsed.season ?? 1

            // 优先用「番剧目录」分组：同目录下的 01/02/... 归为同一部番
            let folderID = file.seriesFolderID
            let folderName = file.seriesFolderName.map(SeriesFolderResolver.cleanTitle)
            let normalized: String
            let title: String
            if let folderID, !folderID.isEmpty {
                normalized = "folder:\(folderID)"
                title = (folderName?.isEmpty == false ? folderName! : parsed.title)
            } else {
                normalized = parsed.title
                    .lowercased()
                    .replacingOccurrences(of: " ", with: "")
                    .replacingOccurrences(of: "_", with: "")
                title = parsed.title
            }
            let key = "\(normalized)#\(season)"
            buckets[key, default: []].append(file)
            if meta[key] == nil {
                meta[key] = (title, parsed.season)
            }
        }

        var groups: [Group] = []
        for key in buckets.keys.sorted() {
            let info = meta[key] ?? ("", nil)
            let members = buckets[key] ?? []
            if let parts = splitFlatFolder(members, key: key, season: info.season) {
                groups.append(contentsOf: parts)
            } else {
                groups.append(Group(key: key, title: info.title, season: info.season, files: members))
            }
        }
        return groups
    }

    /// 文件名去掉字幕组/画质/集号后的标题，用于区分同一目录下的不同作品。
    static func fileTitle(_ fileName: String) -> String {
        var name = fileName
        if let dot = name.lastIndex(of: ".") {
            name = String(name[..<dot])
        }
        var title = SeriesFolderResolver.cleanTitle(name)
        let markers = [
            #"\s-\s\d{1,4}(?:v\d)?$"#,
            #"(?i)\b(?:s\d{1,2}[ ._-]?)?e(?:p)?[ ._-]?\d{1,4}$"#,
            #"第\s?\d{1,4}\s?[话話集]"#,
            #"第\s?[一二三四五六七八九十\d]{1,3}\s?[季期]"#,
            #"(?i)\bseason[ ._-]?\d{1,2}"#,
            #"(?i)\bs\d{1,2}\b"#,
            #"\s\d{1,4}(?:v\d)?$"#
        ]
        for marker in markers {
            title = title.replacingOccurrences(of: marker, with: " ", options: .regularExpression)
        }
        return title.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_·:：,，")))
    }

    static func titleKey(_ fileName: String) -> String {
        fileTitle(fileName).lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// 扁平目录（多部作品直接放在同一个目录里）的拆分：
    /// - 全部带集号：每个标题至少 2 个文件才拆，避免命名不一致的一季被拆散；
    /// - 全部不带集号（电影/剧场版）：标题不同就是不同作品；
    /// - 两者都有：无法可靠判断，保持合并。
    /// 返回 nil 表示不拆分。
    static func splitFlatFolder(_ files: [VideoFile], key: String, season: Int?) -> [Group]? {
        guard files.count >= 2 else { return nil }
        var clusters: [String: [VideoFile]] = [:]
        for file in files {
            clusters[titleKey(file.name), default: []].append(file)
        }
        guard clusters.count >= 2 else { return nil }

        let episodic = files.allSatisfy { MediaNameParser.detectEpisode(in: $0.name) != nil }
        let standalone = files.allSatisfy { MediaNameParser.detectEpisode(in: $0.name) == nil }
        if episodic {
            guard clusters.values.allSatisfy({ $0.count >= 2 }) else { return nil }
        } else if !standalone {
            return nil
        }

        return clusters.keys.sorted().map { titleKey in
            let members = clusters[titleKey] ?? []
            let title = fileTitle(members[0].name)
            return Group(
                key: "\(key)@\(titleKey)",
                title: title.isEmpty ? titleKey : title,
                season: season,
                files: members
            )
        }
    }

    /// 批量刮削。`match` 由调用方提供（生产环境调 Bangumi，测试注入桩）。
    /// `onProgress` 在每个分组开始前回传 (已完成, 总数)，用于扫描进度条。
    public static func build(
        files: [VideoFile],
        onProgress: (@Sendable (Int, Int) -> Void)? = nil,
        match: @Sendable (String) async -> LibraryMatch?
    ) async -> [LibrarySeries] {
        var results: [LibrarySeries] = []
        let groups = group(files)
        for (index, group) in groups.enumerated() {
            if Task.isCancelled { break }
            onProgress?(index, groups.count)
            let matched = await match(group.title)
            let episodeTitles = matched?.titles ?? [:]
            let episodes = group.files
                .map { file -> SeriesEpisode in
                    let parsed = MediaNameParser.parse(file.name)
                    return SeriesEpisode(
                        id: file.id,
                        episode: parsed.episode,
                        fileName: file.name,
                        parentID: file.parentID,
                        title: parsed.episode.flatMap { episodeTitles[$0] }
                    )
                }
                .sorted {
                    if ($0.episode ?? Int.max) != ($1.episode ?? Int.max) {
                        return ($0.episode ?? Int.max) < ($1.episode ?? Int.max)
                    }
                    return $0.fileName < $1.fileName
                }

            let title = matched?.title ?? group.title
            // id 固定用分组 key：两个分组匹配到同一 Bangumi 条目时 id 仍唯一
            let seriesID = group.key
            let folderID = group.files.first { $0.seriesFolderID != nil }?.seriesFolderID
            results.append(
                LibrarySeries(
                    id: seriesID,
                    title: title,
                    bangumiID: matched?.bangumiID,
                    coverURL: matched?.coverURL,
                    year: matched?.year,
                    score: matched?.score,
                    episodes: episodes,
                    sourceTitle: group.title,
                    seriesFolderID: folderID,
                    summary: matched?.summary
                )
            )
        }
        return results.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// 用新的匹配结果重建系列（手动纠正用）：保留 id 与剧集文件映射，刷新元数据与分集标题。
    public static func applying(_ match: LibraryMatch?, to series: LibrarySeries) -> LibrarySeries {
        let titles = match?.titles ?? [:]
        let episodes = series.episodes.map { episode in
            SeriesEpisode(
                id: episode.id,
                episode: episode.episode,
                fileName: episode.fileName,
                parentID: episode.parentID,
                title: episode.episode.flatMap { titles[$0] }
            )
        }
        return LibrarySeries(
            id: series.id,
            title: match?.title ?? series.sourceTitle ?? series.title,
            bangumiID: match?.bangumiID,
            coverURL: match?.coverURL,
            year: match?.year,
            score: match?.score,
            episodes: episodes,
            sourceTitle: series.sourceTitle,
            seriesFolderID: series.seriesFolderID,
            summary: match?.summary ?? series.summary
        )
    }
}
