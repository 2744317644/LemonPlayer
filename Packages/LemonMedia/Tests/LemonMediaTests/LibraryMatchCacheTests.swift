import XCTest
@testable import LemonMedia

final class LibraryMatchCacheTests: XCTestCase {
    private func makeCache(configuration: LibraryMatchCache.Configuration = .init()) -> LibraryMatchCache {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("match-cache-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return LibraryMatchCache(directory: directory, configuration: configuration)
    }

    private func sampleMatch() -> LibraryMatch {
        LibraryMatch(bangumiID: 1, title: "葬送的芙莉莲", coverURL: "https://img/1.jpg", year: 2023, score: 8.9)
    }

    func testNormalizationCollapsesCaseSpacesUnderscores() {
        XCTAssertEqual(LibraryMatchCache.normalize("葬送的 芙莉莲_Frieren"), LibraryMatchCache.normalize("葬送的芙莉莲_frieren"))
        XCTAssertEqual(LibraryMatchCache.normalize("A B"), "ab")
    }

    func testStoresAndReadsMatch() async {
        let cache = makeCache()
        await cache.store(sampleMatch(), for: "葬送的芙莉莲")
        let result = await cache.lookup(for: " 葬送的_芙莉莲 ")
        guard case .match(let match)? = result else {
            return XCTFail("应命中缓存")
        }
        XCTAssertEqual(match.bangumiID, 1)
        XCTAssertEqual(match.year, 2023)
    }

    func testMissIsCachedSeparately() async {
        let cache = makeCache()
        await cache.store(nil, for: "不存在的番")
        let result = await cache.lookup(for: "不存在的番")
        guard case .miss? = result else {
            return XCTFail("未命中应返回 .miss")
        }
    }

    func testSuccessExpiresAfterTTL() async {
        let cache = makeCache(configuration: .init(successTTL: 60, missTTL: 60))
        let start = Date()
        await cache.store(sampleMatch(), for: "标题", now: start)

        let within = await cache.lookup(for: "标题", now: start.addingTimeInterval(30))
        XCTAssertNotNil(within)

        let expired = await cache.lookup(for: "标题", now: start.addingTimeInterval(120))
        XCTAssertNil(expired)
    }

    func testMissUsesItsOwnTTL() async {
        let cache = makeCache(configuration: .init(successTTL: 3600, missTTL: 60))
        let start = Date()
        await cache.store(nil, for: "标题", now: start)

        let within = await cache.lookup(for: "标题", now: start.addingTimeInterval(30))
        guard case .miss? = within else { return XCTFail("应仍是未命中缓存") }

        let expired = await cache.lookup(for: "标题", now: start.addingTimeInterval(120))
        XCTAssertNil(expired)
    }

    func testTrimsWhenExceedingMaxEntries() async {
        let cache = makeCache(configuration: .init(maxEntries: 10))
        for index in 0..<20 {
            await cache.store(sampleMatch(), for: "标题\(index)", now: Date().addingTimeInterval(Double(index)))
        }
        let count = await cache.count()
        XCTAssertLessThanOrEqual(count, 10)
    }

    func testClearRemovesAllEntries() async {
        let cache = LibraryMatchCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        await cache.store(
            LibraryMatch(bangumiID: 1, title: "A", coverURL: nil, year: nil, score: nil),
            for: "A"
        )
        let before = await cache.count()
        XCTAssertEqual(before, 1)

        await cache.clear()

        let after = await cache.count()
        XCTAssertEqual(after, 0)
        let lookup = await cache.lookup(for: "A")
        XCTAssertNil(lookup)
    }

    func testOverrideDoesNotExpire() async {
        let cache = makeCache(configuration: .init(successTTL: 60, missTTL: 60))
        let start = Date()
        await cache.storeOverride(sampleMatch(), for: "标题", now: start)

        let result = await cache.lookup(for: "标题", now: start.addingTimeInterval(100 * 24 * 3600))
        guard case .match(let match)? = result else {
            return XCTFail("手动纠正的条目不应过期")
        }
        XCTAssertEqual(match.bangumiID, 1)
    }

    func testOverrideSurvivesTrimming() async {
        let cache = makeCache(configuration: .init(maxEntries: 10))
        await cache.storeOverride(sampleMatch(), for: "pinned", now: Date(timeIntervalSince1970: 0))
        for index in 0..<20 {
            await cache.store(sampleMatch(), for: "标题\(index)", now: Date(timeIntervalSince1970: Double(index + 1)))
        }
        let result = await cache.lookup(for: "pinned")
        guard case .match? = result else { return XCTFail("手动纠正的条目不应被淘汰") }
    }

    func testRemoveOverride() async {
        let cache = makeCache()
        await cache.storeOverride(sampleMatch(), for: "标题")
        let pinned = await cache.hasOverride(for: "标题")
        XCTAssertTrue(pinned)

        await cache.removeOverride(for: "标题")

        let lookup = await cache.lookup(for: "标题")
        XCTAssertNil(lookup)
        let stillPinned = await cache.hasOverride(for: "标题")
        XCTAssertFalse(stillPinned)
    }

    func testAutomaticEntryIsNotOverride() async {
        let cache = makeCache()
        await cache.store(sampleMatch(), for: "标题")
        let pinned = await cache.hasOverride(for: "标题")
        XCTAssertFalse(pinned)
    }

    func testClearRemovesOverridesWhenAsked() async {
        let cache = makeCache()
        await cache.storeOverride(sampleMatch(), for: "标题")
        await cache.clear(keepingOverrides: false)
        let pinned = await cache.hasOverride(for: "标题")
        XCTAssertFalse(pinned)
    }

    /// 「清除媒体库缓存」默认保留手动纠正：那是用户的手工劳动，误触一次不应丢掉。
    func testClearKeepsOverridesByDefault() async {
        let cache = makeCache()
        await cache.store(sampleMatch(), for: "自动")
        await cache.storeOverride(sampleMatch(), for: "纠正")
        await cache.clear()
        let automatic = await cache.lookup(for: "自动")
        XCTAssertNil(automatic)
        let pinned = await cache.hasOverride(for: "纠正")
        XCTAssertTrue(pinned)
        let count = await cache.overrideCount()
        XCTAssertEqual(count, 1)
    }

    /// 升级前写入的缓存文件没有 pinned 字段，仍需可读。
    func testDecodesEntriesWithoutPinnedField() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = base.appendingPathComponent("LemonPlayer", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = #"{"legacy": {"match": {"bangumiID": 7, "title": "旧缓存", "coverURL": null, "year": null, "score": null}, "savedAt": 0}}"#
        try Data(json.utf8).write(to: folder.appendingPathComponent("match-cache.json"))

        let cache = LibraryMatchCache(directory: base)
        let result = await cache.lookup(for: "legacy", now: Date(timeIntervalSinceReferenceDate: 1))
        guard case .match(let match)? = result else { return XCTFail("旧格式缓存应可读取") }
        XCTAssertEqual(match.bangumiID, 7)
    }

}
