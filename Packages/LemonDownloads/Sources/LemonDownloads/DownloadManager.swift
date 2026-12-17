import Foundation
import LemonCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 转发 URLSession 下载回调（非隔离，回调里只做数据搬运，状态变更交回 actor）。
final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var manager: DownloadManager?

    #if os(iOS)
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard let identifier = session.configuration.identifier else { return }
        BackgroundSessionEvents.shared.finish(identifier: identifier)
    }
    #endif

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let id = downloadTask.taskDescription else { return }
        let manager = self.manager
        Task { await manager?.handleProgress(id: id, written: totalBytesWritten, total: totalBytesExpectedToWrite) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let id = downloadTask.taskDescription else { return }
        // 过期直链/CDN 错误会把错误页当作"下载完成"送回来，这里直接判失败
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let manager = self.manager
            Task {
                // 403 = 签名直链过期：续传用的还是旧地址，必须重新取链
                await manager?.handleError(
                    id: id,
                    message: "HTTP \(http.statusCode)",
                    resumeData: nil,
                    linkExpired: http.statusCode == 403 || http.statusCode == 410
                )
            }
            return
        }
        let incoming = FileManager.default.temporaryDirectory
            .appendingPathComponent("lemon-download-\(UUID().uuidString)")
        try? FileManager.default.moveItem(at: location, to: incoming)
        let manager = self.manager
        Task { await manager?.handleFinish(id: id, temporaryURL: incoming) }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error, let id = task.taskDescription else { return }
        #if canImport(Darwin)
        let resumeKey = NSURLSessionDownloadTaskResumeData
        #else
        let resumeKey = "NSURLSessionDownloadTaskResumeData"
        #endif
        let data = (error as NSError).userInfo[resumeKey] as? Data
        let manager = self.manager
        Task {
            await manager?.handleError(id: id, message: error.localizedDescription, resumeData: data)
        }
    }
}

/// 下载会话的最小抽象：生产环境是后台 URLSession；单元测试换成不真正联网的假会话
/// （Linux 上的 URLSession 下载任务在测试进程里会崩溃，且单元测试不需要真实网络）。
protocol DownloadSession: AnyObject, Sendable {
    func downloadTask(with request: URLRequest) -> URLSessionDownloadTask
    func downloadTask(withResumeData data: Data) -> URLSessionDownloadTask
    /// 开始传输（任务对象可以由测试创建但不真正启动）。
    func start(_ task: URLSessionDownloadTask)
    func allTasks() async -> [URLSessionTask]
    func invalidate()
}

final class URLSessionDownloadSession: DownloadSession, @unchecked Sendable {
    private let session: URLSession

    private init(session: URLSession) {
        self.session = session
    }

