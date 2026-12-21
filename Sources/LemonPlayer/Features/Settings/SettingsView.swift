import SwiftUI
import LemonCore
import LemonDownloads
import LemonGuangya
import LemonNetwork
import LemonPersistence
import LemonSubtitle

struct SettingsView: View {
    @Environment(SessionStore.self) private var session
    private static let tmdbKeyDefaultsKey = "lemonplayer.tmdb.key"
    private let tmdbDefaults = AccountDefaults()
    @State private var downloadedBytes: Int64 = 0
    @State private var completedCount = 0
    @State private var showClearConfirm = false
    @State private var showLogoutConfirm = false
    @State private var showClearFontsConfirm = false
    /// 「清除缓存」点了之后再选清除哪一类
    @State private var showClearCacheDialog = false
    /// 调低容量上限会删除已下载的视频：先确认
    @State private var pendingStorageLimitGB: Int?
    /// 当前已生效的容量上限（取消调整时恢复用）
    @State private var appliedLimitGB = UserDefaults.standard.integer(forKey: DownloadsViewModel.storageLimitKey)
    @State private var showStorageLimitConfirm = false
    @State private var tmdbKey = AccountDefaults().string(forKey: "lemonplayer.tmdb.key") ?? ""
    @State private var tmdbSaved = false
    @State private var evictionCount = 0
    /// 开发者模式（调试功能默认隐藏）：连续点击「版本」7 次开启
    @State private var developerMode = UserDefaults.standard.bool(forKey: "lemonplayer.developerMode")
    @State private var versionTaps = 0
    @State private var storageLimitGB = UserDefaults.standard.integer(forKey: "lemonplayer.downloads.limitGB")
    @State private var fontCount = SubtitleFontStore.count
    @State private var tokenCopyNotice: String?
    @State private var fileTestResult: String?
    @State private var isTestingFile = false
    @State private var networkCacheBytes: Int64 = 0
    @State private var posterCacheBytes: Int64 = 0
    /// 启动时打开的页面
    @State private var startupTab = AppTab.startup

