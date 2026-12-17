import XCTest
@testable import LemonMedia

/// 用桩数据测试自动匹配的编排（顺序、缓存策略、TMDB 过滤）。
final class LibraryAutoMatcherTests: XCTestCase {
    private final class StubBangumi: BangumiSearching, @unchecked Sendable {
        var subjectsByKeyword: [String: [BangumiSubject]] = [:]
        var episodes: [Int: [BangumiEpisode]] = [:]
        var failEpisodes = false
        var searchError: Error?
        var detail: BangumiSubject?

        func subject(id: Int) async throws -> BangumiSubject {
            if let detail { return detail }
            throw BangumiError.requestFailed(statusCode: 500)
        }

        func searchSubjects(keyword: String, limit: Int, type: Int) async throws -> [BangumiSubject] {
            if let searchError { throw searchError }
            return subjectsByKeyword[keyword] ?? []
        }

        func episodes(subjectID: Int, type: Int, limit: Int) async throws -> [BangumiEpisode] {
            if failEpisodes { throw BangumiError.requestFailed(statusCode: 429) }
            return episodes[subjectID] ?? []
        }
    }

    private final class StubTMDB: TMDBSearching, @unchecked Sendable {
        var results: [TMDBSearchResult] = []
        func search(_ query: String, language: String) async throws -> [TMDBSearchResult] { results }
    }

    private func subject(_ id: Int, _ name: String) -> BangumiSubject {
        let json = #"{"id": \#(id), "name": "\#(name)", "name_cn": "\#(name)"}"#
        return try! JSONDecoder().decode(BangumiSubject.self, from: Data(json.utf8))
    }

