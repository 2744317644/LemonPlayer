import Foundation

/// 「文件 → 番剧海报」的对应关系：网盘页和下载页据此给能匹配到媒体库的视频显示海报缩略图。
enum LibraryThumbnails {
    static func load() async -> [String: URL] {
        var result: [String: URL] = [:]
        for series in await LibraryStore().load() {
            guard let raw = series.coverURL, let url = URL(string: raw) else { continue }
            for episode in series.episodes {
                result[episode.id] = url
            }
        }
        return result
    }
}
