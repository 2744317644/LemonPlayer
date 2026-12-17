import Foundation

/// 下载任务状态机（与 URLSession 解耦，便于测试）。
public enum DownloadState: String, Codable, Sendable, Equatable {
    case queued
    case downloading
    case paused
    case completed
    case failed
    case cancelled
}

public struct DownloadRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String              // fileID
    public let fileName: String
    public let parentID: String
    public var state: DownloadState
    public var totalBytes: Int64
    public var downloadedBytes: Int64
    public var localPath: String?
    public var updatedAt: Date
    public var errorMessage: String?
    /// 入队时间：列表按它排序，下载中的进度刷新不会让行来回跳。
    public var createdAt: Date
    /// 入队时的直链。直链过期（403）后据此知道要重新取链；没有断点数据时也从它重新下载。
    public var sourceURL: String?
    /// 直链已过期：需要调用方重新取链后 `restart`。
    public var needsNewURL: Bool
    /// 入队时的请求头（Referer / User-Agent）。CDN 会校验它们，重新下载时必须原样带上。
    public var requestHeaders: [String: String]?
    /// 最近一次播放时间：容量清理优先删除最久没看的。
    public var lastPlayedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, fileName, parentID, state, totalBytes, downloadedBytes, localPath, updatedAt, errorMessage
        case createdAt, sourceURL, needsNewURL, lastPlayedAt, requestHeaders
    }

    public init(
        id: String,
        fileName: String,
        parentID: String,
        state: DownloadState = .queued,
        totalBytes: Int64 = 0,
        downloadedBytes: Int64 = 0,
        localPath: String? = nil,
        updatedAt: Date = Date(),
        errorMessage: String? = nil,
        createdAt: Date? = nil,
        sourceURL: String? = nil,
        needsNewURL: Bool = false,
        lastPlayedAt: Date? = nil,
        requestHeaders: [String: String]? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.parentID = parentID
        self.state = state
        self.totalBytes = totalBytes
        self.downloadedBytes = downloadedBytes
        self.localPath = localPath
        self.updatedAt = updatedAt
        self.errorMessage = errorMessage
        self.createdAt = createdAt ?? updatedAt
        self.sourceURL = sourceURL
        self.needsNewURL = needsNewURL
        self.lastPlayedAt = lastPlayedAt
        self.requestHeaders = requestHeaders
    }

    /// 旧版本的记录没有新增字段：入队时间回退到更新时间，其余按默认值处理。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        fileName = try container.decode(String.self, forKey: .fileName)
        parentID = try container.decode(String.self, forKey: .parentID)
        state = try container.decode(DownloadState.self, forKey: .state)
        totalBytes = try container.decode(Int64.self, forKey: .totalBytes)
        downloadedBytes = try container.decode(Int64.self, forKey: .downloadedBytes)
        localPath = try container.decodeIfPresent(String.self, forKey: .localPath)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? updatedAt
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL)
        needsNewURL = try container.decodeIfPresent(Bool.self, forKey: .needsNewURL) ?? false
        lastPlayedAt = try container.decodeIfPresent(Date.self, forKey: .lastPlayedAt)
        requestHeaders = try container.decodeIfPresent([String: String].self, forKey: .requestHeaders)
    }

    public var progressFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(downloadedBytes) / Double(totalBytes), 0), 1)
    }

    public var isActive: Bool {
        state == .downloading || state == .queued
    }
}

/// `enqueue` 的结果：界面据此给出不同提示（而不是一律提示「已加入下载队列」）。
public enum EnqueueResult: Equatable, Sendable {
    /// 新建了下载任务。
    case enqueued
    /// 之前暂停/失败的任务已经继续。
    case resumed
    /// 任务已在下载中，什么都没做。
    case alreadyDownloading
    /// 文件已经下载完成，什么都没做。
    case alreadyCompleted
}
