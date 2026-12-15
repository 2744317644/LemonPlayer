import SwiftUI
import LemonMedia

/// 海报图片：内存 → 磁盘缓存 → 网络；下载后写入磁盘，离线或清除网络缓存后仍可显示。
struct PosterImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fit
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                placeholder()
            }
        }
        .animation(.easeOut(duration: 0.2), value: image == nil)
        .task(id: url) {
            image = nil
            guard let url else { return }
            image = await PosterImageLoader.shared.image(for: url)
        }
    }
}

/// 海报加载器：内存（NSCache）→ 磁盘（PosterCache）→ 网络。
@MainActor
final class PosterImageLoader {
    static let shared = PosterImageLoader()

    private let disk = PosterCache()
    private let memory = NSCache<NSString, UIImage>()

    private init() {
        memory.totalCostLimit = 64 * 1024 * 1024
    }

    func image(for url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let cached = memory.object(forKey: key) {
            return cached
        }

        var data = await disk.data(for: url)
        if data == nil {
            data = await download(url)
        }
        guard let data, let decoded = UIImage(data: data) else { return nil }
        memory.setObject(decoded, forKey: key, cost: Self.cost(of: decoded))
        return decoded
    }

    func cacheBytes() async -> Int64 {
        await disk.totalBytes()
    }

    func clearCache() async {
        memory.removeAllObjects()
        await disk.removeAll()
    }

    /// 下载并确认可解码后才写入磁盘，避免把错误页缓存成海报。
    private func download(_ url: URL) async -> Data? {
        guard let data = (try? await URLSession.shared.data(from: url))?.0,
              UIImage(data: data) != nil else {
            return nil
        }
        await disk.store(data, for: url)
        return data
    }

    private static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }
}