    var body: some View {
        Form {
            Section("账号") {
                // 不直接显示账号标识，只显示登录状态，旁边是头像占位图
                // 头像和媒体库没有海报时的占位图用同一套渐变
                HStack(spacing: AppSpacing.m) {
                    ZStack {
                        LinearGradient(
                            colors: PosterPlaceholder.colors(for: "光鸭云盘"),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Text("光")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .frame(width: 36, height: 36)
                    .clipShape(Circle())
                    VStack(alignment: .leading, spacing: AppSpacing.xs) {
                        Text("光鸭云盘")
                        if case .loggedIn = session.state {
                            Text("已登录")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("未登录")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, AppSpacing.xs)
                .accessibilityElement(children: .combine)
                LabeledContent {
                    Text("公开接口（无需登录）")
                } label: {
                    Label("Bangumi", systemImage: "books.vertical")
                }

                Button(role: .destructive) {
                    showLogoutConfirm = true
                } label: {
                    Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }

            Section {
                Picker(selection: $startupTab) {
                    ForEach(AppTab.startupOptions, id: \.self) { tab in
                        Text(tab.title).tag(tab)
                    }
                } label: {
                    Label("启动页", systemImage: "power")
                }
                .onChange(of: startupTab) { _, tab in
                    UserDefaults.standard.set(tab.rawValue, forKey: AppTab.startupKey)
                }
            } header: {
                Text("通用")
            } footer: {
                Text("下次启动 App 时打开所选页面。")
            }

            Section {
                // 网络缓存与海报缓存合并成一行，点了再选清除哪一类，这一节不至于太长
                Button {
                    showClearCacheDialog = true
                } label: {
                    LabeledContent {
                        Text(Formatters.fileSize(networkCacheBytes + posterCacheBytes))
                            .monospacedDigit()
                    } label: {
                        Label("清除缓存", systemImage: "trash")
                    }
                }
                .disabled(networkCacheBytes + posterCacheBytes == 0)

                LabeledContent {
                    Text("\(completedCount) 个 · \(Formatters.fileSize(downloadedBytes))")
                        .monospacedDigit()
                } label: {
                    Label("已下载", systemImage: "arrow.down.circle")
                }

                Picker(selection: $storageLimitGB) {
                    Text("不限制").tag(0)
                    Text("2 GB").tag(2)
                    Text("5 GB").tag(5)
                    Text("10 GB").tag(10)
                    Text("20 GB").tag(20)
                } label: {
                    Label("容量上限", systemImage: "gauge")
                }
                .onChange(of: storageLimitGB) { _, newValue in
                    // 取消调整时把选择器恢复原值，会再次触发这里：已经生效的上限不需要处理
                    guard newValue != appliedLimitGB else { return }
                    // 调低上限会立刻删除已下载的视频：先告诉用户会删几个，确认后再执行
                    Task {
                        let victims = await DownloadManager.shared.previewStorageEviction(
                            maxBytes: Int64(newValue) * 1024 * 1024 * 1024
                        )
                        if victims.isEmpty {
                            applyStorageLimit(newValue)
                        } else {
                            evictionCount = victims.count
                            pendingStorageLimitGB = newValue
                            showStorageLimitConfirm = true
                        }
                    }
                }

                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Label("清理全部下载", systemImage: "trash")
                }
                .disabled(completedCount == 0)
            } header: {
                Text("存储")
            } footer: {
                Text("缓存包含网络缓存和海报缓存。海报缓存在离线时也可显示，清除网络缓存不会删除海报。\n超出上限时自动清理最久未使用的已下载视频（不影响进行中的任务）。")
            }

            Section {
                playbackToggle("自动播放下一集", systemImage: "play.circle", key: PlaybackPreferences.autoPlayNextKey)
                playbackToggle("左右滑动调整进度", systemImage: "arrow.left.and.right", key: PlaybackPreferences.swipeSeekKey)
                playbackToggle("双击左右两侧快退 / 快进", systemImage: "hand.tap", key: PlaybackPreferences.doubleTapSkipKey)
                playbackToggle("长按画面临时 2 倍速", systemImage: "hand.draw", key: PlaybackPreferences.longPressBoostKey)
            } header: {
                Text("播放")
            } footer: {
                Text("左右滑动调整进度：在画面上向右拖动快进、向左拖动快退，松手后跳转，拖动约 250pt 是一分钟；画面最左缘仍用于右滑退出播放页。")
            }

            Section("播放与字幕") {
                NavigationLink {
                    SubtitleStyleSettingsView()
                } label: {
                    Label("字幕样式", systemImage: "textformat.size")
                }
                Button(role: .destructive) {
                    showClearFontsConfirm = true
                } label: {
                    Label("清除已导入字幕字体（\(fontCount)）", systemImage: "trash")
                }
                .disabled(fontCount == 0)
                Text("ASS 特效字幕的自定义字体在播放页「字幕 → 导入 ASS 字体」添加；导入后重播生效。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("媒体库（可选）") {
                SecureField("TMDB API Key", text: $tmdbKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(saveTMDBKey)
                // 保存与状态放在同一行（左边按钮、右边状态），清除是单独一行：不用把两个按钮挤在一排
                LabeledContent {
                    if tmdbSaved {
                        Label("已保存", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                } label: {
                    Button("保存 Key", action: saveTMDBKey)
                        .disabled(tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Button(role: .destructive) {
                    tmdbKey = ""
                    tmdbDefaults.removeObject(forKey: Self.tmdbKeyDefaultsKey)
                    tmdbSaved = false
                } label: {
                    Label("清除 Key", systemImage: "trash")
                }
                .disabled(tmdbDefaults.string(forKey: Self.tmdbKeyDefaultsKey)?.isEmpty != false)
                .onChange(of: tmdbKey) { _, _ in
                    // 修改后「已保存」不再成立，直到再次点保存
                    tmdbSaved = false
                }
                Text("可选。Bangumi 匹配不到时用 TMDB 兜底海报（真人影视更适用）。留空则只用 Bangumi。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            // 诊断相关的操作收进一个二级页面，设置首页只保留一个入口
            Section {
                NavigationLink {
                    DiagnosticsToolsView()
                } label: {
                    Label("诊断", systemImage: "stethoscope")
                }
            } footer: {
                Text("登录失败时：先跑连通性测试，再导出诊断日志发给开发者。")
            }

            // 调试功能只在开发者模式显示：access_token 等同于账号登录凭据，不该出现在普通用户的页面上
            if developerMode {
                Section {
                    Button {
                        Task {
                            if let token = try? await session.validAccessToken() {
                                UIPasteboard.general.string = token
                                tokenCopyNotice = "已复制 access_token（\(token.prefix(12))…）"
                            } else {
                                tokenCopyNotice = "未登录或 token 不可用"
                            }
                        }
                    } label: {
                        Label("复制 access_token", systemImage: "key")
                    }
                    if let tokenCopyNotice {
                        Text(tokenCopyNotice).font(.footnote).foregroundStyle(.secondary)
                    }
                    if case .loggedIn(let subject) = session.state {
                        LabeledContent("账号标识", value: subject)
                    }
                    Text("access_token 就是你的登录凭据，两小时后才失效。不要发给任何人；排查问题请优先导出诊断日志（已脱敏）。")
                        .font(.footnote)
                        .foregroundStyle(.orange)

                    Button {
                        Task { await testFileList() }
                    } label: {
                        HStack {
                            Text("测试根目录文件接口")
                            Spacer()
                            if isTestingFile { ProgressView() }
                        }
                    }
                    .disabled(isTestingFile)
                    if let fileTestResult {
                        Text(fileTestResult)
                            .font(.footnote)
                            .foregroundStyle(fileTestResult.hasPrefix("✅") ? .green : .red)
                    }
                    Text("查看文件接口原始响应片段，用于排查解析/路径问题。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button("关闭开发者模式", role: .destructive) {
                        developerMode = false
                        versionTaps = 0
                        UserDefaults.standard.set(false, forKey: "lemonplayer.developerMode")
                    }
                } header: {
                    // 调试功能会暴露登录凭据：节标题用橙色提示这是非常规功能
                    Text("调试")
                        .foregroundStyle(.orange)
                }
            }

            Section("关于") {
                LabeledContent {
                    Text(LemonCore.version)
                } label: {
                    Label("版本", systemImage: "number")
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    // 连续点击 7 次开启开发者模式
                    versionTaps += 1
                    if versionTaps >= 7, !developerMode {
                        developerMode = true
                        versionTaps = 0
                        UserDefaults.standard.set(true, forKey: "lemonplayer.developerMode")
                    }
                }
                LabeledContent {
                    Text(LemonCore.build)
                } label: {
                    Label("构建", systemImage: "hammer")
                }
                NavigationLink {
                    DemoPlayerView()
                } label: {
                    Label("演示播放（无需登录）", systemImage: "play.rectangle")
                }
                NavigationLink {
                    LicenseView()
                } label: {
                    Label("开源许可与免责声明", systemImage: "doc.text")
                }
            }
        }
        .navigationTitle("设置")
        .task { await refreshStorage() }
        .confirmationDialog("退出登录？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                Task { await session.logout() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本机的媒体库缓存、播放进度和已下载的视频不会被删除。")
        }
        .alert("确认清理全部下载？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) {
                Task {
                    await DownloadManager.shared.removeAll()
                    await refreshStorage()
                }
            }
        } message: {
            Text("已下载的视频文件会被删除，无法恢复。")
        }
        .confirmationDialog("调低容量上限？", isPresented: $showStorageLimitConfirm, titleVisibility: .visible) {
            Button("删除并调低", role: .destructive) {
                applyStorageLimit(pendingStorageLimitGB ?? storageLimitGB)
            }
            Button("取消", role: .cancel) {
                // 恢复到之前生效的上限
                storageLimitGB = appliedLimitGB
                pendingStorageLimitGB = nil
            }
        } message: {
            Text("会有 \(evictionCount) 个已下载的视频被删除（最久没看的先删），进行中的任务不受影响。")
        }
        .confirmationDialog("清除哪一类缓存？", isPresented: $showClearCacheDialog, titleVisibility: .visible) {
            Button("网络缓存（\(Formatters.fileSize(networkCacheBytes))）", role: .destructive) {
                URLCache.shared.removeAllCachedResponses()
                networkCacheBytes = 0
            }
            .disabled(networkCacheBytes == 0)
            Button("海报缓存（\(Formatters.fileSize(posterCacheBytes))）", role: .destructive) {
                Task {
                    await PosterImageLoader.shared.clearCache()
                    posterCacheBytes = 0
                }
            }
            .disabled(posterCacheBytes == 0)
            Button("全部清除", role: .destructive) {
                URLCache.shared.removeAllCachedResponses()
                networkCacheBytes = 0
                Task {
                    await PosterImageLoader.shared.clearCache()
                    posterCacheBytes = 0
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("海报缓存在离线时也可以显示；清除后，相关页面下次打开时会重新下载。")
        }
        .confirmationDialog("清除已导入的字幕字体？", isPresented: $showClearFontsConfirm, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                SubtitleFontStore.removeAll()
                fontCount = SubtitleFontStore.count
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("ASS 特效字幕里依赖这些字体会回退为默认字体。")
        }
    }

    /// 播放页的开关：直接读写设置，没有保存步骤。
    private func playbackToggle(_ title: String, systemImage: String, key: String) -> some View {
        Toggle(isOn: Binding(
            get: { PlaybackPreferences.isEnabled(key) },
            set: { UserDefaults.standard.set($0, forKey: key) }
        )) {
            Label(title, systemImage: systemImage)
        }
    }

    private func saveTMDBKey() {
        tmdbDefaults.set(
            tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines),
            forKey: Self.tmdbKeyDefaultsKey
        )
        tmdbSaved = true
    }

    /// 应用容量上限：超过时自动清理最久未看的已下载视频。
    private func applyStorageLimit(_ limitGB: Int) {
        UserDefaults.standard.set(limitGB, forKey: DownloadsViewModel.storageLimitKey)
        appliedLimitGB = limitGB
        storageLimitGB = limitGB
        pendingStorageLimitGB = nil
        Task {
            await DownloadManager.shared.enforceStorageLimit(maxBytes: Int64(limitGB) * 1024 * 1024 * 1024)
            await refreshStorage()
        }
    }

    private func refreshStorage() async {
        downloadedBytes = await DownloadManager.shared.totalDownloadedBytes()
        completedCount = await DownloadManager.shared.completedCount()
        networkCacheBytes = Int64(URLCache.shared.currentDiskUsage)
        posterCacheBytes = await PosterImageLoader.shared.cacheBytes()
    }

    /// 直接打文件接口，展示原始响应片段（排查解析/路径问题）。
    private func testFileList() async {
        isTestingFile = true
        fileTestResult = nil
        defer { isTestingFile = false }
        do {
            let service = GuangyaFileService(identity: session.identity)
            let page = try await session.authorized { token in
                try await service.listFiles(
                    parentID: "",
                    page: 0,
                    pageSize: 20,
                    orderBy: 3,
                    sortType: 0,
                    accessToken: token
                )
            }
            fileTestResult = "✅ 根目录 \(page.items.count) 项，total=\(page.total)"
        } catch {
            fileTestResult = "❌ \(error.localizedDescription)"
        }
    }

}

#Preview {
    NavigationStack { SettingsView() }
        .environment(SessionStore())
}
