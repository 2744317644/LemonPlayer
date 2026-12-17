#if canImport(MobileVLCKit)
import SwiftUI
import UIKit
import LemonPlayback

/// 把 VLCKit 的 drawable UIView 桥接进 SwiftUI。
/// 用黑色背景，避免首帧前露白。
struct VLCVideoSurface: UIViewRepresentable {
    let engine: VLCKitEngine

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        engine.attachRenderSurface(view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // 视图身份没变但换了引擎时（切集后未重建视图），把新播放器的画面接到现有视图上
        if engine.boundRenderView !== uiView {
            engine.attachRenderSurface(uiView)
        }
    }
}
#endif
