import XCTest
@testable import LemonMedia

final class PosterCacheTests: XCTestCase {
    private let cover = URL(string: "https://lain.bgm.tv/pic/cover/l/e5/69/265_Z5Uou.jpg")!

    private func makeBase() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func path(of url: URL, in base: URL) -> String {
        base.appendingPathComponent("LemonPlayer", isDirectory: true)
            .appendingPathComponent("posters", isDirectory: true)
            .appendingPathComponent(PosterCache.key(for: url)).path
    }

    func testKeyIsStableAndURLSpecific() {
        XCTAssertEqual(PosterCache.key(for: cover), PosterCache.key(for: cover))
        XCTAssertNotEqual(PosterCache.key(for: cover), PosterCache.key(for: URL(string: "https://img/other.jpg")!))
        XCTAssertFalse(PosterCache.key(for: cover).contains("/"))
    }

    func testStoreThenRead() async {
        let cache = PosterCache(directory: makeBase())
        let data = Data(repeating: 0xAB, count: 16)

        await cache.store(data, for: cover)

        let loaded = await cache.data(for: cover)
        XCTAssertEqual(loaded, data)
        let other = await cache.data(for: URL(string: "https://img/other.jpg")!)
        XCTAssertNil(other)
    }

    func testPersistsAcrossInstances() async {
        let base = makeBase()
        await PosterCache(directory: base).store(Data([1, 2, 3]), for: cover)
        let loaded = await PosterCache(directory: base).data(for: cover)
        XCTAssertEqual(loaded, Data([1, 2, 3]))
    }

    func testRemoveAll() async {
        let cache = PosterCache(directory: makeBase())
        await cache.store(Data([1, 2, 3]), for: cover)

        await cache.removeAll()

        let loaded = await cache.data(for: cover)
        XCTAssertNil(loaded)
        let bytes = await cache.totalBytes()
        XCTAssertEqual(bytes, 0)
    }

    func testEvictsOldestWhenOverLimit() async throws {
        let base = makeBase()
        let cache = PosterCache(directory: base, maxBytes: 30)
        let second = URL(string: "https://img/2.jpg")!
        let third = URL(string: "https://img/3.jpg")!
        let data = Data(repeating: 0, count: 16)

        await cache.store(data, for: cover)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 100)],
            ofItemAtPath: path(of: cover, in: base)
        )
        await cache.store(data, for: second)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 200)],
            ofItemAtPath: path(of: second, in: base)
        )
        // 第三张写入后共 48 字节 > 30：淘汰第一张（剩 32 > 30），再淘汰第二张（剩 16）
        await cache.store(data, for: third)

        let first = await cache.data(for: cover)
        let secondData = await cache.data(for: second)
        let thirdData = await cache.data(for: third)
        XCTAssertNil(first)
        XCTAssertNil(secondData)
        XCTAssertNotNil(thirdData)
        let bytes = await cache.totalBytes()
        XCTAssertEqual(bytes, 16)
    }
}
