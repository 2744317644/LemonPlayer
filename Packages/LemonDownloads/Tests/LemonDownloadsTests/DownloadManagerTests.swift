import XCTest
import LemonCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import LemonDownloads

final class DownloadManagerTests: XCTestCase {
    private func makeStore() -> DownloadStore {
        DownloadStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("download-manager-\(UUID().uuidString)", isDirectory: true))
    }

    /// 不联网的假会话：任务对象照常创建，但不真正启动传输。
    private final class FakeDownloadSession: DownloadSession, @unchecked Sendable {
        private let session = URLSession(configuration: .default)
        var startedCount = 0
        /// 最近一次创建任务用的请求（检查重新下载时是否带上了请求头）
        var lastRequest: URLRequest?


        func downloadTask(with request: URLRequest) -> URLSessionDownloadTask {
            lastRequest = request
            return session.downloadTask(with: request)
        }

        func downloadTask(withResumeData data: Data) -> URLSessionDownloadTask {
            session.downloadTask(withResumeData: data)
        }

        func start(_ task: URLSessionDownloadTask) {
            startedCount += 1
        }

        func allTasks() async -> [URLSessionTask] { [] }

        func invalidate() {}
    }

    private func makeManager(transport: FakeDownloadSession = FakeDownloadSession()) async -> DownloadManager {
        let manager = DownloadManager(store: makeStore(), transport: transport)
        await manager.waitUntilReady()
        return manager
    }

    private func firstRecord(_ manager: DownloadManager) async throws -> DownloadRecord {
        let list = await manager.snapshot()
        return try XCTUnwrap(list.first)
    }

    /// 一个不会真正下载的地址：任务会异步失败，不影响这里验证同步状态。
    private let url = URL(string: "https://127.0.0.1:9/video.mkv")!

    func testProgressFractionClamped() {
        let over = DownloadRecord(id: "x", fileName: "x", parentID: "", totalBytes: 100, downloadedBytes: 150)
        XCTAssertEqual(over.progressFraction, 1.0)
        let unknown = DownloadRecord(id: "y", fileName: "y", parentID: "", totalBytes: 0, downloadedBytes: 10)
        XCTAssertEqual(unknown.progressFraction, 0)
    }

    /// 重复加入：下载中 / 已完成不重复起任务；已暂停的继续。
    func testEnqueueReportsExistingStates() async {
        let manager = await makeManager()
        let first = await manager.enqueue(fileID: "f1", fileName: "a.mkv", parentID: "p", url: url, headers: [:])
        XCTAssertEqual(first, .enqueued)
        let again = await manager.enqueue(fileID: "f1", fileName: "a.mkv", parentID: "p", url: url, headers: [:])
        XCTAssertEqual(again, .alreadyDownloading)

        await manager.pause(id: "f1")
        let resumed = await manager.enqueue(fileID: "f1", fileName: "a.mkv", parentID: "p", url: url, headers: [:])
        XCTAssertEqual(resumed, .resumed)
        await manager.remove(id: "f1")
    }

    func testEnqueueWhenCompletedDoesNothing() async throws {
        let store = makeStore()
        store.save([
            DownloadRecord(id: "done", fileName: "a.mkv", parentID: "p", state: .completed, totalBytes: 10, downloadedBytes: 10)
        ])
        let manager = DownloadManager(store: store, transport: FakeDownloadSession())
        await manager.waitUntilReady()
        let result = await manager.enqueue(fileID: "done", fileName: "a.mkv", parentID: "p", url: url, headers: [:])
        XCTAssertEqual(result, .alreadyCompleted)
        // 已下载字节只统计已完成的任务
        let bytes = await manager.totalDownloadedBytes()
        XCTAssertEqual(bytes, 10)
        let count = await manager.completedCount()
        XCTAssertEqual(count, 1)
    }

    /// 列表按入队时间排序，进度刷新不会让行来回跳。
    func testSnapshotOrderedByCreationNotProgress() async throws {
        let store = makeStore()
        let old = Date(timeIntervalSince1970: 100)
        let newer = Date(timeIntervalSince1970: 200)
        store.save([
            DownloadRecord(id: "old", fileName: "a.mkv", parentID: "p", state: .downloading, updatedAt: old, createdAt: old),
            DownloadRecord(id: "new", fileName: "b.mkv", parentID: "p", state: .downloading, updatedAt: newer, createdAt: newer)
        ])
        let manager = DownloadManager(store: store, transport: FakeDownloadSession())
        await manager.waitUntilReady()
        // 旧任务的进度更新（updatedAt 变新）不改变顺序
        await manager.handleProgress(id: "old", written: 5, total: 10)
        let order = await manager.snapshot().map(\.id)
        XCTAssertEqual(order.first, "new")
        // 旧版本记录没有 createdAt：回退到 updatedAt
        let legacy = try JSONDecoder().decode(
            DownloadRecord.self,
            from: Data(#"{"id":"l","fileName":"x","parentID":"","state":"failed","totalBytes":0,"downloadedBytes":0,"updatedAt":500}"#.utf8)
        )
        XCTAssertEqual(legacy.createdAt, legacy.updatedAt)
        XCTAssertEqual(legacy.needsNewURL, false)
    }

    /// 直链过期（403）：任务标记为需要重新取链，「继续」不能再用旧地址；取到新地址后从头下载。
    func testExpiredLinkRequiresRestart() async throws {
        let manager = await makeManager()
        _ = await manager.enqueue(fileID: "f1", fileName: "a.mkv", parentID: "p", url: url, headers: [:])
        await manager.handleError(id: "f1", message: "HTTP 403", resumeData: nil, linkExpired: true)

        let snapshot = await manager.snapshot()
        var record = try XCTUnwrap(snapshot.first)
        XCTAssertEqual(record.state, .failed)
        XCTAssertTrue(record.needsNewURL)
        let needing = await manager.recordsNeedingNewURL()
        XCTAssertEqual(needing.count, 1)
        // 没有新地址时 resume 不做任何事
        let resumed = await manager.resume(id: "f1")
        XCTAssertFalse(resumed)

        let restarted = await manager.restart(id: "f1", url: URL(string: "https://127.0.0.1:9/new.mkv")!, headers: [:])
        XCTAssertTrue(restarted)
        let restartedSnapshot = await manager.snapshot()
        record = try XCTUnwrap(restartedSnapshot.first)
        XCTAssertFalse(record.needsNewURL)
        XCTAssertEqual(record.downloadedBytes, 0)
        await manager.remove(id: "f1")
    }

    func testOrdinaryFailureKeepsResumePath() async throws {
        let manager = await makeManager()
        _ = await manager.enqueue(fileID: "f1", fileName: "a.mkv", parentID: "p", url: url, headers: [:])
        await manager.handleError(id: "f1", message: "network lost", resumeData: nil)
        let record = try await firstRecord(manager)
        XCTAssertEqual(record.state, .failed)
        XCTAssertFalse(record.needsNewURL)
        await manager.remove(id: "f1")
    }

    /// 还没收到数据就暂停：没有断点数据，继续时用原直链从头下载，而不是报「断点失效」。
    func testResumeWithoutResumeDataRestartsFromSourceURL() async throws {
        let store = makeStore()
        store.save([
            DownloadRecord(
                id: "f1", fileName: "a.mkv", parentID: "p", state: .paused,
                sourceURL: url.absoluteString, requestHeaders: ["Referer": "https://www.guangyapan.com/"]
            )
        ])
        let manager = DownloadManager(store: store, transport: FakeDownloadSession())
        let resumed = await manager.resume(id: "f1")
        XCTAssertTrue(resumed)
        let record = try await firstRecord(manager)
        // 用原直链重新开始：没有「断点失效」的错误，进度从 0 起算
        XCTAssertNil(record.errorMessage)
        XCTAssertEqual(record.downloadedBytes, 0)
        await manager.remove(id: "f1")
    }

    func testResumeWithoutAnythingFailsWithHint() async throws {
        let store = makeStore()
        store.save([DownloadRecord(id: "f1", fileName: "a.mkv", parentID: "p", state: .paused)])
        let manager = DownloadManager(store: store, transport: FakeDownloadSession())
        await manager.waitUntilReady()
        let resumed = await manager.resume(id: "f1")
        XCTAssertFalse(resumed)
        let record = try await firstRecord(manager)
        XCTAssertEqual(record.state, .failed)
        XCTAssertNotNil(record.errorMessage)
    }

    /// 取消即移除：不会留下只有「删除」可点的已取消行。
    func testCancelRemovesRecord() async throws {
        let store = makeStore()
        let manager = DownloadManager(store: store, transport: FakeDownloadSession())
        _ = await manager.enqueue(fileID: "f1", fileName: "a.mkv", parentID: "p", url: url, headers: [:])
        await manager.cancel(id: "f1")
        let snapshot = await manager.snapshot()
        XCTAssertTrue(snapshot.isEmpty)
        XCTAssertTrue(store.load().isEmpty)
    }

    func testPlaybackStartedProtectsRecordAndRecordsTime() async throws {
        let store = makeStore()
        store.save([
            DownloadRecord(id: "f1", fileName: "a.mkv", parentID: "p", state: .completed, totalBytes: 100, downloadedBytes: 100)
        ])
        let manager = DownloadManager(store: store, transport: FakeDownloadSession())
        await manager.waitUntilReady()
        let before = await manager.previewStorageEviction(maxBytes: 50)
        XCTAssertEqual(before.map(\.id), ["f1"])
        await manager.playbackStarted(fileID: "f1")
        let after = await manager.previewStorageEviction(maxBytes: 50)
        XCTAssertTrue(after.isEmpty)
        let record = try await firstRecord(manager)
        XCTAssertNotNil(record.lastPlayedAt)
        await manager.playbackFinished(fileID: "f1")
        let released = await manager.previewStorageEviction(maxBytes: 50)
        XCTAssertEqual(released.map(\.id), ["f1"])
    }

    /// 容量清理：最久未播放的先删，删到不超过上限为止。
    func testEvictionRemovesLeastRecentlyPlayedFirst() async throws {
        let store = makeStore()
        let played = Date(timeIntervalSince1970: 1000)
        store.save([
            DownloadRecord(id: "never", fileName: "a.mkv", parentID: "p", state: .completed, totalBytes: 60, downloadedBytes: 60),
            DownloadRecord(id: "recent", fileName: "b.mkv", parentID: "p", state: .completed, totalBytes: 60, downloadedBytes: 60, lastPlayedAt: played),
            DownloadRecord(id: "partial", fileName: "c.mkv", parentID: "p", state: .downloading, totalBytes: 60, downloadedBytes: 30)
        ])
        let manager = DownloadManager(store: store, transport: FakeDownloadSession())
        await manager.waitUntilReady()
        let preview = await manager.previewStorageEviction(maxBytes: 100)
        XCTAssertEqual(preview.map(\.id), ["never"])
        await manager.enforceStorageLimit(maxBytes: 100)
        let remaining = await manager.snapshot().map(\.id).sorted()
        XCTAssertEqual(remaining, ["partial", "recent"])
        let bytes = await manager.totalDownloadedBytes()
        XCTAssertEqual(bytes, 60)
    }

    func testDestinationFileNameKeepsExtensionAndLimit() {
        let long = String(repeating: "很长的发布名", count: 60) + "[1080p].mkv"
        let name = DownloadStore.destinationFileName(id: "123456", fileName: long)
        XCTAssertLessThanOrEqual(name.utf8.count, 200)
        XCTAssertTrue(name.hasSuffix(".mkv"))
        XCTAssertTrue(name.hasPrefix("123456-"))
        XCTAssertEqual(
            DownloadStore.destinationFileName(id: "1", fileName: "a/b:c.mkv"),
            "1-a_b_c.mkv"
        )
        XCTAssertEqual(DownloadStore.destinationFileName(id: "1", fileName: "noext"), "1-noext")
    }

    func testHandleFinishUsesSafeFileName() async throws {
        let manager = await makeManager()
        _ = await manager.enqueue(fileID: "f1", fileName: "a/b:c.mkv", parentID: "p", url: url, headers: [:])
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("finish-\(UUID().uuidString)")
        try Data([1, 2, 3]).write(to: temporary)
        await manager.handleFinish(id: "f1", temporaryURL: temporary)
        let record = try await firstRecord(manager)
        XCTAssertEqual(record.state, .completed)
        XCTAssertEqual(record.downloadedBytes, 3)
        XCTAssertTrue(record.localPath?.hasSuffix("f1-a_b_c.mkv") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: record.localPath!))
        await manager.remove(id: "f1")
    }

    /// 没有断点数据时用原直链重下，必须带上入队时的 Referer / User-Agent（CDN 会校验）。
    func testRestartFromSourceURLKeepsRequestHeaders() async throws {
        let transport = FakeDownloadSession()
        let manager = DownloadManager(store: makeStore(), transport: transport)
        await manager.waitUntilReady()
        let headers = ["Referer": "https://www.guangyapan.com/", "User-Agent": "lemon"]
        _ = await manager.enqueue(fileID: "f1", fileName: "a.mkv", parentID: "p", url: url, headers: headers)
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "Referer"), "https://www.guangyapan.com/")

        // 还没收到任何数据就暂停（没有断点数据），再继续
        await manager.pause(id: "f1")
        await manager.handleError(id: "f1", message: "cancelled", resumeData: nil)
        transport.lastRequest = nil
        let resumed = await manager.resume(id: "f1")
        XCTAssertTrue(resumed)
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "Referer"), "https://www.guangyapan.com/")
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "User-Agent"), "lemon")
        await manager.remove(id: "f1")
    }

    /// 旧版本记录既没有断点也没有请求头：直接标记为需要重新取链，而不是拿不带请求头的旧地址去试。
    func testLegacyRecordWithoutHeadersNeedsNewURL() async throws {
        let store = makeStore()
        store.save([
            DownloadRecord(id: "f1", fileName: "a.mkv", parentID: "p", state: .paused, sourceURL: url.absoluteString)
        ])
        let manager = DownloadManager(store: store, transport: FakeDownloadSession())
        await manager.waitUntilReady()
        let resumed = await manager.resume(id: "f1")
        XCTAssertFalse(resumed)
        let record = try await firstRecord(manager)
        XCTAssertEqual(record.state, .failed)
        XCTAssertTrue(record.needsNewURL)
    }

    /// 同一次运行里换账号登录：下载列表切换到新账号，不再显示上一个账号的任务。
    func testUseAccountSwitchesRecords() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("download-account-\(UUID().uuidString)", isDirectory: true)
        let manager = DownloadManager(
            store: DownloadStore(directory: base, account: "a"),
            transport: FakeDownloadSession()
        )
        await manager.waitUntilReady()
        _ = await manager.enqueue(fileID: "mine", fileName: "a.mkv", parentID: "p", url: url, headers: [:])
        let mine = await manager.snapshot().map(\.id)
        XCTAssertEqual(mine, ["mine"])

        await manager.useAccount("b")
        let other = await manager.snapshot()
        XCTAssertTrue(other.isEmpty)
        // 换回原账号：记录还在
        await manager.useAccount("a")
        let back = await manager.snapshot().map(\.id)
        XCTAssertEqual(back, ["mine"])
        try? FileManager.default.removeItem(at: base)
    }

    /// 旧版（未按账号隔离）的下载只会被第一个登录的账号认领一次。
    func testLegacyDownloadsAreAdoptedOnlyOnce() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("download-legacy-once-\(UUID().uuidString)", isDirectory: true)
        let legacyRoot = base.appendingPathComponent("LemonPlayer", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyRoot, withIntermediateDirectories: true)
        DownloadStore(directory: base, account: AccountScope.legacy).save([
            DownloadRecord(id: "f1", fileName: "a.mkv", parentID: "p", state: .completed,
                           totalBytes: 1, downloadedBytes: 1)
        ])

        let first = DownloadStore(directory: base, account: "a")
        XCTAssertEqual(first.adoptLegacyDownloadsIfNeeded()?.count, 1)
        // 第二个账号不会再认领同一批记录
        XCTAssertNil(DownloadStore(directory: base, account: "b").adoptLegacyDownloadsIfNeeded())
        XCTAssertTrue(DownloadStore(directory: base, account: "b").load().isEmpty)
        // 原记录改名保留，没有丢失
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: legacyRoot.appendingPathComponent("downloads.migrated.json").path)
        )
        try? FileManager.default.removeItem(at: base)
    }

    /// 旧版本（未按账号隔离）的下载记录与文件，首次以账号身份访问时搬到账号目录。
    func testAdoptLegacyDownloads() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("download-legacy-\(UUID().uuidString)", isDirectory: true)
        let legacyRoot = base.appendingPathComponent("LemonPlayer", isDirectory: true)
        let legacyDownloads = legacyRoot.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDownloads, withIntermediateDirectories: true)
        let file = legacyDownloads.appendingPathComponent("f1-Show - 01.mkv")
        try Data([9]).write(to: file)
        let legacy = DownloadStore(directory: base, account: AccountScope.legacy)
        legacy.save([
            DownloadRecord(id: "f1", fileName: "Show - 01.mkv", parentID: "p", state: .completed,
                           totalBytes: 1, downloadedBytes: 1, localPath: file.path)
        ])

        let scoped = DownloadStore(directory: base, account: "u1")
        let adopted = try XCTUnwrap(scoped.adoptLegacyDownloadsIfNeeded())
        XCTAssertEqual(adopted.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: adopted[0].localPath!))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(scoped.load().first?.localPath, adopted[0].localPath)
        // 再迁一次不会重复
        XCTAssertNil(scoped.adoptLegacyDownloadsIfNeeded())
        // 未隔离账号（旧位置）无需迁移
        XCTAssertNil(legacy.adoptLegacyDownloadsIfNeeded())
        try? FileManager.default.removeItem(at: base)
    }
}