    private func makeCache() -> LibraryMatchCache {
        LibraryMatchCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    func testMatchIsCachedWithEpisodeTitles() async {
        let bangumi = StubBangumi()
        bangumi.subjectsByKeyword = ["孤独摇滚": [subject(1, "孤独摇滚")]]
        bangumi.episodes[1] = [
            try! JSONDecoder().decode(BangumiEpisode.self, from: Data(#"{"id": 11, "ep": 1, "name_cn": "吉他英雄"}"#.utf8))
        ]
        let cache = makeCache()

        let match = await LibraryAutoMatcher.match(title: "孤独摇滚", client: bangumi, cache: cache)
        XCTAssertEqual(match?.bangumiID, 1)
        XCTAssertEqual(match?.titles[1], "吉他英雄")

        // 第二次直接读缓存，不再请求 Bangumi
        bangumi.subjectsByKeyword = [:]
        let cached = await LibraryAutoMatcher.match(title: "孤独摇滚", client: bangumi, cache: cache)
        XCTAssertEqual(cached?.bangumiID, 1)
    }

    /// 分集标题请求失败时：返回匹配结果，但不写缓存（否则之后 30 天都没有分集标题）。
    func testEpisodeTitleFailureIsNotCached() async {
        let bangumi = StubBangumi()
        bangumi.subjectsByKeyword = ["孤独摇滚": [subject(1, "孤独摇滚")]]
        bangumi.failEpisodes = true
        let cache = makeCache()

        let match = await LibraryAutoMatcher.match(title: "孤独摇滚", client: bangumi, cache: cache)
        XCTAssertEqual(match?.bangumiID, 1)
        XCTAssertEqual(match?.titles, [:])
        let stored = await cache.lookup(for: "孤独摇滚")
        XCTAssertNil(stored)
    }

    /// 升级前缓存的匹配结果没有简介：下次扫描时补取一次并写回缓存。
    func testCachedMatchWithoutSummaryIsCompleted() async throws {
        let bangumi = StubBangumi()
        bangumi.detail = try JSONDecoder().decode(
            BangumiSubject.self,
            from: Data(#"{"id": 1, "name": "S", "name_cn": "番剧", "summary": "简介"}"#.utf8)
        )
        let cache = makeCache()
        let old = LibraryMatch(bangumiID: 1, title: "番剧", coverURL: nil, year: nil, score: nil, episodeTitles: [1: "一"])
        await cache.store(old, for: "番剧")

        let completed = await LibraryAutoMatcher.match(title: "番剧", client: bangumi, cache: cache)
        XCTAssertEqual(completed?.summary, "简介")
        XCTAssertEqual(completed?.titles[1], "一")
        // 缓存已更新
        let again = await LibraryAutoMatcher.match(title: "番剧", client: bangumi, cache: cache)
        XCTAssertEqual(again?.summary, "简介")
    }

    func testRateLimitIsNotCachedAsMiss() async {
        let bangumi = StubBangumi()
        bangumi.searchError = BangumiError.requestFailed(statusCode: 429)
        let cache = makeCache()
        let match = await LibraryAutoMatcher.match(title: "标题", client: bangumi, cache: cache)
        XCTAssertNil(match)
        let stored = await cache.lookup(for: "标题")
        XCTAssertNil(stored)
    }

    /// 标题含 live 的番剧仍会匹配（整词判断非番剧）。
    func testLoveLiveIsStillMatched() async {
        let bangumi = StubBangumi()
        bangumi.subjectsByKeyword = ["Love Live!": [subject(2, "Love Live!")]]
        let match = await LibraryAutoMatcher.match(title: "Love Live!", client: bangumi, cache: makeCache())
        XCTAssertEqual(match?.bangumiID, 2)
    }

    func testNonAnimeFallsBackToTMDBAndSkipsBangumi() async {
        let bangumi = StubBangumi()
        bangumi.subjectsByKeyword = ["Inori Minase 1st LIVE": [subject(9, "错误条目")]]
        let tmdb = StubTMDB()
        let match = await LibraryAutoMatcher.match(title: "Inori Minase 1st LIVE", client: bangumi, cache: makeCache(), tmdb: tmdb)
        XCTAssertNil(match)
        let stored = await makeCache().lookup(for: "x")
        XCTAssertNil(stored)
    }

    func testTMDBResultIsUsedWhenBangumiMisses() async throws {
        let json = #"{"id": 5, "media_type": "tv", "name": "剧名", "first_air_date": "2024-01-01", "vote_average": 8.0}"#
        let result = try JSONDecoder().decode(TMDBSearchResult.self, from: Data(json.utf8))
        let tmdb = StubTMDB()
        tmdb.results = [result]
        let match = await LibraryAutoMatcher.match(title: "某部剧", client: StubBangumi(), cache: makeCache(), tmdb: tmdb)
        XCTAssertEqual(match?.title, "剧名")
        XCTAssertEqual(match?.year, 2024)
    }

    func testTMDBIgnoresPeople() throws {
        func result(_ type: String?) throws -> TMDBSearchResult {
            let typeJSON = type.map { "\"\($0)\"" } ?? "null"
            let json = #"{"id": 1, "media_type": \#(typeJSON), "name": "n"}"#
            return try JSONDecoder().decode(TMDBSearchResult.self, from: Data(json.utf8))
        }
        XCTAssertTrue(TMDBClient.isTitle(try result("tv")))
        XCTAssertTrue(TMDBClient.isTitle(try result("movie")))
        XCTAssertFalse(TMDBClient.isTitle(try result("person")))
        XCTAssertFalse(TMDBClient.isTitle(try result(nil)))
    }

    func testEpisodeTitlesPreferChinese() {
        let episodes = [
            try! JSONDecoder().decode(BangumiEpisode.self, from: Data(#"{"id": 1, "ep": 2, "sort": 12, "name": "Journey", "name_cn": ""}"#.utf8)),
            try! JSONDecoder().decode(BangumiEpisode.self, from: Data(#"{"id": 2, "ep": 0, "sort": 0}"#.utf8))
        ]
        XCTAssertEqual(LibraryAutoMatcher.titles(from: episodes), [2: "Journey"])
    }
}
