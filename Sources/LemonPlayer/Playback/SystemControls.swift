import UIKit
import MediaPlayer
import SwiftUI

/// 强制屏幕方向（iOS 16+）。用于全屏播放。
@MainActor
enum OrientationManager {
    /// 播放页之外的方向：iPhone 竖屏，iPad 四个方向都可以（大屏上把整个 App 锁在竖屏没有道理）。
    static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    }

    /// 当前生效的方向；nil 表示回到 `defaultMask`。
    private static var overriddenMask: UIInterfaceOrientationMask?

    /// AppDelegate 通过它回答 `supportedInterfaceOrientationsFor`：
    /// 播放页锁 landscape 时，即使系统开了「竖屏锁定」也会以横屏呈现。
    static var currentMask: UIInterfaceOrientationMask {
        overriddenMask ?? defaultMask
    }

    /// - Parameter mask: 传 nil 恢复默认方向。
    static func lock(to mask: UIInterfaceOrientationMask?) {
        overriddenMask = mask
        let target = currentMask
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }

        scene.requestGeometryUpdate(.iOS(interfaceOrientations: target))
        // 让 root VC 重新询问 supportedInterfaceOrientations
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
}

/// 系统音量控制（iOS 没有公开的 setVolume，安全做法是操作 MPVolumeView 内部的 UISlider）。
@MainActor
final class VolumeController {
    static let shared = VolumeController()
    private weak var volumeView: MPVolumeView?

    func register(_ view: MPVolumeView) {
        volumeView = view
    }

    var slider: UISlider? {
        volumeView?.subviews.compactMap { $0 as? UISlider }.first
    }

    /// 系统音量；滑杆尚未创建时为 nil（调用方不要把它当成 0，否则第一次滑动会从静音开始）。
    var value: Float? {
        slider?.value
    }

    func set(_ value: Float) {
        slider?.value = min(max(value, 0), 1)
    }
}

/// 隐藏的 MPVolumeView，用来拿系统音量滑杆。
/// 尺寸不能是 0：否则内部的滑杆不会被创建，音量手势就没有起点。
struct VolumeControlView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        view.alpha = 0.01
        VolumeController.shared.register(view)
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// 屏幕亮度（UIScreen.brightness 是公开 API，但只影响本 App 显示）。
@MainActor
enum BrightnessController {
    /// iOS 26 起 `UIScreen.main` 已弃用：从当前的窗口场景取屏幕。
    private static var screen: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.screen
    }

    static var value: Double {
        Double(screen?.brightness ?? 0.5)
    }

    static func set(_ value: Double) {
        screen?.brightness = CGFloat(min(max(value, 0), 1))
    }
}