    /// iOS 用后台会话：App 切后台/锁屏时下载继续，被系统终止后重启可恢复任务。
    static func background(delegate: URLSessionDelegate) -> URLSessionDownloadSession {
        #if os(iOS)
        let configuration = URLSessionConfiguration.background(withIdentifier: DownloadManager.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        #else
        let configuration = URLSessionConfiguration.default
        #endif
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 86_400
        return URLSessionDownloadSession(
            session: URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        )
    }

    func downloadTask(with request: URLRequest) -> URLSessionDownloadTask {
        session.downloadTask(with: request)
    }

    func downloadTask(withResumeData data: Data) -> URLSessionDownloadTask {
        session.downloadTask(withResumeData: data)
    }

    func start(_ task: URLSessionDownloadTask) {
        task.resume()
    }

    func allTasks() async -> [URLSessionTask] {
        await withCheckedContinuation { continuation in
            session.getAllTasks { continuation.resume(returning: $0) }
        }
    }

    func invalidate() {
        session.finishTasksAndInvalidate()
    }
}

/// 下载管理器：后台 URLSession（iOS）+ 断点续传（resumeData 持久化）+ JSON 持久化。
/// iOS 使用 background session，App 切后台/锁屏时下载继续；被系统终止后重启可恢复任务。
///
/// 直链是短寿命的签名地址：暂停一段时间后再续传，CDN 会返回 403。此时任务被标记为
/// `needsNewURL`，由 App 层用 fileID 重新取链后调用 `restart(id:url:headers:)` 重新下载。
public actor DownloadManager {
    public static let shared = DownloadManager()
    public static let sessionIdentifier = "com.lemonplayer.downloads.background"

    /// 当前账号的存储目录；切换账号时替换（见 `useAccount`）。
    private var store: DownloadStore
    private var records: [String: DownloadRecord] = [:]
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var resumeData: [String: Data] = [:]
    /// 用户主动取消/移除的任务：忽略随后到达的回调，避免状态被改回 paused。
    private var cancelledIDs: Set<String> = []
    /// 已暂停、但 URLSession 还没把断点数据送回来的任务（立刻点「继续」时要等一等）。
    private var pausingIDs = Set<String>()
    /// 正在播放的已下载文件：容量清理不会删除它们。
    private var playingIDs: Set<String> = []
    private var continuations: [UUID: AsyncStream<[DownloadRecord]>.Continuation] = [:]
    private let transport: DownloadSession
    private let delegate: DownloadSessionDelegate
    nonisolated(unsafe) private var bootstrapTask: Task<Void, Never>?
    private var isLoaded = false

    /// 初始化只建立会话；读取记录与断点文件推迟到第一次访问（都在 actor 上执行，不占用主线程启动时间）。
    public init(store: DownloadStore = DownloadStore()) {
        self.store = store
        self.delegate = DownloadSessionDelegate()
        self.transport = URLSessionDownloadSession.background(delegate: delegate)
        bootstrapTask = Task { await self.bootstrap() }
        self.delegate.manager = self
    }

    /// 测试用：注入不联网的会话。
    init(store: DownloadStore, transport: DownloadSession) {
        self.store = store
        self.delegate = DownloadSessionDelegate()
        self.transport = transport
        bootstrapTask = Task { await self.bootstrap() }
        self.delegate.manager = self
    }

    /// 等待启动时的记录加载与任务接管完成（测试用；正常使用不需要等待）。
    public func waitUntilReady() async {
        await bootstrapTask?.value
    }

    private func bootstrap() async {
        ensureLoaded()
        await reattachLiveTasks()
    }

    private func ensureLoaded() {
        guard !isLoaded else { return }
        isLoaded = true
        try? FileManager.default.createDirectory(at: store.downloadsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: store.resumeDataDirectory, withIntermediateDirectories: true)

        var restored: [String: DownloadRecord] = [:]
        var restoredResumeData: [String: Data] = [:]
        // 旧版本（未按账号隔离）的记录与文件搬过来
        for record in store.adoptLegacyDownloadsIfNeeded() ?? store.load() {
            var item = record
            if item.state == .downloading || item.state == .queued {
                item.state = .paused
            }
            if item.state == .cancelled {
                continue
            }
            restored[item.id] = item
            if let data = store.resumeData(id: item.id) {
                restoredResumeData[item.id] = data
            }
        }
        records = restored
        resumeData = restoredResumeData
    }

    /// 被系统终止后重新启动时，后台会话里仍在跑的下载任务需要重新接管，
    /// 否则暂停/取消都作用不到真实任务上，进度条却还在走。
    private func reattachLiveTasks() async {
        let live = await transport.allTasks()
        guard !live.isEmpty else { return }
        var changed = false
        for task in live {
            guard let id = task.taskDescription, let downloadTask = task as? URLSessionDownloadTask else { continue }
            tasks[id] = downloadTask
            if var record = records[id], record.state != .downloading {
                record.state = .downloading
                record.errorMessage = nil
                record.updatedAt = Date()
                records[id] = record
                changed = true
            }
        }
        if changed { persist() }
        emit()
    }

    // MARK: - 查询

    /// 按入队时间倒序（最新在前）。下载进度只更新 `updatedAt`，行不会来回跳。
    public func snapshot() -> [DownloadRecord] {
        ensureLoaded()
        return records.values.sorted {
            if $0.createdAt != $1.createdAt {
                return $0.createdAt > $1.createdAt
            }
            return $0.id < $1.id
        }
    }

    /// 已下载完成的文件总大小（与「N 个」口径一致，不含未完成的任务）。
    public func totalDownloadedBytes() -> Int64 {
        ensureLoaded()
        return records.values.filter { $0.state == .completed }.reduce(0) { $0 + $1.downloadedBytes }
    }

    public func completedCount() -> Int {
        ensureLoaded()
        return records.values.filter { $0.state == .completed }.count
    }

    /// 需要重新取链的任务（直链过期）。App 层据此自动补链。
    public func recordsNeedingNewURL() -> [DownloadRecord] {
        snapshot().filter { $0.needsNewURL }
    }

    /// 清空全部任务与本地文件。
    public func removeAll() {
        ensureLoaded()
        for id in records.keys {
            tasks[id]?.cancel()
            tasks[id] = nil
            store.removeResumeData(id: id)
            if let path = records[id]?.localPath {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
        records.removeAll()
        resumeData.removeAll()
        cancelledIDs.removeAll()
        pausingIDs.removeAll()
        playingIDs.removeAll()
        persist()
        emit()
    }

    /// 超过容量上限时会删除哪些已下载视频（预览用，不实际删除）：
    /// 按最久未播放排序，正在播放的除外。
    public func previewStorageEviction(maxBytes: Int64, protecting protectedIDs: Set<String> = []) -> [DownloadRecord] {
        ensureLoaded()
        guard maxBytes > 0 else { return [] }
        var total = totalDownloadedBytes()
        guard total > maxBytes else { return [] }
        var victims: [DownloadRecord] = []
        for record in evictionOrder(protecting: protectedIDs.union(playingIDs)) {
            guard total > maxBytes else { break }
            victims.append(record)
            total -= record.downloadedBytes
        }
        return victims
    }

    /// 超过容量上限时按「最久未播放」清理已完成的任务（只删已下载文件，不动进行中和正在播放的任务）。
    public func enforceStorageLimit(maxBytes: Int64, protecting protectedIDs: Set<String> = []) {
        for record in previewStorageEviction(maxBytes: maxBytes, protecting: protectedIDs) {
            if let path = record.localPath {
                try? FileManager.default.removeItem(atPath: path)
            }
            records[record.id] = nil
        }
        persist()
        emit()
    }

    private func evictionOrder(protecting protectedIDs: Set<String>) -> [DownloadRecord] {
        records.values
            .filter { $0.state == .completed && !protectedIDs.contains($0.id) }
            .sorted { ($0.lastPlayedAt ?? .distantPast) < ($1.lastPlayedAt ?? .distantPast) }
    }

    public func localURL(for fileID: String) -> URL? {
        ensureLoaded()
        guard let record = records[fileID], record.state == .completed,
              let path = record.localPath else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// 播放已下载的文件时登记：期间容量清理不会删除它，并记录「最近播放」时间。
    public func playbackStarted(fileID: String) {
        ensureLoaded()
        guard var record = records[fileID], record.state == .completed else { return }
        playingIDs.insert(fileID)
        record.lastPlayedAt = Date()
        records[fileID] = record
        persist()
    }

    public func playbackFinished(fileID: String) {
        ensureLoaded()
        playingIDs.remove(fileID)
    }

    public func updates() -> AsyncStream<[DownloadRecord]> {
        AsyncStream { continuation in
            let id = UUID()
            continuations[id] = continuation
            continuation.yield(snapshot())
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeContinuation(id) }
            }
        }
    }

    private func removeContinuation(_ id: UUID) {
        continuations[id] = nil
    }

    // MARK: - 任务控制

    /// 加入下载队列。已存在同 fileID 的记录时：
    /// 已完成 / 下载中 → 什么都不做；已暂停 / 失败 → 尝试继续，无法续传则用这次的直链重新下载。
    @discardableResult
    public func enqueue(
        fileID: String,
        fileName: String,
        parentID: String,
        url: URL,
        headers: [String: String]
    ) async -> EnqueueResult {
        ensureLoaded()
        if let existing = records[fileID] {
            switch existing.state {
            case .completed:
                return .alreadyCompleted
            case .downloading, .queued:
                return .alreadyDownloading
            case .paused, .failed, .cancelled:
                if !existing.needsNewURL, await resume(id: fileID) {
                    return .resumed
                }
            }
        }
        startFresh(fileID: fileID, fileName: fileName, parentID: parentID, url: url, headers: headers)
        return .enqueued
    }

    private func startFresh(
        fileID: String,
        fileName: String,
        parentID: String,
        url: URL,
        headers: [String: String]
    ) {
        cancelledIDs.remove(fileID)
        pausingIDs.remove(fileID)
        resumeData[fileID] = nil
        store.removeResumeData(id: fileID)

        let record = DownloadRecord(
            id: fileID,
            fileName: fileName,
            parentID: parentID,
            state: .downloading,
            totalBytes: 0,
            downloadedBytes: 0,
            localPath: nil,
            updatedAt: Date(),
            sourceURL: url.absoluteString,
            requestHeaders: headers
        )
        records[fileID] = record
        persist()

        let task = transport.downloadTask(with: makeRequest(url: url, headers: headers))
        task.taskDescription = fileID
        tasks[fileID] = task
        transport.start(task)
        emit()
    }

    public func pause(id: String) {
        ensureLoaded()
        guard let task = tasks[id] else { return }
        tasks[id] = nil
        pausingIDs.insert(id)
        task.cancel()
        // 取消后 URLSession 会在 didCompleteWithError 里带上 resumeData（若可用）
        updateState(id: id, to: .paused)
        emit()
    }

    /// 继续（暂停/失败 → 下载中）。
    /// - 有断点数据：从断点续传；
    /// - 没有断点数据但记录里有原直链：从头重新下载；
    /// - 直链已过期（`needsNewURL`）：返回 false，调用方需重新取链后调用 `restart`。
    @discardableResult
    public func resume(id: String) async -> Bool {
        ensureLoaded()
        guard var record = records[id], record.state == .paused || record.state == .failed else { return false }
        if record.needsNewURL { return false }
        cancelledIDs.remove(id)

        // 暂停的瞬间就点「继续」：等 URLSession 把断点数据送回来（最多 2 秒）
        if pausingIDs.contains(id) {
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(100))
                if !pausingIDs.contains(id) { break }
            }
        }

        let data = resumeData[id] ?? store.resumeData(id: id)
        let task: URLSessionDownloadTask
        if let data {
            task = transport.downloadTask(withResumeData: data)
            resumeData[id] = data
        } else if let raw = record.sourceURL, let url = URL(string: raw),
                  let headers = record.requestHeaders {
            // 还没收到任何数据就暂停了：没有断点，只能从头下。必须带上入队时的 Referer / User-Agent，
            // 否则 CDN 校验请求头时会直接返回 403
            record.downloadedBytes = 0
            task = transport.downloadTask(with: makeRequest(url: url, headers: headers))
        } else {
            // 没有断点也没有请求头（旧版本记录）：只能重新取链
            record.state = .failed
            record.needsNewURL = true
            record.errorMessage = "下载地址已失效，点「继续」重新获取"
            record.updatedAt = Date()
            records[id] = record
            persist()
            emit()
            return false
        }
        record.state = .downloading
        record.errorMessage = nil
        record.updatedAt = Date()
        records[id] = record
        task.taskDescription = id
        tasks[id] = task
        transport.start(task)
        persist()
        emit()
        return true
    }

