import Foundation
import LemonCore

/// 播放进度记录（断点续播）。用 UserDefaults 持久化，数据量小；
/// 后续迁到 SwiftData 时保持本接口不变即可。
public struct PlaybackProgress: Codable, Sendable, Equatable {
    public let fileID: String
    public var position: TimeInterval
    public var duration: TimeInterval
    public var updatedAt: Date
    /// 展示与"继续观看"需要；旧数据可能缺失（可选字段保证向后兼容）
    public var fileName: String?
    public var parentID: String?

    public init(
        fileID: String,
        position: TimeInterval,
        duration: TimeInterval,
        updatedAt: Date = Date(),
        fileName: String? = nil,
        parentID: String? = nil
    ) {
        self.fileID = fileID
        self.position = position
        self.duration = duration
        self.updatedAt = updatedAt
        self.fileName = fileName
        self.parentID = parentID
    }

    public var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    /// 已经看完（剩余不足 1%）：不应再出现在「继续观看」里。
    public var isFinished: Bool {
        guard duration > 0 else { return false }
        return duration - position <= max(duration * 0.01, 1)
    }
}

/// 进度存储：内存里维护整张表，写入 UserDefaults 时做节流
/// （播放中每几秒保存一次，不必每次都把整张表编码落盘；`flush` 用于退出播放时立即落盘）。
public actor PlaybackProgressStore {
    private let defaults: AccountDefaults
    private let storageKey = "lemonplayer.playback.progress"
    private let maxEntries = 300
    private let minPersistInterval: TimeInterval

    private var cache: [String: PlaybackProgress]?
    private var lastPersistAt = Date.distantPast

    public init(
        defaults: @Sendable () -> UserDefaults = { .standard },
        account: String = AccountScope.currentSubject(),
        minPersistInterval: TimeInterval = 10
    ) {
        self.defaults = AccountDefaults(defaults: defaults(), subject: account)
        self.minPersistInterval = max(0, minPersistInterval)
    }

    /// 保存进度。`force` 为 false 时按 `minPersistInterval` 节流落盘（内存里立即生效）。
    public func save(_ progress: PlaybackProgress, force: Bool = false) {
        var map = loadMap()
        map[progress.fileID] = progress
        if map.count > maxEntries {
            let sorted = map.values.sorted { $0.updatedAt > $1.updatedAt }
            map = Dictionary(uniqueKeysWithValues: sorted.prefix(maxEntries).map { ($0.fileID, $0) })
        }
        cache = map
        persistIfNeeded(force: force)
    }

    /// 把内存里的进度立即写盘（退出播放页时调用）。
    public func flush() {
        persistIfNeeded(force: true)
    }

    public func progress(for fileID: String) -> PlaybackProgress? {
        loadMap()[fileID]
    }

    public func remove(fileID: String) {
        var map = loadMap()
        guard map.removeValue(forKey: fileID) != nil else { return }
        cache = map
        persistIfNeeded(force: true)
    }

    public func clear() {
        cache = [:]
        defaults.removeObject(forKey: storageKey)
    }

    /// 全部进度记录（媒体库据此汇总每部番剧的观看状态）。
    public func allRecords() -> [PlaybackProgress] {
        Array(loadMap().values)
    }

    /// 最近播放且没看完的记录。
    public func recent(limit: Int = 20) -> [PlaybackProgress] {
        loadMap().values
            .filter { !$0.isFinished }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Storage

    private func loadMap() -> [String: PlaybackProgress] {
        if let cache { return cache }
        guard let data = defaults.data(forKey: storageKey),
              let map = try? JSONDecoder().decode([String: PlaybackProgress].self, from: data) else {
            cache = [:]
            return [:]
        }
        cache = map
        return map
    }

    private func persistIfNeeded(force: Bool) {
        guard let map = cache else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastPersistAt) < minPersistInterval {
            return
        }
        guard let data = try? JSONEncoder().encode(map) else { return }
        defaults.set(data, forKey: storageKey)
        lastPersistAt = now
    }
}
