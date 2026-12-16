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
        XCTAssertEqual(series[0].episodes[0].displayName, "第一次见面")
        XCTAssertEqual(series[0].episodes[1].displayName, "第二集标题")
        XCTAssertEqual(series[0].episodes[2].displayName, "第3话")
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
}
