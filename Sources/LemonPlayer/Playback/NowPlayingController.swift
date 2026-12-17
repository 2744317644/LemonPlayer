import Foundation
import MediaPlayer
import AVFoundation

/// 锁屏 / 控制中心（Now Playing）与远程控制。
@MainActor
final class NowPlayingController {
    static let shared = NowPlayingController()

    private var configured = false
    var onPlay: (() -> Void)?
    var onPause: (() -> Void)?
    var onSeek: ((TimeInterval) -> Void)?
    /// 快进/快退的相对偏移（秒）：锁屏的 ±10 秒按钮、耳机线控。
    var onSkip: ((TimeInterval) -> Void)?
    /// 切换到下一集 / 上一集；返回 false 表示没有可切换的剧集（命令按失败处理）。
    var onNextTrack: (() -> Bool)?
    var onPreviousTrack: (() -> Bool)?
    /// 快进/快退的步长（秒）。
    let skipInterval: TimeInterval = 10

    func configure() {
        guard !configured else { return }
        configured = true

        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            self?.onPlay?()
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.onPause?()
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            if self.isCurrentlyPlaying {
                self.onPause?()
            } else {
                self.onPlay?()
            }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self,
                  let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            self.onSeek?(event.positionTime)
            return .success
        }

        // 锁屏 / 控制中心的快进快退按钮（没有注册时锁屏上不显示这两个按钮）
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: skipInterval)]
        center.skipForwardCommand.addTarget { [weak self] _ in
            self?.onSkip?(self?.skipInterval ?? 10)
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: skipInterval)]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            self?.onSkip?(-(self?.skipInterval ?? 10))
            return .success
        }
        // 耳机的「下一曲 / 上一曲」手势切换剧集
        center.nextTrackCommand.addTarget { [weak self] _ in
            (self?.onNextTrack?() ?? false) ? .success : .commandFailed
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            (self?.onPreviousTrack?() ?? false) ? .success : .commandFailed
        }
    }

    func update(title: String, duration: TimeInterval, position: TimeInterval, rate: Float, isPlaying: Bool) {
        isCurrentlyPlaying = isPlaying
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = title
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? Double(rate) : 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        isCurrentlyPlaying = false
    }

    private(set) var isCurrentlyPlaying = false
}
