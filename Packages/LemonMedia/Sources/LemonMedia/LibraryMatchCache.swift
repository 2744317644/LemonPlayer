import Foundation
import LemonCore

/// 媒体库匹配缓存：避免每次扫描都请求 Bangumi/TMDB（限流 1 req/s 时很慢）。
/// - 命中结果的 TTL 默认 30 天；未命中的 TTL 默认 7 天（避免反复请求不存在的标题）。
/// - 标题 key 做小写 + 去空格/下划线归一化。
/// - 条目数超过上限时按最旧写入清理 25%（手动纠正的条目不参与淘汰）。
/// - 手动纠正（`storeOverride`）永不过期，直到 `removeOverride` 或 `clear`。
public actor LibraryMatchCache {
    public struct Configuration: Sendable {
        public var successTTL: TimeInterval
        public var missTTL: TimeInterval
        public var maxEntries: Int

        public init(
            successTTL: TimeInterval = 30 * 24 * 3600,
            missTTL: TimeInterval = 7 * 24 * 3600,
            maxEntries: Int = 2000
        ) {
            self.successTTL = successTTL
            self.missTTL = missTTL
            self.maxEntries = maxEntries
        }

        public static let `default` = Configuration()
    }

    public enum Lookup: Sendable {
        case match(LibraryMatch)
        case miss
    }

    private struct Entry: Codable {
        let match: LibraryMatch?
        let savedAt: Date
        /// 手动纠正的条目；旧缓存文件没有该字段，解码为 nil。
        let pinned: Bool?
    }

    private let fileURL: URL
    private let configuration: Configuration
    private var entries: [String: Entry]

    public init(
        directory: URL? = nil,
        configuration: Configuration = .default,
        account: String = AccountScope.currentSubject()
    ) {
        self.configuration = configuration

        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = base.appendingPathComponent("LemonPlayer", isDirectory: true)
        let folder = AccountScope.directory(under: root, subject: account)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // 旧版本的缓存放在未隔离的位置：按账号访问时沿用一份
        AccountScope.adoptLegacyFile("match-cache.json", from: root, to: folder)
        fileURL = folder.appendingPathComponent("match-cache.json")

        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = decoded
        } else {
            entries = [:]
        }
    }

    public func lookup(for title: String, now: Date = Date()) -> Lookup? {
        let key = Self.normalize(title)
        guard let entry = entries[key] else { return nil }

        if entry.pinned != true {
            let ttl = entry.match == nil ? configuration.missTTL : configuration.successTTL
            guard now.timeIntervalSince(entry.savedAt) < ttl else {
                entries[key] = nil
                return nil
            }
        }
        if let match = entry.match {
            return .match(match)
        }
        return .miss
    }

    public func store(_ match: LibraryMatch?, for title: String, now: Date = Date()) {
        entries[Self.normalize(title)] = Entry(match: match, savedAt: now, pinned: nil)
        trimIfNeeded()
        persist()
    }

    /// 手动纠正：固定该标题的匹配结果，不受 TTL 与淘汰影响，重新扫描也不会被自动匹配覆盖。
    public func storeOverride(_ match: LibraryMatch?, for title: String, now: Date = Date()) {
        entries[Self.normalize(title)] = Entry(match: match, savedAt: now, pinned: true)
        trimIfNeeded()
        persist()
    }

    public func hasOverride(for title: String) -> Bool {
        entries[Self.normalize(title)]?.pinned == true
    }

    /// 撤销手动纠正，下次扫描恢复自动匹配。
    public func removeOverride(for title: String) {
        entries[Self.normalize(title)] = nil
        persist()
    }

    public func count() -> Int { entries.count }

    /// 清空匹配缓存。
    /// - Parameter keepingOverrides: 为 true 时保留手动纠正的结果（默认保留：纠正是用户的手工劳动，不应被「清缓存」抹掉）。
    public func clear(keepingOverrides: Bool = true) {
        if keepingOverrides {
            let pinned = entries.filter { $0.value.pinned == true }
            entries = pinned
            if pinned.isEmpty {
                try? FileManager.default.removeItem(at: fileURL)
            } else {
                persist()
            }
            return
        }
        entries.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// 手动纠正的数量（界面提示用）。
    public func overrideCount() -> Int {
        entries.values.filter { $0.pinned == true }.count
    }

    public static func normalize(_ title: String) -> String {
        title.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "_", with: "")
    }

    private func trimIfNeeded() {
        guard entries.count > configuration.maxEntries else { return }
        let overflow = entries.count - configuration.maxEntries
        let removeCount = max(overflow, configuration.maxEntries / 4)
        let oldest = entries
            .filter { $0.value.pinned != true }
            .sorted { $0.value.savedAt < $1.value.savedAt }
            .prefix(removeCount)
        for (key, _) in oldest {
            entries[key] = nil
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
