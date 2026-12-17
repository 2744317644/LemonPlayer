import SwiftUI
import LemonGuangya

/// 进入播放器时携带的队列（同目录视频或同一部番的剧集，供选集与自动连播使用）。
struct PlaybackQueue: Identifiable, Hashable {
    let files: [GuangyaFile]
    let startIndex: Int

    init(files: [GuangyaFile], startIndex: Int) {
        self.files = files
        self.startIndex = max(0, min(startIndex, max(0, files.count - 1)))
        self.id = "\(files.first?.id ?? "empty")#\(self.startIndex)#\(files.count)"
    }

    let id: String

    /// 单文件播放。
    init(file: GuangyaFile) {
        self.init(files: [file], startIndex: 0)
    }
}

extension View {
    /// 按设备宽度呈现播放器：
    /// - iPhone（compact）：推入导航栈；
    /// - iPad（regular）：全屏覆盖。放进 `NavigationSplitView` 的详情列时宽度只有屏幕的一部分，
    ///   而且作为 `NavigationStack` 的根视图无法返回。
    @ViewBuilder
    func playerPresentation(queue: Binding<PlaybackQueue?>) -> some View {
        modifier(PlayerPresentationModifier(queue: queue))
    }
}

private struct PlayerPresentationModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding var queue: PlaybackQueue?

    func body(content: Content) -> some View {
        if horizontalSizeClass == .regular {
            content.fullScreenCover(item: $queue) { item in
                PlayerView(files: item.files, startIndex: item.startIndex)
            }
        } else {
            content.navigationDestination(item: $queue) { item in
                PlayerView(files: item.files, startIndex: item.startIndex)
            }
        }
    }
}
