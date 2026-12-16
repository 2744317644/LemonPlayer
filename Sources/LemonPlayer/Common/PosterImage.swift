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
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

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
            return await running.value
        }

        // 用非结构化 Task 执行加载：视图消失只会取消等待，下载本身继续并写入缓存，
        // 列表来回滚动时不会反复重新下载
        let task = Task { () -> UIImage? in
            var data = await disk.data(for: url)
            if data == nil {
                data = await download(url)
            }
            guard let data else { return nil }
            return UIImage(data: data)
        }
        inFlight[url] = task

        let loaded = await task.value
        if inFlight[url] == task {
            inFlight[url] = nil
        }
        if let loaded {
            memory.setObject(loaded, forKey: url.absoluteString as NSString, cost: Self.cost(of: loaded))
        }
        return loaded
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
