#if canImport(MobileVLCKit)
import Foundation
import UIKit
import MobileVLCKit
import LemonPlayback

/// MobileVLCKit 内核适配（ADR-003）。
/// 注意：VLCKit 回调在后台线程，统一用 `Task { @MainActor }` 送回主线程。
@MainActor
final class VLCKitEngine: NSObject, PlaybackEngine {
    private let player = VLCMediaPlayer()
    private var durationValue: TimeInterval = 0
    private var stateValue: PlaybackState = .idle
    private var audioTracksValue: [PlaybackTrack] = []
    private var subtitleTracksValue: [PlaybackTrack] = []
    private var externalSubtitleURLs: [URL] = []
    private let fontsDirectory: URL?

    init(fontsDirectory: URL? = nil) {
        self.fontsDirectory = fontsDirectory
        super.init()
        player.delegate = self
    }

    // MARK: - 渲染视图绑定（VLCKit 用 drawable）

    private weak var renderView: UIView?

    /// 当前绑定的渲染视图（供 SwiftUI 在引擎变化后判断是否需要重新绑定）。
    var boundRenderView: UIView? { renderView }

    func attachRenderSurface(_ view: UIView) {
        renderView = view
        player.drawable = view
    }

    // MARK: - PlaybackEngine

    var state: PlaybackState { stateValue }

    var currentTime: TimeInterval {
        let milliseconds = player.time.intValue
        guard milliseconds > 0 else { return 0 }
        return TimeInterval(milliseconds) / 1000.0
    }

    var duration: TimeInterval {
        if let media = player.media {
            let milliseconds = media.length.intValue
            if milliseconds > 0 {
                return TimeInterval(milliseconds) / 1000.0
            }
        }
        return durationValue
    }

    var rate: Float {
        get { player.rate }
        set { player.rate = newValue }
    }

    var audioTracks: [PlaybackTrack] { audioTracksValue }
    var subtitleTracks: [PlaybackTrack] { subtitleTracksValue }
    var supportsNativeASS: Bool { true }

    func load(_ source: PlaybackSource) async throws {
        stateValue = .preparing
        durationValue = 0
        audioTracksValue = []
        subtitleTracksValue = []
        externalSubtitleURLs = []

        let media = VLCMedia(url: source.url)
        media.addOption(":network-caching=1500")
        media.addOption(":http-referrer=\(source.headers["Referer"] ?? "https://www.guangyapan.com/")")
        if let userAgent = source.headers["User-Agent"] {
            media.addOption(":http-user-agent=\(userAgent)")
        }
        // 自定义字幕字体（ASS 特效字体族）
        if let fontsDirectory,
           FileManager.default.fileExists(atPath: fontsDirectory.path) {
            media.addOption(":sub-fonts-dir=\(fontsDirectory.path)")
        }
        player.media = media
        player.play()
    }

    func play() {
        // 刚进入播放页、媒体还在打开时点「暂停」再点「播放」：这里不能直接返回，
        // 否则播放被丢弃、界面短暂停在错误状态。VLC 对未打开的媒体调用 play 是安全的。
        player.play()
    }

    func pause() {
        player.pause()
    }

    func stop() {
        player.stop()
        stateValue = .ended
    }

    func seek(to time: TimeInterval) async {
        let milliseconds = Int32(clamping: Int(time * 1000))
        player.time = VLCTime(int: milliseconds)
        refreshTracks()
    }

    func selectAudioTrack(id: Int32) {
        player.currentAudioTrackIndex = id
    }

    func selectSubtitleTrack(id: Int32?) {
        player.currentVideoSubTitleIndex = id ?? -1
    }

    func addExternalSubtitle(url: URL, encoding: String.Encoding?) async throws {
        // 刚 load 完 VLC 还没进入可播放状态，此时挂字幕会被忽略：最多等 3 秒
        var waited = 0.0
        while !stateValue.isActive, waited < 3 {
            try? await Task.sleep(for: .milliseconds(200))
            waited += 0.2
        }
        // 播放中热挂字幕用 enforce: true，否则部分容器（MKV）不会立即生效
        player.addPlaybackSlave(url, type: .subtitle, enforce: true)
        externalSubtitleURLs.append(url)
        refreshTracks()
        // 部分容器不会自动选中外部字幕轨：切到 VLC 报告的最后一条字幕轨（刚挂上的）
        selectLatestSubtitleTrack()
        // VLC 异步解析字幕文件，稍后再选一次
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            self?.refreshTracks()
            self?.selectLatestSubtitleTrack()
        }
    }

