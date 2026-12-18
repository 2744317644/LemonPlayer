import SwiftUI

/// 无海报时的占位卡片：按标题首字与哈希取色的渐变（Plex / Infuse 风格）。
struct PosterPlaceholder: View {
    let title: String

    private static let palettes: [[Color]] = [
        [.orange, .pink],
        [.blue, .purple],
        [.teal, .blue],
        [.indigo, .cyan],
        [.pink, .purple],
        [.green, .teal]
    ]

    /// 固定算法取色：`hashValue` 每次进程启动都带随机种子，同一部番的颜色会变。
    private static func paletteIndex(for title: String) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in title.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100000001b3
        }
        return Int(hash % UInt64(palettes.count))
    }

    /// 某个标题对应的渐变色（其他占位图，例如设置页的账号头像，也用同一套取色）。
    static func colors(for title: String) -> [Color] {
        palettes[paletteIndex(for: title)]
    }

    var body: some View {
        let colors = Self.colors(for: title)
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(String(title.prefix(1)))
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
        }
    }
}
