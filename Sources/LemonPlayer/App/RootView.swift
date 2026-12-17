import SwiftUI
import LemonMedia
import LemonPlayback

struct RootView: View {
    @Environment(SessionStore.self) private var session

    var body: some View {
        Group {
        if ProcessInfo.processInfo.arguments.contains("-playerDemo") {
            // UI 测试 / 截图：真实播放器界面（示例 HLS，不登录）
            NavigationStack {
                PlayerView(
                    demoSource: PlaybackSource(
                        url: URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_adv_example_hevc/master.m3u8")!,
                        title: "演示视频"
                    )
                )
            }
        } else if ProcessInfo.processInfo.arguments.contains("-demoPlayer") {
            // UI 测试 / 截图用：直接进演示播放，不用登录
            NavigationStack {
                DemoPlayerView()
            }
        } else {
            Group {
                switch session.state {
                case .checking:
                    ProgressView("检查登录状态…")
                        .task { await session.restore() }
                case .loggedOut:
                    LoginView()
                case .failed(let message):
                    SessionFailureView(message: message)
                case .loggedIn:
                    MainTabView()
                }
            }
        }
        }
        // 整个 App（含登录页）使用同一套强调色
        .tint(AppColors.accentText)
        .onAppear { AppMetrics.markReady() }
    }
}

struct SessionFailureView: View {
    @Environment(SessionStore.self) private var session
    let message: String

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)

            Text("登录状态恢复失败")
                .font(.headline)

            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button {
                Task { await session.restore() }
            } label: {
                Text("重试")
            }
            .buttonStyle(.lemonProminent)

            Button("重新登录") {
                Task { await session.logout() }
            }
            .font(.footnote)
        }
        .padding()
    }
}

struct LibraryTabRoot: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        if horizontalSizeClass == .regular {
            LibrarySplitView()
        } else {
            NavigationStack {
                LibraryView()
            }
        }
    }
}

enum AppTab: Hashable {
    case browse
    case library
    case downloads
    case settings
}

/// 「在网盘中查看」的目标目录（由网盘页消费后置空）。
struct BrowseDestination: Equatable {
    let folderID: String
    let folderName: String

    static func == (lhs: BrowseDestination, rhs: BrowseDestination) -> Bool {
        lhs.folderID == rhs.folderID
    }
}

/// 跨页面跳转：切换 Tab 并把目标目录交给网盘页。
@MainActor
@Observable
final class AppNavigator {
    var selectedTab: AppTab = .browse
    var browseDestination: BrowseDestination?

    /// 跳到网盘页并打开指定番剧所在的目录。
    func openFolder(series: LibrarySeries) {
        guard let folderID = series.folderID else { return }
        browseDestination = BrowseDestination(folderID: folderID, folderName: series.sourceTitle ?? series.title)
        selectedTab = .browse
    }
}

struct MainTabView: View {
    @State private var navigator = AppNavigator()

    var body: some View {
        TabView(selection: $navigator.selectedTab) {
            NavigationStack {
                BrowseView()
            }
            .tabItem {
                Label("网盘", systemImage: "externaldrive")
            }
            .tag(AppTab.browse)

            LibraryTabRoot()
                .tabItem {
                    Label("媒体库", systemImage: "rectangle.stack")
                }
                .tag(AppTab.library)

            NavigationStack {
                DownloadsView()
            }
            .tabItem {
                Label("下载", systemImage: "arrow.down.circle")
            }
            .tag(AppTab.downloads)

            NavigationStack {
                SettingsView()
            }
            .tabItem {
                Label("设置", systemImage: "gearshape")
            }
            .tag(AppTab.settings)
        }
        .environment(navigator)
    }
}

#Preview {
    RootView()
        .environment(SessionStore())
}