import Foundation

/// 海报磁盘缓存：按 URL 哈希落盘，独立于 URLCache——离线可显示，清除网络缓存不影响海报。
/// - 文件名为 URL 的 FNV-1a 64 位哈希（纯整数运算，各平台结果一致）。
/// - 超过 `maxBytes` 时按修改时间淘汰最旧的文件。
public actor PosterCache {
    public static let defaultMaxBytes: Int64 = 200 * 1024 * 1024

    private let directory: URL
    private let maxBytes: Int64

    /// - Parameter directory: 存放根目录（默认 Application Support）；海报写入其下 `LemonPlayer/posters`。
    public init(directory: URL? = nil, maxBytes: Int64 = PosterCache.defaultMaxBytes) {
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.directory = base
            .appendingPathComponent("LemonPlayer", isDirectory: true)
            .appendingPathComponent("posters", isDirectory: true)
        self.maxBytes = maxBytes
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    public static func key(for url: URL) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in url.absoluteString.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    public func data(for url: URL) -> Data? {
        try? Data(contentsOf: fileURL(for: url))
    }

    public func store(_ data: Data, for url: URL) {
        let target = fileURL(for: url)
        let previous: Int64
        if let known = fileSizes[target] {
            previous = known
        } else if let attributes = try? FileManager.default.attributesOfItem(atPath: target.path) {
            previous = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        } else {
            previous = 0
        }
        try? data.write(to: target, options: .atomic)
        fileSizes[target] = Int64(data.count)
        // 增量维护总量：只有超过上限时才需要扫描目录决定淘汰谁
        if knownBytes == nil {
            knownBytes = files().reduce(0) { $0 + $1.size }
        } else {
            knownBytes = (knownBytes ?? 0) + Int64(data.count) - previous
        }
        trimIfNeeded()
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        knownBytes = 0
        fileSizes.removeAll()
    }

    public func totalBytes() -> Int64 {
        if let knownBytes { return knownBytes }
        let entries = files()
        knownBytes = entries.reduce(0) { $0 + $1.size }
        fileSizes = Dictionary(uniqueKeysWithValues: entries.map { ($0.url, $0.size) })
        return knownBytes ?? 0
    }

    /// 缓存的总字节数与各文件大小：写入时增量更新，避免每存一张海报就遍历整个目录。
    private var knownBytes: Int64?
    private var fileSizes: [URL: Int64] = [:]

    private struct Entry {
        let url: URL
        let date: Date
        let size: Int64
    }

    private func fileURL(for url: URL) -> URL {
        directory.appendingPathComponent(Self.key(for: url))
    }

    private func files() -> [Entry] {
        let children = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return children.compactMap { child in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: child.path) else { return nil }
            return Entry(
                url: child,
                date: attributes[.modificationDate] as? Date ?? .distantPast,
                size: (attributes[.size] as? NSNumber)?.int64Value ?? 0
            )
        }
    }

    private func trimIfNeeded() {
        guard (knownBytes ?? 0) > maxBytes else { return }
        let current = files()
        var remaining = current.reduce(0) { $0 + $1.size }
        for entry in current.sorted(by: { $0.date < $1.date }) {
            guard remaining > maxBytes else { break }
            try? FileManager.default.removeItem(at: entry.url)
            remaining -= entry.size
            fileSizes[entry.url] = nil
        }
        knownBytes = remaining
    }
}
