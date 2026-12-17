import AVFoundation
import AVKit
import SwiftUI
import UIKit
import LemonPlayback

/// AVPlayer 内核：用于 MP4/MOV/M4V/HLS，换取原生画中画（PiP）与 AirPlay。
/// MKV/HEVC 等仍走 VLCKit（`PlaybackEngineFactory` 按扩展名分流）。
@MainActor
final class AVPlayerEngine: NSObject, PlaybackEngine {
    let player = AVPlayer()

    private(set) var state: PlaybackState = .idle
    // Swift 6 的 deinit 是 nonisolated，访问非 Sendable 的观察者 token 需要显式标注
    nonisolated(unsafe) private var timeObserver: Any?
    nonisolated(unsafe) private var endObserver: NSObjectProtocol?
    nonisolated(unsafe) private var statusObservation: NSKeyValueObservation?
    private var playerLayer: AVPlayerLayer?
    private var pipController: AVPictureInPictureController?
    private var audioTracksValue: [PlaybackTrack] = []
    private var subtitleTracksValue: [PlaybackTrack] = []
    private var tracksLoaded = false
    private var isLoadingTracks = false
    private var wantsFill = false
    /// 播到结尾后条目状态会变成「暂停」，用这个标记保住 `.ended`
    private var didPlayToEnd = false

    override init() {
        super.init()
        startTicking()
        player.automaticallyWaitsToMinimizeStalling = true
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }

    // MARK: - PlaybackEngine

    var supportsNativeASS: Bool { false }

    var currentTime: TimeInterval {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : 0
    }

    var duration: TimeInterval {
        guard let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite else {
            return 0
        }
        return itemDuration
    }

    var rate: Float {
        get { player.rate }
        set { player.rate = newValue }
    }

    /// 内嵌音轨（多语轨 MP4 / HLS 可切换）。
    var audioTracks: [PlaybackTrack] { audioTracksValue }

    /// 内嵌字幕轨（MP4 的 tx3g/WebVTT 字幕、HLS 字幕）。
    var subtitleTracks: [PlaybackTrack] { subtitleTracksValue }

