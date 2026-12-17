import XCTest
@testable import LemonMedia

final class LibraryScraperTests: XCTestCase {
    private func file(_ id: String, _ name: String, parent: String = "dir") -> VideoFile {
        VideoFile(id: id, name: name, parentID: parent)
    }

    func testGroupingByTitleAndSeason() {
        let files = [
            file("1", "[Group] Frieren - 01 [1080p].mkv"),
            file("2", "[Group] Frieren - 02 [1080p].mkv"),
            file("3", "[Group] Frieren S02E01 [1080p].mkv"),
            file("4", "[Group] Other Show - 01.mkv")
        ]
        let groups = LibraryScraper.group(files)
        XCTAssertEqual(groups.count, 3)
        let frieren = groups.first { $0.title.contains("Frieren") && $0.season == nil }
        XCTAssertEqual(frieren?.files.count, 2)
    }

    func testBuildSortsEpisodesAndUsesMatch() async {
        let files = [
            file("3", "Show - 03.mkv"),
            file("1", "Show - 01.mkv"),
            file("2", "Show - 02.mkv")
        ]
        let series = await LibraryScraper.build(files: files) { title in
            LibraryMatch(bangumiID: 42, title: "匹配标题", coverURL: "https://img", year: 2024, score: 8.1)
        }

        XCTAssertEqual(series.count, 1)
        XCTAssertEqual(series[0].bangumiID, 42)
        XCTAssertEqual(series[0].title, "匹配标题")
        // id 固定为分组 key（两个分组匹配到同一 Bangumi 条目时也不会撞 id）
        XCTAssertEqual(series[0].id, "show#1")
        XCTAssertEqual(series[0].episodes.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(series[0].episodes.map(\.episode), [1, 2, 3])
    }

    func testBuildFallsBackWhenNoMatch() async {
        let files = [file("1", "Mushoku Tensei - 01.mkv")]
        let series = await LibraryScraper.build(files: files) { _ in nil }
        XCTAssertEqual(series.count, 1)
        XCTAssertNil(series[0].bangumiID)
        XCTAssertEqual(series[0].episodes.count, 1)
    }

    /// 识别到 Bangumi 后，剧集显示名用中文分集标题。
    func testBuildUsesBangumiEpisodeTitles() async {
        let files = [
            file("1", "Show - 01.mkv"),
            file("2", "Show - 02.mkv"),
            file("3", "Show - 03.mkv")
        ]
        let series = await LibraryScraper.build(files: files) { _ in
            LibraryMatch(
                bangumiID: 42,
                title: "番剧",
                coverURL: nil,
                year: 2024,
                score: 8.1,
                episodeTitles: [1: "第一次见面", 2: "第二集标题"]
            )
        }
        // 带集号的分集标题，方便按集数查找
        XCTAssertEqual(series[0].episodes[0].displayName, "第1话 第一次见面")
        XCTAssertEqual(series[0].episodes[1].displayName, "第2话 第二集标题")
        XCTAssertEqual(series[0].episodes[2].displayName, "第3话")
        XCTAssertEqual(series[0].episodes[0].shortDisplayName, "第一次见面")
    }

    /// NCOP/NCED/OP/ED/SP 这类文件不应该算正片。
    func testNoiseVideoFiles() {
        XCTAssertTrue(SeriesFolderResolver.isNoiseFile("[NCOP] MyGO!!!!!.mkv"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFile("[NCED] 孤独摇滚!.mkv"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFile("OP01.mkv"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFile("ED02.mkv"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFile("SP01 - Menu.mkv")) // 因 Menu 命中，而不是 SP
        XCTAssertFalse(SeriesFolderResolver.isNoiseFile("[DBD-Raws][孤独摇滚!][01][1080P].mkv"))
        XCTAssertFalse(SeriesFolderResolver.isNoiseFile("Sousou no Frieren - 03.mkv"))
    }

    func testEmptyInput() async {
        let series = await LibraryScraper.build(files: []) { _ in nil }
        XCTAssertTrue(series.isEmpty)
    }

    /// sourceTitle 必须等于匹配时使用的分组标题（手动纠正以此作为缓存 key）。
    func testBuildRecordsSourceTitle() async {
        let files = [
            file("1", "Show - 01.mkv"),
            VideoFile(id: "2", name: "02.mkv", parentID: "dir", seriesFolderID: "dir", seriesFolderName: "孤独摇滚！")
        ]
        let groups = LibraryScraper.group(files)
        let series = await LibraryScraper.build(files: files) { _ in
            LibraryMatch(bangumiID: 42, title: "匹配标题", coverURL: nil, year: nil, score: nil)
        }
        XCTAssertEqual(series.count, groups.count)
        XCTAssertEqual(Set(series.compactMap(\.sourceTitle)), Set(groups.map(\.title)))
        // 记录番剧目录，供「在网盘中查看」跳转；没有目录的回退到文件所在目录
        let byFolder = Dictionary(uniqueKeysWithValues: series.map { ($0.sourceTitle!, $0) })
        XCTAssertEqual(byFolder["孤独摇滚！"]?.seriesFolderID, "dir")
        XCTAssertNil(byFolder["Show"]?.seriesFolderID)
        XCTAssertEqual(byFolder["Show"]?.folderID, "dir")
    }

    func testApplyingMatchReplacesMetadataAndKeepsEpisodes() {
        let original = LibrarySeries(
            id: "42",
            title: "错误标题",
            bangumiID: 42,
            coverURL: "https://old",
            year: 2000,
            score: 1.0,
            episodes: [
                SeriesEpisode(id: "1", episode: 1, fileName: "Show - 01.mkv", parentID: "dir"),
                SeriesEpisode(id: "2", episode: 2, fileName: "Show - 02.mkv", parentID: "dir", title: "旧标题")
            ],
            sourceTitle: "Show"
        )
        let match = LibraryMatch(
            bangumiID: 99,
            title: "正确标题",
            coverURL: "https://new",
            year: 2024,
            score: 9.0,
            episodeTitles: [2: "第二集"]
        )

        let corrected = LibraryScraper.applying(match, to: original)

        XCTAssertEqual(corrected.id, "42")
        XCTAssertEqual(corrected.bangumiID, 99)
        XCTAssertEqual(corrected.title, "正确标题")
        XCTAssertEqual(corrected.coverURL, "https://new")
        XCTAssertEqual(corrected.year, 2024)
        XCTAssertEqual(corrected.score, 9.0)
        XCTAssertEqual(corrected.episodes.map(\.id), ["1", "2"])
        XCTAssertNil(corrected.episodes[0].title)
        XCTAssertEqual(corrected.episodes[1].title, "第二集")
        XCTAssertEqual(corrected.sourceTitle, "Show")
    }

    func testApplyingNilFallsBackToSourceTitle() {
        let original = LibrarySeries(id: "42", title: "匹配标题", bangumiID: 42, episodes: [], sourceTitle: "Show")
        let cleared = LibraryScraper.applying(nil, to: original)
        XCTAssertNil(cleared.bangumiID)
        XCTAssertEqual(cleared.title, "Show")
    }

    func testMatchInitFromSubject() throws {
        let json = #"{"id": 265, "name": "新世紀エヴァンゲリオン", "name_cn": "新世纪福音战士", "date": "1995-10-04", "rating": {"score": 8.7}}"#
        let subject = try JSONDecoder().decode(BangumiSubject.self, from: Data(json.utf8))

        let match = LibraryMatch(subject: subject, episodeTitles: [1: "使徒袭来"])

        XCTAssertEqual(match.bangumiID, 265)
        XCTAssertEqual(match.title, "新世纪福音战士")
        XCTAssertNil(match.coverURL)
        XCTAssertEqual(match.year, 1995)
        XCTAssertEqual(match.score, 8.7)
        XCTAssertEqual(match.titles[1], "使徒袭来")
    }

    /// 同一个扁平目录里直接放了多部番剧：不能因为同目录就合并成一部。
    func testFlatFolderSplitsByFileTitle() {
        let files = [
            VideoFile(id: "1", name: "Show A - 01.mkv", parentID: "flat", seriesFolderID: "flat", seriesFolderName: "番剧"),
            VideoFile(id: "2", name: "Show A - 02.mkv", parentID: "flat", seriesFolderID: "flat", seriesFolderName: "番剧"),
            VideoFile(id: "3", name: "[Group][Show B][01][1080p].mkv", parentID: "flat", seriesFolderID: "flat", seriesFolderName: "番剧"),
            VideoFile(id: "4", name: "[Group][Show B][02][1080p].mkv", parentID: "flat", seriesFolderID: "flat", seriesFolderName: "番剧")
        ]
        let groups = LibraryScraper.group(files)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.map(\.title).sorted(), ["Show A", "Show B"])
        XCTAssertTrue(groups.allSatisfy { $0.files.count == 2 })
        // id 互不相同且稳定
        XCTAssertEqual(Set(groups.map(\.key)).count, 2)
    }

    /// 命名不太一致的一季（某个文件只有 1 个）不能被拆散。
    func testFlatFolderKeepsInconsistentSingleShow() {
        let files = [
            VideoFile(id: "1", name: "Show - 01.mkv", parentID: "flat", seriesFolderID: "flat", seriesFolderName: "Show"),
            VideoFile(id: "2", name: "Show - 02.mkv", parentID: "flat", seriesFolderID: "flat", seriesFolderName: "Show"),
            VideoFile(id: "3", name: "[Other] Show - 03.mkv", parentID: "flat", seriesFolderID: "flat", seriesFolderName: "Show")
        ]
        let groups = LibraryScraper.group(files)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].title, "Show")
    }

    /// 扁平目录里全是电影：标题不同就是不同作品。
    func testFlatFolderOfMoviesSplits() {
        let files = [
            VideoFile(id: "1", name: "你的名字 (2016).mkv", parentID: "movies", seriesFolderID: "movies", seriesFolderName: "剧场版"),
            VideoFile(id: "2", name: "天气之子 (2019).mkv", parentID: "movies", seriesFolderID: "movies", seriesFolderName: "剧场版")
        ]
        let groups = LibraryScraper.group(files)
        XCTAssertEqual(groups.map(\.title).sorted(), ["你的名字", "天气之子"])
    }

    func testFileTitleStripsReleaseNoise() {
        XCTAssertEqual(LibraryScraper.titleKey("[DBD-Raws][孤独摇滚！][01][1080P].mkv"), "孤独摇滚")
        XCTAssertEqual(LibraryScraper.titleKey("[Nekomoe kissaten] Sousou no Frieren - 02 [1080p][CHS].mkv"), "sousounofrieren")
    }

    /// 详情页显示简介：Bangumi 条目的简介要一路带到媒体库条目里；旧缓存没有该字段也能解码。
    func testSummaryIsCarriedIntoSeries() async throws {
        let subject = try JSONDecoder().decode(
            BangumiSubject.self,
            from: Data(#"{"id": 7, "name": "S", "name_cn": "番", "summary": "这是简介"}"#.utf8)
        )
        let match = LibraryMatch(subject: subject, episodeTitles: [:])
        XCTAssertEqual(match.summary, "这是简介")

        let series = await LibraryScraper.build(files: [file("1", "S - 01.mkv")]) { _ in match }
        XCTAssertEqual(series[0].summary, "这是简介")

        let legacy = try JSONDecoder().decode(
            LibrarySeries.self,
            from: Data(#"{"id":"x","title":"t","episodes":[]}"#.utf8)
        )
        XCTAssertNil(legacy.summary)
    }
}

