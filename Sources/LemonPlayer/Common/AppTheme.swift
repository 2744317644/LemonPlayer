import SwiftUI

/// 强调色分两种用途：填充（进度条、选中标记）用柠檬黄；白底上的文字和小图标用深一档的琥珀色，
/// 否则纯黄在白底上对比度不够。琥珀色定义在 Asset Catalog 的 AccentColor 里（深色模式下自动变亮），
/// 同时也是整个 App 的全局 tint，登录前后使用同一套颜色。
enum AppColors {
    /// 填充：进度条、播放页的选中标记
    static let accent = Color(red: 1.0, green: 0.84, blue: 0.04)
    /// 文字与小图标（浅色背景上是深琥珀，深色背景上是亮琥珀）
    static let accentText = Color("AccentColor")
}

/// 间距只用这几档。
enum AppSpacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

/// 圆角只用三档：小标签、卡片与输入框、面板与浮层。
enum AppRadius {
    static let tag: CGFloat = 8
    static let card: CGFloat = 14
    static let panel: CGFloat = 22
}

/// 行内海报缩略图只有两档：列表行里的小图，以及侧栏、下载行里稍大的一档。
/// 类型图标放在同样尺寸的框里居中，有海报的行和没有海报的行高度才一致。
enum PosterThumb {
    static let row = CGSize(width: 36, height: 52)
    static let card = CGSize(width: 44, height: 64)
}

extension View {
    /// 固定为海报缩略图的尺寸并裁圆角。
    func posterThumb(_ size: CGSize) -> some View {
        frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: AppRadius.tag, style: .continuous))
    }
}

/// 页面里的节标题：左边是标题，右边是说明（媒体库的「全部番剧」、详情页的「剧集」共用）。
struct SectionHeader: View {
    let title: String
    var caption: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.bold())
            Spacer()
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 细进度条（海报角标、剧集行、继续观看卡片、下载行共用）。
struct ThinProgressBar: View {
    let fraction: Double
    /// 线条粗细：叠在图片上用默认的 3pt，列表行里用 4pt
    var thickness: CGFloat = 3
    var color: Color = AppColors.accent
    var track: Color = Color.white.opacity(0.3)

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(track)
                Capsule()
                    .fill(color)
                    .frame(width: max(proxy.size.width * min(max(fraction, 0), 1), fraction > 0 ? 3 : 0))
            }
        }
        .frame(height: thickness)
    }
}

/// 主操作按钮：柠檬黄底 + 黑色文字（黄底上放白字对比度不够）。
struct LemonProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.black.opacity(isEnabled ? 1 : 0.45))
            .padding(.horizontal, AppSpacing.l)
            .padding(.vertical, AppSpacing.s + AppSpacing.xs)
            .frame(minHeight: 44)
            .background(
                AppColors.accent.opacity(isEnabled ? 1 : 0.45),
                in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

extension ButtonStyle where Self == LemonProminentButtonStyle {
    static var lemonProminent: LemonProminentButtonStyle {
        LemonProminentButtonStyle()
    }
}

/// 统一的底部提示：材质背景，4 秒后消失，可以带一个操作（例如「撤销」）。
struct Toast: Equatable {
    let id = UUID()
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?

    static func == (lhs: Toast, rhs: Toast) -> Bool {
        lhs.id == rhs.id
    }
}

private struct ToastModifier: ViewModifier {
    @Binding var toast: Toast?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let toast {
                    HStack(spacing: AppSpacing.m) {
                        Text(toast.message)
                            .font(.footnote)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                        if let title = toast.actionTitle, let action = toast.action {
                            Button {
                                action()
                                self.toast = nil
                            } label: {
                                Text(title)
                                    .font(.footnote.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(AppColors.accentText)
                        }
                    }
                    .padding(.horizontal, AppSpacing.l)
                    .padding(.vertical, AppSpacing.m)
                    .background(
                        .regularMaterial,
                        in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                    )
                    .padding(.horizontal, AppSpacing.l)
                    .padding(.bottom, AppSpacing.l)
                    // 出现时从下方 8pt 上浮，比单纯的淡入更容易注意到
                    .transition(.opacity.combined(with: .offset(y: 8)))
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled {
                            self.toast = nil
                        }
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: toast)
    }
}

extension View {
    /// 显示一条底部提示；传 nil 表示当前没有提示。
    func toast(_ toast: Binding<Toast?>) -> some View {
        modifier(ToastModifier(toast: toast))
    }
}
