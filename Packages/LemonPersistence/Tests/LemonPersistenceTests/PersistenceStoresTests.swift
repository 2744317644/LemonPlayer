import XCTest
@testable import LemonPersistence

/// Linux 上的 UserDefaults 不是 Sendable：每个存储各拿一个指向同一 suite 的实例，避免跨执行域传递同一个对象。
final class PersistenceStoresTests: XCTestCase {
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "persistence-\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// Linux 上的 UserDefaults 不是 Sendable：让存储在自己的执行域里创建实例。
    private func defaults() -> @Sendable () -> UserDefaults {
        let name = suiteName!
        return { UserDefaults(suiteName: name)! }
    }

    /// 「关闭字幕」要被记住：下次播放不再自动匹配。
    func testSubtitleDisabledIsRemembered() async {
        let store = SubtitlePreferenceStore(defaults: defaults(), account: "a")
        await store.save(SubtitlePreference(offset: 1.5, subtitlesDisabled: true), for: "f1")
        let loaded = await store.preference(for: "f1")
        XCTAssertEqual(loaded?.shouldSkipAutoMatch, true)
        XCTAssertEqual(loaded?.offset, 1.5)

        // 重新选了字幕后恢复正常记忆
        await store.save(SubtitlePreference(primaryFileName: "a.srt", offset: 0, subtitlesDisabled: true), for: "f2")
        let restored = await store.preference(for: "f2")
        XCTAssertEqual(restored?.shouldSkipAutoMatch, false)
    }

    /// 选过的内嵌字幕轨要记住：下次播放恢复它，而不是重新匹配外挂字幕。
    func testEmbeddedSubtitleChoiceIsRemembered() async {
        let store = SubtitlePreferenceStore(defaults: defaults(), account: "a")
        await store.save(SubtitlePreference(offset: 0.5, embeddedSubtitleID: 3), for: "f1")
        let loaded = await store.preference(for: "f1")
        XCTAssertEqual(loaded?.embeddedSubtitleID, 3)
        XCTAssertNil(loaded?.primaryFileName)
        XCTAssertFalse(loaded?.shouldSkipAutoMatch ?? true)
    }

    /// 旧数据没有 subtitlesDisabled 字段，仍然可读且视为未关闭。
    func testLegacySubtitlePreferenceDecodes() throws {
        let legacy = Data(#"{"f1":{"primaryFileName":"a.ass","offset":0.5}}"#.utf8)
        let decoded = try JSONDecoder().decode([String: SubtitlePreference].self, from: legacy)
        XCTAssertFalse(decoded["f1"]!.shouldSkipAutoMatch)
    }

    func testSubtitlePreferencesAreIsolatedPerAccount() async {
        await SubtitlePreferenceStore(defaults: defaults(), account: "a").save(
            SubtitlePreference(primaryFileName: "a.srt"), for: "f1"
        )
        let other = await SubtitlePreferenceStore(defaults: defaults(), account: "b").preference(for: "f1")
        XCTAssertNil(other)
        let own = await SubtitlePreferenceStore(defaults: defaults(), account: "a").preference(for: "f1")
        XCTAssertEqual(own?.primaryFileName, "a.srt")
    }

    func testRecentExcludesFinishedItems() async {
        let store = PlaybackProgressStore(defaults: defaults())
        await store.save(PlaybackProgress(fileID: "done", position: 1435, duration: 1440, fileName: "a.mkv"), force: true)
        await store.save(PlaybackProgress(fileID: "half", position: 600, duration: 1440, fileName: "b.mkv"), force: true)
        await store.save(PlaybackProgress(fileID: "unknown", position: 30, duration: 0, fileName: "c.mkv"), force: true)
        let recent = await store.recent()
        XCTAssertEqual(Set(recent.map(\.fileID)), ["half", "unknown"])
        // 自然播完后删除记录，不再出现在「继续观看」
        await store.remove(fileID: "done")
        let done = await store.progress(for: "done")
        XCTAssertNil(done)
    }

    /// 播放中频繁保存：首次立即落盘，之后在间隔内只更新内存；flush 立即落盘。
    func testProgressSaveIsThrottledUntilFlush() async throws {
        let key = "lemonplayer.playback.progress"
        let store = PlaybackProgressStore(defaults: defaults(), account: "_legacy", minPersistInterval: 60)
        await store.save(PlaybackProgress(fileID: "f1", position: 10, duration: 100), force: false)
        let first = try JSONDecoder().decode(
            [String: PlaybackProgress].self,
            from: try XCTUnwrap(UserDefaults(suiteName: suiteName)?.data(forKey: key))
        )
        XCTAssertEqual(first["f1"]?.position, 10)

        // 间隔内的第二次保存：内存里更新，磁盘上还是上一次的值
        await store.save(PlaybackProgress(fileID: "f1", position: 25, duration: 100), force: false)
        let inMemory = await store.progress(for: "f1")
        XCTAssertEqual(inMemory?.position, 25)
        let onDisk = try JSONDecoder().decode(
            [String: PlaybackProgress].self,
            from: try XCTUnwrap(UserDefaults(suiteName: suiteName)?.data(forKey: key))
        )
        XCTAssertEqual(onDisk["f1"]?.position, 10)

        await store.flush()
        let flushed = try JSONDecoder().decode(
            [String: PlaybackProgress].self,
            from: try XCTUnwrap(UserDefaults(suiteName: suiteName)?.data(forKey: key))
        )
        XCTAssertEqual(flushed["f1"]?.position, 25)
    }

    func testProgressStoreRoundTripAcrossInstances() async {
        await PlaybackProgressStore(defaults: defaults(), account: "a").save(
            PlaybackProgress(fileID: "f1", position: 42, duration: 100, fileName: "x.mkv"), force: true
        )
        let other = await PlaybackProgressStore(defaults: defaults(), account: "a").progress(for: "f1")
        XCTAssertEqual(other?.position, 42)
        let stranger = await PlaybackProgressStore(defaults: defaults(), account: "b").progress(for: "f1")
        XCTAssertNil(stranger)
    }

    func testRateStoreRoundTrip() async {
        let store = PlaybackRateStore(defaults: defaults(), account: "a")
        let initial = await store.load()
        XCTAssertEqual(initial, 1)
        await store.save(1.5)
        let loaded = await PlaybackRateStore(defaults: defaults(), account: "a").load()
        XCTAssertEqual(loaded, 1.5)
    }
}
