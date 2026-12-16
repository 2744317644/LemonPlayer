import Foundation

/// 媒体库目录节点（只保留解析所需的三个字段）。
public struct LibraryFolderNode: Codable, Hashable, Sendable {
    public let id: String
    public let parentID: String
    public let name: String

    public init(id: String, parentID: String, name: String) {
        self.id = id
        self.parentID = parentID
        self.name = name
    }
}

/// 剧集目录解析：以「最底层文件夹」作为一部番剧，
/// 遇到 Fonts / OP / ED / SPs / Scans 等附属目录时向上取父目录。
public enum SeriesFolderResolver {
    /// 附属目录（番剧本体不在这些目录里）；按“词”匹配，避免误伤含 op/ed 的英文名。
    private static let noiseTokens: Set<String> = [
        "font", "fonts", "op", "ops", "ed", "eds", "oped", "opeds",
        "sp", "sps", "special", "specials", "ncop", "nced", "nc", "menu",
        "scan", "scans", "cd", "cds", "ost", "soundtrack", "music", "mv",
        "pv", "preview", "cm", "extras", "extra", "bonus", "tokuten",
        "sub", "subs", "subtitle", "subtitles", "booklet", "artbook", "art",
        "creditless", "clean", "logo", "trailer", "teaser", "sample"
    ]

    /// 中文附属目录关键词（包含匹配）。
    private static let noiseChineseKeywords: [String] = [
        "字体", "字幕", "特典", "番外", "原声", "画集", "周边", "歌词",
        "歌詞", "预告", "花絮", "扫描", "扫图", "音乐", "菜单"
    ]

    /// 只有和附属词同时出现才算附属目录的关键词（如「OP映像」）：
    /// "映像"单独出现在标题里很常见（剧场版「○○ 映像」、番剧名「映像研には手を出すな！」），不能据此排除。
    private static let weakNoiseChineseKeywords: [String] = ["映像"]

    /// 中文关键词之外的"包装词"（如「字幕文件夹」），出现时不影响附属目录判定。
    private static let fillerTokens: Set<String> = ["文件夹", "文件", "目录"]

    /// 季目录（如 Season 1 / S02 / 第二季）不是番剧本体。
    private static func isSeasonFolder(_ name: String) -> Bool {
        let lowered = name.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "_", with: "")
        if lowered.range(of: #"^(season|s)\d{1,2}$"#, options: .regularExpression) != nil {
            return true
        }
        return lowered.range(of: #"^第[0-9一二三四五六七八九十]+季$"#, options: .regularExpression) != nil
    }