    func load(_ source: PlaybackSource) async throws {
        state = .preparing
        didPlayToEnd = false
        tracksLoaded = false
        audioTracksValue = []
        subtitleTracksValue = []

        let options: [String: Any] = source.headers.isEmpty ? [:] : [
            "AVURLAssetHTTPHeaderFieldsKey": source.headers
        ]
        let asset = AVURLAsset(url: source.url, options: options)
        let item = AVPlayerItem(asset: asset)

        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.didPlayToEnd = true
                self.state = .ended
            }
        }
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshState() }
        }

        player.replaceCurrentItem(with: item)
        player.play()
        // 条目 readyToPlay 之前保持 .preparing：加载失败会由 refreshState 变成 .failed，
        // 播放页据此改用 VLCKit 兜底
    }

    func play() {
        let wanted = rate
        player.play()
        // AVPlayer.play() 会把速率重置为 1x：恢复用户设置的倍速
        if wanted > 0, wanted != 1 {
            player.rate = wanted
        }
        didPlayToEnd = false
        state = .playing
    }

    func pause() {
        player.pause()
        state = .paused
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        statusObservation = nil
        state = .ended
    }

    func seek(to time: TimeInterval) async {
        let target = CMTime(seconds: max(0, time), preferredTimescale: 600)
        // 使用系统默认的时间容差：零容差在拖动进度条时明显更慢
        await player.seek(to: target)
    }

    func selectAudioTrack(id: Int32) {
        selectTrack(id: id, characteristic: .audible)
    }

    func selectSubtitleTrack(id: Int32?) {
        selectTrack(id: id, characteristic: .legible)
    }

    func addExternalSubtitle(url: URL, encoding: String.Encoding?) async throws {}
    func removeExternalSubtitles() {}

    /// 已缓冲到的位置：取已加载时间区间里最靠后的结尾。
    var bufferedDuration: TimeInterval {
        guard let item = player.currentItem else { return 0 }
        let end = item.loadedTimeRanges.map { CMTimeRangeGetEnd($0.timeRangeValue).seconds }.max() ?? 0
        return end.isFinite ? end : 0
    }

    func setFillMode(_ fill: Bool) {
        wantsFill = fill
        playerLayer?.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    /// 截图：用 AVAssetImageGenerator 取当前时间点的画面（异步，不阻塞主线程）。
    func takeSnapshot() async -> Data? {
        guard let item = player.currentItem else { return nil }
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        guard let frame = try? await generator.image(at: player.currentTime()) else { return nil }
        return UIImage(cgImage: frame.image).pngData()
    }

    // MARK: - 轨道

    private func selectTrack(id: Int32?, characteristic: AVMediaCharacteristic) {
        guard let item = player.currentItem else { return }
        Task { @MainActor in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: characteristic) else { return }
            if let id, group.options.indices.contains(Int(id)) {
                item.select(group.options[Int(id)], in: group)
            } else {
                item.select(nil, in: group)
            }
        }
    }

    private static func tracks(in group: AVMediaSelectionGroup, kind: TrackKind) -> [PlaybackTrack] {
        group.options.enumerated().map { index, option in
            PlaybackTrack(
                id: Int32(index),
                name: option.displayName,
                language: option.extendedLanguageTag,
                kind: kind
            )
        }
    }

    /// 条目就绪后读取一次音轨/字幕轨列表（异步加载，不阻塞主线程）。
    private func loadTracksIfNeeded(_ item: AVPlayerItem) {
        guard !tracksLoaded, !isLoadingTracks, item.status == .readyToPlay else { return }
        isLoadingTracks = true
        Task { @MainActor [weak self] in
            let audio = try? await item.asset.loadMediaSelectionGroup(for: .audible)
            let subtitle = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            guard let self, self.player.currentItem === item else { return }
            self.audioTracksValue = audio.map { Self.tracks(in: $0, kind: .audio) } ?? []
            self.subtitleTracksValue = subtitle.map { Self.tracks(in: $0, kind: .subtitle) } ?? []
            self.tracksLoaded = true
            self.isLoadingTracks = false
        }
    }

    // MARK: - 渲染层 / PiP / AirPlay

    func attachPlayerLayer(_ layer: AVPlayerLayer) {
        playerLayer = layer
        layer.player = player
        layer.videoGravity = wantsFill ? .resizeAspectFill : .resizeAspect
        if AVPictureInPictureController.isPictureInPictureSupported() {
            pipController = AVPictureInPictureController(playerLayer: layer)
        }
    }

    var isPiPAvailable: Bool { pipController != nil }
    var isPiPActive: Bool { pipController?.isPictureInPictureActive ?? false }

    func togglePiP() {
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else {
            pipController.startPictureInPicture()
        }
    }

    // MARK: - 状态轮询（避免 KVO 的并发问题）

    private func startTicking() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshState() }
        }
    }

    private func refreshState() {
        guard let item = player.currentItem, !didPlayToEnd else { return }
        switch item.status {
        case .failed:
            state = .failed(item.error?.localizedDescription ?? "AVPlayer 加载失败")
        case .readyToPlay:
            loadTracksIfNeeded(item)
            switch player.timeControlStatus {
            case .waitingToPlayAtSpecifiedRate:
                // 网络卡顿：界面显示转圈
                state = .buffering(progress: 0)
            case .paused:
                state = .paused
            case .playing:
                state = .playing
            @unknown default:
                break
            }
        case .unknown:
            break // 还在准备，保持 .preparing
        @unknown default:
            break
        }
    }
}

/// AVPlayer 渲染视图（PiP 需要 AVPlayerLayer）。
struct AVPlayerSurface: UIViewRepresentable {
    let engine: AVPlayerEngine

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        engine.attachPlayerLayer(view.playerLayer)
        return view
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        // 视图身份没变但换了引擎时（切集后未重建视图），把新播放器接到现有图层上
        if uiView.playerLayer.player !== engine.player {
            engine.attachPlayerLayer(uiView.playerLayer)
        }
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// AirPlay 路由按钮（仅 AVPlayer 内核可用）。
struct AirPlayRouteView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .yellow
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
