import Foundation
import LemonCore
import LemonPlayback
import LemonSubtitle

/// 每个文件记住的字幕选择与偏移（按 fileID）。
public struct SubtitlePreference: Codable, Sendable, Equatable {
    public var primaryFileName: String?
    public var secondaryFileName: String?
    public var offset: TimeInterval
    /// 用户在这个文件上主动关闭过字幕：下次播放不要再自动匹配。
    /// 旧数据没有该字段，解码为 nil（视为 false）。
    public var subtitlesDisabled: Bool?
    /// 用户选过的内嵌字幕轨（内核报告的轨道序号）。有值时优先恢复它，而不是重新匹配外挂字幕。
    /// 旧数据没有该字段，解码为 nil。
    public var embeddedSubtitleID: Int32?

    public init(
        primaryFileName: String? = nil,
        secondaryFileName: String? = nil,
        offset: TimeInterval = 0,
        subtitlesDisabled: Bool? = nil,
        embeddedSubtitleID: Int32? = nil
    ) {
        self.primaryFileName = primaryFileName
        self.secondaryFileName = secondaryFileName
        self.offset = offset
        self.subtitlesDisabled = subtitlesDisabled
        self.embeddedSubtitleID = embeddedSubtitleID
    }

    /// 是否应该跳过自动匹配（主动关闭过，且之后没有再选择其他字幕）。
    public var shouldSkipAutoMatch: Bool {
        subtitlesDisabled == true && primaryFileName == nil
    }
}

public actor SubtitlePreferenceStore {
    private let defaults: AccountDefaults
    private let storageKey = "lemonplayer.subtitle.preference"

    public init(defaults: @Sendable () -> UserDefaults = { .standard }, account: String = AccountScope.currentSubject()) {
        self.defaults = AccountDefaults(defaults: defaults(), subject: account)
    }

    public func preference(for fileID: String) -> SubtitlePreference? {
        loadMap()[fileID]
    }

    public func save(_ preference: SubtitlePreference, for fileID: String) {
        var map = loadMap()
        map[fileID] = preference
        persist(map)
    }

    public func clear() {
        defaults.removeObject(forKey: storageKey)
    }

    private func loadMap() -> [String: SubtitlePreference] {
        guard let data = defaults.data(forKey: storageKey),
              let map = try? JSONDecoder().decode([String: SubtitlePreference].self, from: data) else {
            return [:]
        }
        return map
    }

    private func persist(_ map: [String: SubtitlePreference]) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

/// 全局字幕样式。
public actor SubtitleStyleStore {
    private let defaults: AccountDefaults
    private let storageKey = "lemonplayer.subtitle.style"

    public init(defaults: @Sendable () -> UserDefaults = { .standard }, account: String = AccountScope.currentSubject()) {
        self.defaults = AccountDefaults(defaults: defaults(), subject: account)
    }

    public func load() -> SubtitleStyle {
        guard let data = defaults.data(forKey: storageKey),
              let style = try? JSONDecoder().decode(SubtitleStyle.self, from: data) else {
            return .default
        }
        return style
    }

    public func save(_ style: SubtitleStyle) {
        guard let data = try? JSONEncoder().encode(style) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

/// 记住的播放倍速：每集新建引擎后都要恢复成用户上次用的速度。
public actor PlaybackRateStore {
    private let defaults: AccountDefaults
    private let storageKey = "lemonplayer.playback.rate"

    public init(defaults: @Sendable () -> UserDefaults = { .standard }, account: String = AccountScope.currentSubject()) {
        self.defaults = AccountDefaults(defaults: defaults(), subject: account)
    }

    public func load() -> Float {
        guard let value = defaults.object(forKey: storageKey) as? NSNumber else { return PlaybackRates.default }
        let rate = value.floatValue
        return rate > 0 ? rate : PlaybackRates.default
    }

    public func save(_ rate: Float) {
        guard rate > 0 else { return }
        defaults.set(NSNumber(value: rate), forKey: storageKey)
    }
}