    /// 直链过期后用新地址重新下载（从头开始）。
    @discardableResult
    public func restart(id: String, url: URL, headers: [String: String]) async -> Bool {
        ensureLoaded()
        guard let record = records[id], record.needsNewURL else { return false }
        startFresh(
            fileID: id,
            fileName: record.fileName,
            parentID: record.parentID,
            url: url,
            headers: headers
        )
        return true
    }

    /// 切换账号：保存当前账号的状态，重新加载新账号的记录与断点数据。
    /// 同一次运行里退出再换账号登录时调用；不调用的话下载列表仍是上一个账号的。
    public func useAccount(_ account: String) async {
        ensureLoaded()
        persist()
        for id in records.keys {
            tasks[id]?.cancel()
        }
        tasks.removeAll()
        records.removeAll()
        resumeData.removeAll()
        cancelledIDs.removeAll()
        pausingIDs.removeAll()
        playingIDs.removeAll()
        store = store.switchingAccount(to: account)
        isLoaded = false
        ensureLoaded()
        emit()
    }

    /// 取消下载：等同移除任务（入队即开始下载，不存在需要「取消排队」的状态）。
    public func cancel(id: String) {
        remove(id: id)
    }

    public func remove(id: String) {
        ensureLoaded()
        cancelledIDs.insert(id)
        pausingIDs.remove(id)
        playingIDs.remove(id)
        tasks[id]?.cancel()
        tasks[id] = nil
        resumeData[id] = nil
        store.removeResumeData(id: id)
        if let path = records[id]?.localPath {
            try? FileManager.default.removeItem(atPath: path)
        }
        records[id] = nil
        persist()
        emit()
    }

