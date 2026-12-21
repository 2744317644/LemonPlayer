import Foundation

/// 播放页的开关（设置页「播放」一节可改）。没有写入过设置时默认全部开启。
enum PlaybackPreferences {
    static let autoPlayNextKey = "lemonplayer.playback.autoPlayNext"
    static let swipeSeekKey = "lemonplayer.playback.swipeSeek"
    static let doubleTapSkipKey = "lemonplayer.playback.doubleTapSkip"
    static let longPressBoostKey = "lemonplayer.playback.longPressBoost"

    static func isEnabled(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }
}
