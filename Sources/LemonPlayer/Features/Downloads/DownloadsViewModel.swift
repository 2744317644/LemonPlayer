import Foundation
import Observation
import LemonCore
import LemonDownloads
import LemonGuangya

/// 下载页状态：订阅 DownloadManager 的进度流；直链过期的任务自动重新取链。
@MainActor
@Observable
final class DownloadsViewModel {
    static let storageLimitKey = "lemonplayer.downloads.limitGB"

    private(set) var records: [DownloadRecord] = []
    /// 已下载完成的文件总大小（不含未完成的任务）
    private(set) var totalDownloadedBytes: Int64 = 0
    /// 底部提示（重新取链失败等）
    private(set) var notice: String?

    @ObservationIgnored private let manager = DownloadManager.shared
    @ObservationIgnored private let session: SessionStore
    @ObservationIgnored private let service: GuangyaFileService
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    /// 自动重新取链的次数（每个任务最多两次，避免接口异常时无限重试）
    @ObservationIgnored private var relinkAttempts: [String: Int] = [:]

    init(session: SessionStore) {
        self.session = session
        self.service = GuangyaFileService(identity: session.identity)
    }

    func start() async {
        let limitGB = UserDefaults.standard.integer(forKey: Self.storageLimitKey)
        if limitGB > 0 {
            await manager.enforceStorageLimit(maxBytes: Int64(limitGB) * 1024 * 1024 * 1024)
        }
        records = await manager.snapshot()
        updateTotals()
        await relinkExpiredTasks()
        streamTask?.cancel()
        let manager = self.manager
        streamTask = Task { [weak self] in
            for await list in await manager.updates() {
                guard let self else { return }
                self.records = list
                self.updateTotals()
                await self.relinkExpiredTasks()
            }
        }
    }

    func pause(_ record: DownloadRecord) {
        Task { await manager.pause(id: record.id) }
    }

    /// 「继续」：暂停/失败的任务续传；直链已过期的任务先重新取链，再从头下载。
    func resume(_ record: DownloadRecord) {
        Task {
            if record.needsNewURL {
                relinkAttempts[record.id] = 0
                await relink(record)
            } else if await manager.resume(id: record.id) == false {
                notice = "无法继续这个任务，请在网盘中重新下载"
            }
        }
    }

    func remove(_ record: DownloadRecord) {
        Task { await manager.remove(id: record.id) }
    }

    func remove(ids: [String]) {
        for id in ids {
            Task { await manager.remove(id: id) }
        }
    }

    func dismissNotice() {
        notice = nil
    }

    /// 直链过期的任务（暂停太久 / App 重启后续传遇到 403）：用 fileID 换新直链后重新下载。
    private func relinkExpiredTasks() async {
        for record in records where record.needsNewURL {
            guard relinkAttempts[record.id, default: 0] < 2 else { continue }
            await relink(record)
        }
    }

    private func relink(_ record: DownloadRecord) async {
        do {
            let link = try await session.authorized { token in
                try await service.playbackURL(fileID: record.id, accessToken: token)
            }
            if await manager.restart(id: record.id, url: link.url, headers: link.headers) {
                notice = "「\(record.fileName)」的下载地址已过期，已重新获取并从头下载"
            }
        } catch {
            relinkAttempts[record.id, default: 0] += 1
            let lemon = LemonError.wrap(error)
            await DiagnosticsCenter.shared.log(lemon, category: "download")
            notice = "重新获取下载地址失败，请稍后点「继续」重试"
        }
    }

    private func updateTotals() {
        totalDownloadedBytes = records.filter { $0.state == .completed }.reduce(0) { $0 + $1.downloadedBytes }
    }
}

extension DownloadRecord {
    var stateText: String {
        switch state {
        case .queued: return "排队中"
        case .downloading: return "下载中"
        case .paused: return "已暂停"
        case .completed: return "已完成"
        case .failed: return needsNewURL ? "地址已过期" : "失败"
        case .cancelled: return "已取消"
        }
    }
}
