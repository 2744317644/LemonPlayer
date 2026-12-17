import SwiftUI
import LemonMedia

/// 海报图片：内存 → 磁盘缓存 → 网络；下载后写入磁盘，离线或清除网络缓存后仍可显示。
struct PosterImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fit
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: UIImage?
    @State private var loadedURL: URL?

    var body: some View {
        Group {
            if let image {
                if contentMode == .fill {
                    // 铺满父视图给定的尺寸并裁掉溢出部分：海报长宽比各不相同时，卡片大小仍然一致
                    Color.clear
                        .overlay(Image(uiImage: image).resizable().scaledToFill())
                        .transition(.opacity)
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            } else {
                placeholder()
            }
        }
        .animation(.easeOut(duration: 0.2), value: image == nil)
        .task(id: url) {
            guard let url else {
                image = nil
                loadedURL = nil
                return
            }
            if loadedURL != url {
                // 内存缓存命中时同步赋值，避免每次出现都先闪一下占位图
                image = PosterImageLoader.shared.cachedImage(for: url)
                loadedURL = url
            }
            if image == nil {
                let loaded = await PosterImageLoader.shared.image(for: url)
                if loadedURL == url {
                    image = loaded
                }
            }
        }
    }
}

/// 海报加载器：内存（NSCache）→ 磁盘（PosterCache）→ 网络。
@MainActor
final class PosterImageLoader {
    static let shared = PosterImageLoader()

    private let disk = PosterCache()
    private let memory = NSCache<NSString, UIImage>()
    /// 同一 URL 的并发加载合并为一个任务
    private var inFlight: [URL: Task<ImageBox, Never>] = [:]

    private init() {
        memory.totalCostLimit = 64 * 1024 * 1024
    }

    func cachedImage(for url: URL) -> UIImage? {
        memory.object(forKey: url.absoluteString as NSString)
    }

    func image(for url: URL) async -> UIImage? {
        if let cached = cachedImage(for: url) {
            return cached
        }
        if let running = inFlight[url] {
            return await running.value.image
        }

        // 用分离的 Task 在后台线程读取、下载并解码：解码放在主线程会让海报墙滚动掉帧。
        // 视图消失只会取消等待，加载本身继续并写入缓存，列表来回滚动时不会反复重新下载。
        let task = Task.detached(priority: .userInitiated) { [disk] () -> ImageBox in
            var data = await disk.data(for: url)
            if data == nil, let downloaded = await Self.download(url) {
                // 确认能解码后才写入磁盘，避免把错误页缓存成海报
                if Self.decode(downloaded) != nil {
                    await disk.store(downloaded, for: url)
                    data = downloaded
                }
            }
            guard let data else { return ImageBox(nil) }
            return ImageBox(Self.decode(data))
        }
        inFlight[url] = task

        let box = await task.value
        if inFlight[url] == task {
            inFlight[url] = nil
        }
        let loaded = box.image
        if let loaded {
            memory.setObject(loaded, forKey: url.absoluteString as NSString, cost: Self.cost(of: loaded))
        }
        return loaded
    }

    /// 把后台线程解码好的图片带回主线程（UIImage 不是 Sendable，但这里只做一次交接，没有并发访问）。
    private final class ImageBox: @unchecked Sendable {
        let image: UIImage?

        init(_ image: UIImage?) {
            self.image = image
        }
    }

    nonisolated private static func decode(_ data: Data) -> UIImage? {
        // preparingForDisplay 强制立即解码，避免图片第一次上屏时在渲染线程里解码
        guard let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }

    func cacheBytes() async -> Int64 {
        await disk.totalBytes()
    }

    func clearCache() async {
        memory.removeAllObjects()
        await disk.removeAll()
    }

    nonisolated private static func download(_ url: URL) async -> Data? {
        (try? await URLSession.shared.data(from: url))?.0
    }

    private static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }
}
