import Foundation
import LemonGuangya

enum Formatters {
    static func fileSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        return formatter.string(fromByteCount: bytes)
    }

    /// 下载速度，如「1.2 MB/s」。
    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "" }
        return fileSize(Int64(bytesPerSecond)) + "/s"
    }

    /// 剩余时间，如「还剩 3 分钟」。
    static func remaining(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        if seconds < 60 { return "还剩 \(Int(seconds.rounded(.up))) 秒" }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 60 { return "还剩 \(minutes) 分钟" }
        return String(format: "还剩 %.1f 小时", Double(minutes) / 60)
    }

    static func relativeDate(_ date: Date?) -> String {
        guard let date else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    static func subtitle(for file: GuangyaFile) -> String {
        let parts = [fileSize(file.size), relativeDate(file.modifiedAt)].filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }
}
