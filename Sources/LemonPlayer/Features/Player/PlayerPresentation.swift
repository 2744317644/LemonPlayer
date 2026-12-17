import SwiftUI
import UIKit
import LemonGuangya

/// 设备类型。是否全屏呈现播放器、是否锁定横屏都按它判断，而不是按水平 size class：
/// Plus / Max 机型竖屏时是 compact、横屏时是 regular，按 size class 判断会让播放器的
/// 呈现方式在旋转后改变（推入的页面被换成模态、退出后也不恢复竖屏）。
@MainActor
enum DeviceClass {
    static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }
}

/// 进入播放器时携带的队列（同目录视频或同一部番的剧集，供选集与自动连播使用）。
struct PlaybackQueue: Identifiable, Hashable {
    let files: [GuangyaFile]
    let startIndex: Int
    /// 番剧名（从媒体库进入时有）：播放页标题显示为「番剧名 · 第 N 集」
    var seriesTitle: String?

    init(files: [GuangyaFile], startIndex: Int, seriesTitle: String? = nil) {
        self.files = files
        self.startIndex = max(0, min(startIndex, max(0, files.count - 1)))
        self.seriesTitle = seriesTitle
        self.id = "\(files.first?.id ?? "empty")#\(self.startIndex)#\(files.count)"
    }

    let id: String

    /// 单文件播放。
    init(file: GuangyaFile) {
        self.init(files: [file], startIndex: 0)
    }
}

extension View {
    /// 按设备类型呈现播放器：
    /// - iPhone：推入导航栈；
    /// - iPad：全屏覆盖。放进 `NavigationSplitView` 的详情列时宽度只有屏幕的一部分，
    ///   而且作为 `NavigationStack` 的根视图无法返回。
    @ViewBuilder
    func playerPresentation(queue: Binding<PlaybackQueue?>) -> some View {
        modifier(PlayerPresentationModifier(queue: queue))
    }
}

private struct PlayerPresentationModifier: ViewModifier {
    @Binding var queue: PlaybackQueue?

    func body(content: Content) -> some View {
        if DeviceClass.isPad {
            content.fullScreenCover(item: $queue) { item in
                PlayerView(files: item.files, startIndex: item.startIndex, seriesTitle: item.seriesTitle)
            }
        } else {
            content.navigationDestination(item: $queue) { item in
                PlayerView(files: item.files, startIndex: item.startIndex, seriesTitle: item.seriesTitle)
            }
        }
    }
}
