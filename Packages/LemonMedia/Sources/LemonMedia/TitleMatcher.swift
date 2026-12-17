import Foundation

/// 标题匹配：季数识别 + 相似度校验，避免把「第三季」匹配成「第二季」。
public enum TitleMatcher {
    /// 英文关键词按整词匹配；`live` 单独出现时不算——「Love Live!」「School-Live!」都是番剧名，
    /// 只有标题里同时出现序号/年份或 tour、concert 这类词时才当成演唱会。
    private static let nonAnimeWords = ["concert", "radio", "making"]
    private static let nonAnimePhrases = ["music video", "guitar hero", "making of"]
    private static let liveSignal = try! NSRegularExpression(
        pattern: #"(?i)\d|\b(?:tour|concert|session|perform|festival|budokan|arena|hall|live)\s*(?:tour|concert|session)"#
    )
    private static let nonAnimeChineseKeywords = [
        "演唱", "音乐会", "歌曲", "谈话", "广播", "吉他英雄", "花絮", "专访"
    ]

    public static func looksLikeNonAnime(_ title: String) -> Bool {
        let lowered = title.lowercased()
        if nonAnimeChineseKeywords.contains(where: lowered.contains) {
            return true
        }
        if nonAnimePhrases.contains(where: lowered.contains) {
            return true
        }
        let words = lowered
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        if words.contains(where: nonAnimeWords.contains) {
            return true
        }
        if words.contains("live") {
            // 「Love Live! 2nd Season」这类带季标记的仍是番剧
            if lowered.contains("season") || title.contains("季") || title.contains("期") {
                return false
            }
            let range = NSRange(lowered.startIndex..., in: lowered)
            return liveSignal.firstMatch(in: lowered, range: range) != nil
        }
        return false
    }

    /// 从标题提取季数：第三季 / Season 2 / S03 / ② / Ⅱ / ∬。
    public static func extractSeason(_ title: String) -> Int? {
        let patterns: [(String, Int?)] = [
            (#"第([0-9一二三四五六七八九十]+)季"#, nil),
            (#"(?i)\bseason\s*(\d{1,2})\b"#, nil),
            (#"(?i)\bs(\d{1,2})\b"#, nil),
            (#"②"#, 2), (#"③"#, 3), (#"④"#, 4), (#"Ⅱ"#, 2), (#"Ⅲ"#, 3), (#"∬"#, 2)
        ]
        for (pattern, fixed) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(title.startIndex..., in: title)
            guard let match = regex.firstMatch(in: title, range: range) else { continue }
            if let fixed { return fixed }
            guard match.numberOfRanges > 1,
                  let captured = Range(match.range(at: 1), in: title) else { continue }
            let raw = String(title[captured])
            if let number = Int(raw) { return number }
            return chineseNumber(raw)
        }
        return nil
    }

    private static func chineseNumber(_ raw: String) -> Int? {
        let map: [Character: Int] = [
            "一": 1, "二": 2, "三": 3, "四": 4, "五": 5,
            "六": 6, "七": 7, "八": 8, "九": 9, "十": 10
        ]
        return map[raw.first ?? "x"]
    }

    public static func seasonMentioned(_ title: String, _ season: Int) -> Bool {
        var markers = ["第\(season)季", "Season \(season)", "S\(String(format: "%02d", season))", "S\(season)"]
        if season == 2 { markers += ["②", "Ⅱ", "∬", "第二季"] }
        if season == 3 { markers += ["③", "Ⅲ", "第三季"] }
        if season == 4 { markers += ["④", "Ⅳ", "第四季"] }
        return markers.contains { title.contains($0) }
    }

    /// 归一化后计算相似度（Levenshtein 距离的比例）。
    public static func similarity(_ lhs: String, _ rhs: String) -> Double {
        func normalize(_ text: String) -> String {
            let cleaned = SeriesFolderResolver.cleanTitle(text).lowercased()
            return cleaned.filter { $0.isLetter || $0.isNumber }
        }
        let a = Array(normalize(lhs))
        let b = Array(normalize(rhs))
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1 }

        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        let distance = Double(previous[b.count])
        return 1 - distance / Double(max(a.count, b.count))
    }

    /// 在候选标题里选最匹配的一个；低相似度/错误季数返回 nil。
    public static func pickBest(title: String, candidates: [String]) -> Int? {
        let season = extractSeason(title)
        var bestIndex: Int?
        var bestScore = 0.0

        for (index, candidate) in candidates.enumerated() {
            var score = similarity(title, candidate)
            if let season, season > 1 {
                if seasonMentioned(candidate, season) {
                    score += 0.3
                } else if let other = [2, 3, 4, 5].first(where: { $0 != season && seasonMentioned(candidate, $0) }) {
                    _ = other
                    score -= 0.25
                }
            }
            if score > bestScore {
                bestIndex = index
                bestScore = score
            }
        }

        guard let bestIndex, bestScore >= 0.55 else {
            // 罗马音/英文标题与中文条目名相似度天然很低：信任 Bangumi 搜索排序取第一条
            let hasHan = title.range(of: #"\p{Han}"#, options: .regularExpression) != nil
            return (!hasHan && !candidates.isEmpty) ? 0 : nil
        }

        if let season, season > 1 {
            let candidate = candidates[bestIndex]
            // 想要第 N 季却匹配到没有季标记/其他季的条目：宁可判未匹配
            if !seasonMentioned(candidate, season) {
                return nil
            }
        }
        return bestIndex
    }
}
