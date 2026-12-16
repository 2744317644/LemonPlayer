import XCTest
@testable import LemonMedia

final class SeriesFolderResolverTests: XCTestCase {
    private func folder(_ id: String, _ parent: String, _ name: String) -> LibraryFolderNode {
        LibraryFolderNode(id: id, parentID: parent, name: name)
    }

    private func makeFolders(_ nodes: [LibraryFolderNode]) -> [String: LibraryFolderNode] {
        Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
    }

    /// 结构：番剧A / Fonts（字体目录） + 番剧A / 01.mkv
    func testFontsFolderGoesUpToSeriesFolder() {
        let folders = makeFolders([
            folder("root", "", ""),
            folder("series", "root", "葬送的芙莉莲"),
            folder("fonts", "series", "Fonts")
        ])

        let resolved = SeriesFolderResolver.resolveSeriesFolder(forFileParent: "fonts", folders: folders)
        XCTAssertEqual(resolved?.id, "series")
        XCTAssertEqual(resolved?.name, "葬送的芙莉莲")
    }

    func testSeasonFolderGoesUpToSeriesFolder() {
        let folders = makeFolders([
            folder("series", "", "Sousou no Frieren"),
            folder("s1", "series", "Season 1")
        ])
        XCTAssertEqual(SeriesFolderResolver.resolveSeriesFolder(forFileParent: "s1", folders: folders)?.id, "series")
    }

    func testQualityFolderGoesUp() {
        let folders = makeFolders([
            folder("series", "", "BanG Dream! It's MyGO!!!!!"),
            folder("q", "series", "1080p HEVC 简繁")
        ])
        XCTAssertEqual(SeriesFolderResolver.resolveSeriesFolder(forFileParent: "q", folders: folders)?.id, "series")
    }

    func testNormalFolderIsSeriesFolder() {
        let folders = makeFolders([
            folder("series", "", "[Nekomoe] 孤独摇滚!")
        ])
        XCTAssertEqual(SeriesFolderResolver.resolveSeriesFolder(forFileParent: "series", folders: folders)?.name, "[Nekomoe] 孤独摇滚!")
    }

    func testNoiseWords() {
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("Fonts"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("OP"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("OP&ED"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("Scans"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("字幕"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("特典"))
        XCTAssertFalse(SeriesFolderResolver.isNoiseFolder("孤独摇滚!"))
        XCTAssertFalse(SeriesFolderResolver.isNoiseFolder("BanG Dream! It's MyGO!!!!!"))
        XCTAssertFalse(SeriesFolderResolver.isNoiseFolder("Opera"))
    }

    /// 中文关键词是子串匹配，不能误伤含"映像"等字样的番剧名。
    func testChineseNoiseKeywordRequiresWholeName() {
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("字幕文件夹"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("特典映像"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("OP 映像"))
        // "映像"不能单独作为排除依据：剧场版常用它命名
        XCTAssertFalse(SeriesFolderResolver.isNoiseFolder("剧场版 莉可丽丝 映像"))
        XCTAssertFalse(SeriesFolderResolver.isNoiseFolder("映像研には手を出すな！"))
        XCTAssertFalse(SeriesFolderResolver.isNoiseFolder("别对映像研出手！"))
    }

    /// 「01-12TV全集+OAD+特典映像」这类发行信息不是标题，应选真正的番剧名。
    func testCleanTitleSkipsReleaseDescription() {
        XCTAssertEqual(
            SeriesFolderResolver.cleanTitle("[DBD-Raws][五等分的新娘＊][01-02全集+SP+特典映像][1080P][BDRip][HEVC-10bit][FLAC][简繁外挂][MKV]"),
            "五等分的新娘＊"
        )
        XCTAssertEqual(
            SeriesFolderResolver.cleanTitle("[DBD-Raws][约会大作战 第二季][01-10TV全集+OAD+特典映像][1080P][BDRip][HEVC-10bit][简繁外挂][FLAC][MKV]"),
            "约会大作战 第二季"
        )
        XCTAssertEqual(SeriesFolderResolver.cleanTitle("[DBD-Raws][剧场版 BanG Dream! It's MyGO!!!!!][前篇+后篇][1080P][BDRip][FLAC][MKV]"), "剧场版 BanG Dream! It's MyGO!!!!!")
    }

    /// 上级目录已有视频时，只有发布目录/季目录才作为独立内容扫描。
    func testSeparateReleaseDetection() {
        XCTAssertTrue(SeriesFolderResolver.isSeparateRelease("[XKsub&VCB-Studio] 五等分の花嫁∬ [Ma10p_1080p]"))
        XCTAssertTrue(SeriesFolderResolver.isSeparateRelease("Season 2"))
        XCTAssertTrue(SeriesFolderResolver.isSeparateRelease("第二季"))
        XCTAssertFalse(SeriesFolderResolver.isSeparateRelease("吉他英雄之路"))
        XCTAssertFalse(SeriesFolderResolver.isSeparateRelease("谈话"))
        XCTAssertFalse(SeriesFolderResolver.isSeparateRelease("特典映像"))
        XCTAssertFalse(SeriesFolderResolver.isSeparateRelease("menu"))
    }

    /// [NC-Raws] 是常见字幕组，"nc" 不能整词命中。
    func testNCRawsIsNotNoiseFile() {
        XCTAssertFalse(SeriesFolderResolver.isNoiseFile("[NC-Raws] Bocchi the Rock - 01 [1080p].mkv"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFile("[NC-Raws][Show][NC01][1080p].mkv"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFile("Show NCOP01.mkv"))
    }

    /// 文件名带 SP 的（特别篇）算正片；只有目录名带 SP 才排除。
    func testSPIsOnlyExcludedByFolderName() {
        XCTAssertFalse(SeriesFolderResolver.isNoiseFile("[XKsub&VCB-Studio] Go-Toubun no Hanayome SP1 [01][Ma10p_1080p][x265_flac].mkv"))
        XCTAssertFalse(SeriesFolderResolver.isNoiseFile("[DBD-Raws][Go-Toubun no Hanayome＊][SP][1080P].mkv"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("SPs"))
        XCTAssertTrue(SeriesFolderResolver.isNoiseFolder("SP"))
    }

    func testCleanTitle() {
        XCTAssertEqual(
            SeriesFolderResolver.cleanTitle("[Nekomoe kissaten&VCB-Studio] BanG Dream! It’s MyGO!!!!! [Ma10p_1080p]"),
            "BanG Dream! It’s MyGO!!!!!"
        )
        XCTAssertEqual(
            SeriesFolderResolver.cleanTitle("[DBD-Raws][葬送的芙莉莲][01-28][1080P][BDRip]"),
            "葬送的芙莉莲"
        )
        XCTAssertEqual(SeriesFolderResolver.cleanTitle("Sousou no Frieren S01"), "Sousou no Frieren S01")
    }
}
