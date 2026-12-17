import Foundation
import LemonCore
import LemonMedia

/// 媒体库本地缓存（JSON 文件，Application Support，按账号隔离）。
actor LibraryStore {
    private let fileURL: URL

    init(account: String = AccountScope.currentSubject()) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = base.appendingPathComponent("LemonPlayer", isDirectory: true)
        let directory = AccountScope.directory(under: root, subject: account)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // 旧版本的缓存放在未隔离的位置：按账号访问时沿用一份
        AccountScope.adoptLegacyFile("library.json", from: root, to: directory)
        fileURL = directory.appendingPathComponent("library.json")
    }

    func load() -> [LibrarySeries] {
        guard let data = try? Data(contentsOf: fileURL),
              let series = try? JSONDecoder().decode([LibrarySeries].self, from: data) else {
            return []
        }
        return series
    }

    func save(_ series: [LibrarySeries]) {
        guard let data = try? JSONEncoder().encode(series) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
