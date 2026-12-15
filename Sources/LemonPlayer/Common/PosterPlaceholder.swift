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

    var body: some View {
        let colors = Self.palettes[abs(title.hashValue) % Self.palettes.count]
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(String(title.prefix(1)))
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
        }
    }
}