    // MARK: - Delegate 回调

    func handleProgress(id: String, written: Int64, total: Int64) {
        guard var record = records[id] else { return }
        record.downloadedBytes = written
        if total > 0 { record.totalBytes = total }
        record.updatedAt = Date()
        records[id] = record
        emit()
    }

    func handleFinish(id: String, temporaryURL: URL) {
        // 取消与完成同时到达时以用户意图为准：丢弃文件，保持移除
        if cancelledIDs.remove(id) != nil {
            try? FileManager.default.removeItem(at: temporaryURL)
            return
        }
        guard var record = records[id] else { return }
        let destination = store.downloadsDirectory
            .appendingPathComponent(DownloadStore.destinationFileName(id: id, fileName: record.fileName))
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
            record.localPath = destination.path
            record.state = .completed
            // 服务端可能没有返回 Content-Length：以落盘文件大小为准，避免容量统计为 0
            let attributes = try? FileManager.default.attributesOfItem(atPath: destination.path)
            let fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? record.totalBytes
            record.totalBytes = fileSize
            record.downloadedBytes = fileSize
            record.updatedAt = Date()
            record.needsNewURL = false
            records[id] = record
            resumeData[id] = nil
            pausingIDs.remove(id)
            store.removeResumeData(id: id)
            persist()
            emit()
        } catch {
            record.state = .failed
            record.errorMessage = error.localizedDescription
            records[id] = record
            persist()
            emit()
        }
    }

    func handleError(id: String, message: String, resumeData data: Data?, linkExpired: Bool = false) {
        // 用户主动取消/移除：丢弃 URLSession 带回的 resumeData，保持移除状态
        if cancelledIDs.remove(id) != nil {
            pausingIDs.remove(id)
            store.removeResumeData(id: id)
            return
        }
        pausingIDs.remove(id)
        guard var record = records[id] else { return }
        if linkExpired {
            // 旧的签名地址已失效，断点数据里的地址也一样：作废，等待重新取链
            resumeData[id] = nil
            store.removeResumeData(id: id)
            record.state = .failed
            record.needsNewURL = true
            record.errorMessage = "下载地址已过期，点「继续」重新获取"
        } else if let data {
            resumeData[id] = data
            store.saveResumeData(data, id: id)
            record.state = .paused
        } else if record.state == .downloading {
            record.state = .failed
            record.errorMessage = message
        }
        record.updatedAt = Date()
        records[id] = record
        persist()
        emit()
    }

    // MARK: - 内部

    private func makeRequest(url: URL, headers: [String: String]) -> URLRequest {
        var request = URLRequest(url: url)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return request
    }

    private func updateState(id: String, to state: DownloadState) {
        guard var record = records[id] else { return }
        if state == .downloading || state == .queued {
            record.errorMessage = nil
        }
        record.state = state
        record.updatedAt = Date()
        records[id] = record
        persist()
    }

    private func persist() {
        store.save(snapshot())
    }

    private func emit() {
        let current = snapshot()
        for continuation in continuations.values {
            continuation.yield(current)
        }
    }
}