    /// 分辨率/编码/语言之类的“包装目录”，也应向上取父目录。
    public static func isQualityFolder(_ name: String) -> Bool {
        let lowered = name.lowercased()
        let qualityTokens = [
            "1080p", "720p", "2160p", "480p", "4k", "8bit", "10bit",
            "hevc", "avc", "x264", "x265", "h264", "h265", "bdrip", "webrip",
            "web-dl", "webdl", "bluray", "blu-ray", "flac", "aac", "chs", "cht",
            "gb", "big5", "简繁", "简中", "繁中", "内封", "内嵌", "外挂", "双语"
        ]
        let stripped = lowered
            .replacingOccurrences(of: "[", with: " ")
            .replacingOccurrences(of: "]", with: " ")
            .replacingOccurrences(of: "_", with: " ")
        let words = stripped.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty else { return false }
        // 目录里绝大多数词都是画质/编码标签时视为包装目录
        let hits = words.filter { word in
            qualityTokens.contains(word) || word.range(of: #"^\d{3,4}p$"#, options: .regularExpression) != nil
        }
        return hits.count >= max(1, words.count - 1)
    }

    /// 判断目录名是否是番剧附属目录。
    public static func isNoiseFolder(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // 中文关键词按子串匹配：去掉关键词后只剩分隔符/序号/附属词时才算附属目录，
        // 避免番剧名里恰好含有这些字样时被误判
        var rest = trimmed
        var matchedKeyword = false
        for keyword in noiseChineseKeywords where rest.contains(keyword) {
            matchedKeyword = true
            rest = rest.replacingOccurrences(of: keyword, with: " ")
        }
        let strongKeywordMatched = matchedKeyword
        for keyword in weakNoiseChineseKeywords where rest.contains(keyword) {
            // 弱关键词：同一名称里还带有附属词（OP/ED/特典…）时才算附属目录
            let remainder = rest.replacingOccurrences(of: keyword, with: " ")
            let remainderTokens = remainder
                .split { !$0.isLetter && !$0.isNumber }
                .map { $0.lowercased() }
            if strongKeywordMatched || remainderTokens.contains(where: { noiseTokens.contains($0) }) {
                matchedKeyword = true
                rest = remainder
            }
        }
        let restTokens = rest
            .split { !$0.isLetter && !$0.isNumber }
            .map { $0.lowercased() }
        if matchedKeyword,
           restTokens.allSatisfy({ $0.allSatisfy(\.isNumber) || noiseTokens.contains($0) || fillerTokens.contains($0) }) {
            return true
        }

        let tokens = trimmed.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        if !tokens.isEmpty, tokens.allSatisfy({ noiseTokens.contains($0) }) {
            return true
        }
        // 单个词（如 OP、Fonts）也直接命中
        if tokens.count == 1, let token = tokens.first, noiseTokens.contains(token) {
            return true
        }
        return false
    }

    /// 从文件所在目录向上回溯，返回最底层的“番剧目录”。
    public static func resolveSeriesFolder(
        forFileParent parentID: String,
        folders: [String: LibraryFolderNode],
        maxDepth: Int = 8
    ) -> LibraryFolderNode? {
        var currentID = parentID
        var depth = 0
        var lastSeen: LibraryFolderNode?

        while depth < maxDepth, !currentID.isEmpty, let node = folders[currentID] {
            lastSeen = node
            if isNoiseFolder(node.name) || isSeasonFolder(node.name) || isQualityFolder(node.name) {
                currentID = node.parentID
                depth += 1
                continue
            }
            return node
        }
        // 走到根（或超过深度）时，用最后见到的目录兜底
        return lastSeen
    }

    /// 判断文件名是否是 OP/ED/NCOP/NCED/PV/CM/SP 这类附属视频（不是正片）。
    public static func isNoiseFile(_ fileName: String) -> Bool {
        let lower = fileName.lowercased()
        let base = lower.split(separator: ".").dropLast().joined(separator: ".")

        // 取文件名里所有 [..]/【..】/(..) 的内容 + 整体分词
        var candidates: [String] = []
        if let regex = try? NSRegularExpression(pattern: #"[\[【（(]([^\]】）)]+)[\]】）)]"#) {
            let ns = base as NSString
            let matches = regex.matches(in: base, range: NSRange(location: 0, length: ns.length))
            candidates = matches.map { ns.substring(with: $0.range(at: 1)) }
        }
        candidates.append(base)

        // 注意：不能把 "nc" 放进整词匹配——字幕组 [NC-Raws] 会被整集误判为附属视频；
        // "SP" 也不在这里：文件名带 SP 的多为特别篇正片，只在目录名带 SP（SPs/ 特典目录）时才排除
        let noise = Set([
            "ncop", "nced", "op", "ops", "ed", "eds", "pv", "cm",
            "menu", "preview", "sample", "trailer", "teaser"
        ])

        // NCOP01 / NCED02 / OP01 / NC01 这类"前缀+集序号"连写（区分 Opera 之类的普通单词）
        func isConnectedNoise(_ token: String) -> Bool {
            for prefix in ["ncop", "nced", "op", "ed", "pv", "cm", "nc"] where token.hasPrefix(prefix) {
                let digits = token.dropFirst(prefix.count)
                if !digits.isEmpty, digits.count <= 3, digits.allSatisfy(\.isNumber) {
                    return true
                }
            }
            return false
        }

        for candidate in candidates {
            let tokens = candidate
                .split { !$0.isLetter && !$0.isNumber }
                .map { $0.lowercased() }
            if tokens.contains(where: { noise.contains($0) || isConnectedNoise($0) }) {
                return true
            }
        }
        return false
    }

    /// 把目录名清洗成可搜索的标题：去组名/画质/季集标记。
    public static func cleanTitle(_ raw: String) -> String {
        var text = raw

        // 去掉 [] （） () 【】 内的信息（字幕组、画质、来源等）
        for pattern in [#"\[[^\]]*\]"#, #"\([^)]*\)"#, #"【[^】]*】"#, #"（[^）]*）"#] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        // 去画质/编码/来源标记
        text = text.replacingOccurrences(
            of: #"(?i)\b(\d{3,4}p|4k|8bit|10bit|hevc|avc|x264|x265|h264|h265|bdrip|webrip|web-dl|bluray|flac|aac|chs|cht)\b"#,
            with: " ",
            options: .regularExpression
        )
        // 保留季标记（第三季 / S01 / Season 1），匹配时需要它来区分季度
        text = text.replacingOccurrences(of: "_", with: " ")
        text = text.replacingOccurrences(of: ".", with: " ")

        // 收尾：去多余空格与符号（保留 ! ? 等标题标点，避免 MyGO!!!!! 被截断）
        text = text.replacingOccurrences(
            of: #"\s+"#,
            with: " ",
            options: .regularExpression
        )
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-–—~·:：,，"))
        if !trimmed.isEmpty {
            return trimmed
        }

        // 整个目录名都在括号里（如 [DBD-Raws][葬送的芙莉莲][1080P]）：
        // 取最长的非附属/非画质括号内容作为标题
        let pattern = #"[\[【（(]([^\]】）)]+)[\]】）)]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return raw }
        let ns = raw as NSString
        let candidates = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1))
        }
        let best = candidates
            .filter { !isNoiseFolder($0) && !isQualityFolder($0) }
            .max { lhs, rhs in
                scoreTitleCandidate(lhs) < scoreTitleCandidate(rhs)
            }
        return best ?? raw
    }

    /// 括号候选评分：含中日文 > 含空格 > 更长，避免选到 DBD-Raws 这类组名；
    /// 「01-12TV全集+OAD+特典映像」这类发行信息不是标题，要扣分。
    private static func scoreTitleCandidate(_ candidate: String) -> Int {
        var score = candidate.count
        if candidate.range(of: #"\p{Han}"#, options: .regularExpression) != nil {
            score += 20
        }
        if candidate.contains(" ") {
            score += 5
        }
        if candidate.range(of: #"\d+\s*-\s*\d+"#, options: .regularExpression) != nil {
            score -= 40
        }
        if candidate.contains("+") {
            score -= 20
        }
        let releaseWords = [
            "全集", "特典", "映像", "外挂", "内封", "简繁", "字幕",
            "TV", "OAD", "BDrip", "BDRip", "WEB", "HEVC", "FLAC", "MKV", "Ma10p",
            "1080", "720", "2160", "480"
        ]
        for word in releaseWords where candidate.contains(word) {
            score -= 15
        }
        return score
    }

    /// 名称以发布信息的方括号开头并带有画质等标签的目录，是一个"完整的发布版本"。
    public static func looksLikeReleaseFolder(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, ["[", "【", "("].contains(first) else { return false }
        let lower = trimmed.lowercased()
        let tags = [
            "1080p", "720p", "2160p", "480p", "ma10p", "10bit", "8bit", "bdrip",
            "webrip", "web-dl", "bluray", "hevc", "x265", "x264", "flac"
        ]
        return tags.contains { lower.contains($0) }
    }

    /// 上级目录里已经有视频时，这个子目录是否仍应作为独立内容扫描：
    /// 发布目录（`[字幕组] 标题 [1080p]`）和季目录（`Season 2` / `第二季`）要扫描；
    /// `特典映像`、`谈话`、`PV`、`吉他英雄之路` 这类附属目录不扫描。
    public static func isSeparateRelease(_ name: String) -> Bool {
        looksLikeReleaseFolder(name) || isSeasonFolder(name)
    }
}