    private func selectLatestSubtitleTrack() {
        let indexes = player.videoSubTitlesIndexes ?? []
        if let last = indexes.last, let index = (last as? NSNumber)?.int32Value, index >= 0 {
            player.currentVideoSubTitleIndex = index
        }
    }

    func removeExternalSubtitles() {
        externalSubtitleURLs = []
        player.currentVideoSubTitleIndex = -1
        refreshTracks()
    }

    func setFillMode(_ fill: Bool) {
        // VLC 的 scaleFactor：0 = 保持比例完整显示，1 = 铺满
        player.scaleFactor = fill ? 1 : 0
    }

    /// 截图：VLCKit 把画面写到文件是异步的，最多等 1.5 秒。
    func takeSnapshot() async -> Data? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lemon-snapshot-\(UUID().uuidString).png")
        // 宽高传 0 表示使用视频原始尺寸
        player.saveVideoSnapshot(at: url.path, withWidth: 0, andHeight: 0)
        for _ in 0..<15 {
            if let data = try? Data(contentsOf: url) {
                try? FileManager.default.removeItem(at: url)
                return data
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    // MARK: - 轨道

    private func refreshTracks() {
        let audioIndexes = player.audioTrackIndexes ?? []
        let audioNames = (player.audioTrackNames ?? []) as? [String] ?? []
        // VLC 音轨 0 = 关闭，不作为可选音轨展示；名称取 VLC 给出的语言/标题
        audioTracksValue = zip(audioIndexes, audioNames).compactMap { number, name in
            guard let index = (number as? NSNumber)?.int32Value, index > 0 else { return nil }
            return PlaybackTrack(id: index, name: name.isEmpty ? "音轨 \(index)" : name, language: nil, kind: .audio)
        }
        // VLC 字幕轨 -1 = 关闭，不作为可选轨道展示；名称取 VLC 给出的语言/标题
        let subtitleIndexes = player.videoSubTitlesIndexes ?? []
        let subtitleNames = (player.videoSubTitlesNames ?? []) as? [String] ?? []
        subtitleTracksValue = zip(subtitleIndexes, subtitleNames).compactMap { number, name in
            guard let index = (number as? NSNumber)?.int32Value, index >= 0 else { return nil }
            return PlaybackTrack(id: index, name: name.isEmpty ? "字幕 \(index)" : name, language: nil, kind: .subtitle)
        }
        + externalSubtitleURLs.enumerated().map { offset, url in
            PlaybackTrack(id: Int32(offset), name: url.lastPathComponent, language: nil, kind: .subtitle, isExternal: true)
        }
    }
}

extension VLCKitEngine: VLCMediaPlayerDelegate {
    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshTracks()
            switch self.player.state {
            case .playing:
                self.stateValue = .playing
            case .paused:
                self.stateValue = .paused
            case .buffering:
                self.stateValue = .buffering(progress: 0)
            case .opening:
                self.stateValue = .preparing
            case .ended:
                self.stateValue = .ended
            case .error:
                self.stateValue = .failed("VLC 播放错误")
            default:
                break
            }
        }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.durationValue == 0, let media = self.player.media, media.length.intValue > 0 {
                self.durationValue = TimeInterval(media.length.intValue) / 1000.0
            }
        }
    }
}
#endif
