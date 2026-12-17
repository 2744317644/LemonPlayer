import XCTest
@testable import LemonMedia

final class MediaNameParserTests: XCTestCase {
    func testAnimeWithGroupAndResolution() {
        let parsed = MediaNameParser.parse("[Nekomoe kissaten] Sousou no Frieren - 01 [1080p][CHS].mkv")
        XCTAssertEqual(parsed.episode, 1)
        XCTAssertEqual(parsed.resolution, "1080p")
        XCTAssertTrue(parsed.title.localizedCaseInsensitiveContains("frieren"))
    }

    func testSeasonEpisodeNaming() {
        let parsed = MediaNameParser.parse("Shingeki.no.Kyojin.S02E05.1080p.WEB-DL.mkv")
        XCTAssertEqual(parsed.season, 2)
        XCTAssertEqual(parsed.episode, 5)
        XCTAssertEqual(parsed.resolution, "1080p")
    }

    /// 文件名开头的 "EP.01" 和小数集号 "[11.5]" 也要能识别。
    func testEpisodeAtStartAndDecimal() {
        XCTAssertEqual(MediaNameParser.parse("EP.01 橡皮／值日／鬼脸／百元.mkv").episode, 1)
        XCTAssertEqual(MediaNameParser.parse("[DBD-Raws][孤独摇滚！][11.5][1080P].mkv").episode, 11)
        XCTAssertEqual(MediaNameParser.parse("[DBD-Raws][孤独摇滚！][11][1080P].mkv").episode, 11)
    }

    /// 方括号里的四位数年份不是集数。
    func testYearInBracketsIsNotEpisode() {
        XCTAssertNil(MediaNameParser.parse("[Group][Movie][2019][1080p].mkv").episode)
        XCTAssertEqual(MediaNameParser.parse("[Group][Title][2019][03][1080p].mkv").episode, 3)
    }

    func testChineseSeasonAndEpisode() {
        let parsed = MediaNameParser.parse("进击的巨人 第二季 第05话 [1080p].mkv")
        XCTAssertEqual(parsed.season, 2)
        XCTAssertEqual(parsed.episode, 5)
        XCTAssertTrue(parsed.title.contains("进击的巨人"))
    }

    func testMovieWithYear() {
        let parsed = MediaNameParser.parse("你的名字 (2016) [1080p].mkv")
        XCTAssertEqual(parsed.year, 2016)
        XCTAssertNil(parsed.episode)
        XCTAssertTrue(parsed.title.contains("你的名字"))
    }

    func testEpisodeOnlyDash() {
        let parsed = MediaNameParser.parse("Mushoku Tensei - 12 [BDRip].mkv")
        XCTAssertEqual(parsed.episode, 12)
        XCTAssertNil(parsed.season)
    }

    /// 分辨率里的 1920/1080 不是年份。
    func testResolutionIsNotYear() {
        XCTAssertNil(MediaNameParser.detectYear(in: "Movie 1920x1080.mkv"))
        XCTAssertNil(MediaNameParser.detectYear(in: "Movie.1080p.x264.mkv"))
        XCTAssertEqual(MediaNameParser.detectYear(in: "Movie.2019.1080p.mkv"), 2019)
        XCTAssertEqual(MediaNameParser.detectYear(in: "你的名字 (2016)"), 2016)
    }

    func testPlainNumberFileNameIsEpisode() {
        XCTAssertEqual(MediaNameParser.parse("01.mkv").episode, 1)
        XCTAssertEqual(MediaNameParser.parse("02v2.mkv").episode, 2)
        XCTAssertNil(MediaNameParser.parse("Movie 2019.mkv").episode)
    }

    /// 播放/连播顺序按集号，而不是列表的「最新优先」。
    func testPlaybackOrderByEpisode() {
        let files = ["Show - 12.mkv", "Show - 02.mkv", "Show - 01.mkv", "Show - 11.mkv"]
        let sorted = MediaNameParser.sortedForPlayback(files) { $0 }
        XCTAssertEqual(sorted, ["Show - 01.mkv", "Show - 02.mkv", "Show - 11.mkv", "Show - 12.mkv"])
        // 没有集号的排在最后，其余保持原顺序
        let mixed = ["Extra.mkv", "[Group] Show [02].mkv", "[Group] Show [01].mkv", "Special.mkv"]
        XCTAssertEqual(MediaNameParser.sortedForPlayback(mixed) { $0 }, ["[Group] Show [01].mkv", "[Group] Show [02].mkv", "Extra.mkv", "Special.mkv"])
        XCTAssertTrue(MediaNameParser.isInPlaybackOrder("Show - 02.mkv", "Show - 10.mkv"))
        XCTAssertFalse(MediaNameParser.isInPlaybackOrder("Show - 10.mkv", "Show - 02.mkv"))
    }
}
