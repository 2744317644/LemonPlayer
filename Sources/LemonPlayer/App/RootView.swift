import SwiftUI
import LemonDownloads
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

enum AppTab: String, Hashable {
    case browse
    case library
    case downloads
    case settings

    /// 「启动页」设置的存储键
    static let startupKey = "lemonplayer.startupTab"
    /// 设置里可以选择作为启动页的页面
    static let startupOptions: [AppTab] = [.browse, .library]

    /// 启动时打开的页面：按设置里的「启动页」，默认是网盘。
    static var startup: AppTab {
        guard
            let raw = UserDefaults.standard.string(forKey: startupKey),
            let tab = AppTab(rawValue: raw),
            startupOptions.contains(tab)
        else { return .browse }
        return tab
    }

    var title: String {
        switch self {
        case .browse: return "网盘"
        case .library: return "媒体库"
        case .downloads: return "下载"
        case .settings: return "设置"
        }
    }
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
    var selectedTab: AppTab = AppTab.startup
    var browseDestination: BrowseDestination?

    /// 跳到网盘页并打开指定番剧所在的目录。
    func openFolder(series: LibrarySeries) {
        guard let folderID = series.folderID else { return }
        browseDestination = BrowseDestination(folderID: folderID, folderName: series.sourceTitle ?? series.title)
        selectedTab = .browse
    }
}

/// Tab 角标用的下载状态：直接订阅下载管理器，不依赖下载页是否打开过。
@MainActor
@Observable
final class DownloadBadge {
    /// 下载中与排队中的任务数
    private(set) var activeCount = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        let manager = DownloadManager.shared
        task = Task { [weak self] in
            for await records in await manager.updates() {
                guard let self else { return }
                activeCount = records.filter { $0.state == .downloading || $0.state == .queued }.count
            }
        }
    }
}

struct MainTabView: View {
    @Environment(SessionStore.self) private var session
    @State private var navigator = AppNavigator()
    /// 媒体库模型由 Tab 栏创建并放进环境：扫描状态要显示在 Tab 角标上，
    /// 而媒体库页面在第一次切到那个 Tab 之前并不存在。
    @State private var libraryModel: LibraryViewModel?
    @State private var downloadBadge = DownloadBadge()

    var body: some View {
        TabView(selection: $navigator.selectedTab) {
            NavigationStack {
                BrowseView()
            }
            .tabItem {
                Label("网盘", systemImage: "externaldrive")
            }
            .tag(AppTab.browse)

            Group {
                if let libraryModel {
                    LibraryTabRoot()
                        .environment(libraryModel)
                } else {
                    ProgressView()
                }
            }
            .tabItem {
                // 扫描中换成旋转箭头，切到别的 Tab 也能看出媒体库正在更新
                Label("媒体库", systemImage: libraryModel?.phase == .scanning ? "arrow.clockwise" : "rectangle.stack")
            }
            .badge(libraryBadge)
            .tag(AppTab.library)

            NavigationStack {
                DownloadsView()
            }
            .tabItem {
                Label("下载", systemImage: "arrow.down.circle")
            }
            // 后台有任务在下载时，角标显示进行中的数量
            .badge(downloadBadge.activeCount)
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
        .task {
            guard libraryModel == nil else { return }
            let created = LibraryViewModel(session: session)
            // 缓存读完再交给页面，避免先闪一下空状态
            await created.loadCached()
            libraryModel = created
        }
        .task { downloadBadge.start() }
    }

    /// 扫描进度百分比；总量还不知道时不显示。
    private var libraryBadge: String? {
        guard let progress = libraryModel?.scanProgress, progress.total > 0 else { return nil }
        return "\(Int(Double(progress.done) / Double(progress.total) * 100))%"
    }
}

#Preview {
    RootView()
        .environment(SessionStore())
}