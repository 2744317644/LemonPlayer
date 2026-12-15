import SwiftUI

@main
@MainActor
struct LemonPlayerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var session = SessionStore()

    init() {
        _ = AppMetrics.launchStartedAt
        // 字幕等网络资源走 URLCache（AsyncImage 使用共享缓存）；海报另走 PosterCache 磁盘缓存
        URLCache.shared = URLCache(
            memoryCapacity: 64 * 1024 * 1024,
            diskCapacity: 512 * 1024 * 1024
        )
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
        }
    }
}
