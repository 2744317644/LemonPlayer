import XCTest
@testable import LemonGuangya

/// 全盘遍历：单个目录失败不能让结果「看起来是空的」。
final class MediaScanWalkTests: XCTestCase {
    private static func folder(_ id: String, parent: String = "", name: String? = nil) -> GuangyaFile {
        GuangyaFile(id: id, parentID: parent, name: name ?? id, size: 0, kind: .folder)
    }

    private static func video(_ id: String, parent: String) -> GuangyaFile {
        GuangyaFile(id: id, parentID: parent, name: "\(id).mkv", size: 1, kind: .video)
    }

    func testCompleteScanHasNoFailures() async throws {
        let result = try await GuangyaFileService.walk(
            pageSize: 100, maxPages: 2, maxFolders: 10, maxFiles: 100, isExtrasFolder: { _ in false }
        ) { parent, _ in
            if parent == "" { return FileListPage(total: 1, items: [Self.folder("a")]) }
            return FileListPage(total: 1, items: [Self.video("v1", parent: "a")])
        }
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(result.folders.map(\.id), ["a"])
        XCTAssertEqual(result.files.map(\.id), ["v1"])
    }

    func testFailedFolderIsCountedAndScanContinues() async throws {
        let result = try await GuangyaFileService.walk(
            pageSize: 100, maxPages: 2, maxFolders: 10, maxFiles: 100, isExtrasFolder: { _ in false }
        ) { parent, _ in
            switch parent {
            case "": return FileListPage(total: 3, items: [Self.folder("a"), Self.folder("b"), Self.folder("c")])
            case "b": throw URLError(.timedOut)
            case "c": return FileListPage(total: 1, items: [Self.video("v3", parent: "c")])
            default: return FileListPage(total: 1, items: [Self.video("v1", parent: "a")])
            }
        }
        XCTAssertEqual(result.failedFolderCount, 1)
        XCTAssertFalse(result.isComplete)
        // 失败目录之后的其他目录仍然被扫描
        XCTAssertEqual(result.files.map(\.id).sorted(), ["v1", "v3"])
    }

    func testAuthFailureStillThrows() async {
        do {
            _ = try await GuangyaFileService.walk(
                pageSize: 100, maxPages: 2, maxFolders: 10, maxFiles: 100, isExtrasFolder: { _ in false }
            ) { _, _ in throw GuangyaError.tokenExpired }
            XCTFail("expected auth failure to propagate")
        } catch {
            XCTAssertEqual(error as? GuangyaError, .tokenExpired)
        }
    }

    func testExtrasFolderSkippedWhenParentHasVideo() {
        let items = [
            Self.video("v1", parent: "p"),
            Self.folder("extras", parent: "p"),
            Self.folder("[Group] Show S2 [1080p]", parent: "p")
        ]
        let kept = GuangyaFileService.subfoldersToScan(in: items) { name in name == "extras" }
        XCTAssertEqual(kept.map(\.id), ["[Group] Show S2 [1080p]"])
    }
}
