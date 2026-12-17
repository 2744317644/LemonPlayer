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
    @State private var probeResult: String?
    @State private var probing = false
    @State private var deviceCodeProbe: String?
    @State private var storageLimitGB = UserDefaults.standard.integer(forKey: "lemonplayer.downloads.limitGB")
    @State private var fontCount = SubtitleFontStore.count
    @State private var tokenCopyNotice: String?
    @State private var fileTestResult: String?
    @State private var isTestingFile = false
    @State private var networkCacheBytes: Int64 = 0
    @State private var posterCacheBytes: Int64 = 0

    var body: some View {
        Form {
            Section("账号") {
                switch session.state {
                case .loggedIn(let subject):
                    LabeledContent("光鸭云盘", value: subject)
                default:
                    LabeledContent("光鸭云盘", value: "未登录")
                }
                LabeledContent("Bangumi", value: "公开接口（无需登录）")

                Button("退出登录", role: .destructive) {
                    showLogoutConfirm = true
                }
            }

            Section("存储") {
                LabeledContent {
                    Text(Formatters.fileSize(networkCacheBytes))
                } label: {
                    Label("网络缓存", systemImage: "internaldrive")
                }
                Button("清除网络缓存") {
                    URLCache.shared.removeAllCachedResponses()
                    networkCacheBytes = 0
                }
                LabeledContent {
                    Text(Formatters.fileSize(posterCacheBytes))
                } label: {
                    Label("海报缓存", systemImage: "photo.on.rectangle")
                }
                Button("清除海报缓存") {
                    Task {
                        await PosterImageLoader.shared.clearCache()
                        posterCacheBytes = 0
                    }
                }
                Text("海报缓存在离线时也可显示；清除网络缓存不会删除海报。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                LabeledContent {
                    Text("\(completedCount) 个 · \(Formatters.fileSize(downloadedBytes))")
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

                Button("清理全部下载", role: .destructive) {
                    showClearConfirm = true
                }
                .disabled(completedCount == 0)

                Text("超出上限时自动清理最久未使用的已下载视频（不影响进行中的任务）。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("播放与字幕") {
                NavigationLink("字幕样式") {
                    SubtitleStyleSettingsView()
                }
                Button("清除已导入字幕字体（\(fontCount)）", role: .destructive) {
                    showClearFontsConfirm = true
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
                HStack {
                    Button("保存 Key") {
                        tmdbDefaults.set(
                            tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines),
                            forKey: Self.tmdbKeyDefaultsKey
                        )
                        tmdbSaved = true
                    }
                    .disabled(tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("清除 Key", role: .destructive) {
                        tmdbKey = ""
                        tmdbDefaults.removeObject(forKey: Self.tmdbKeyDefaultsKey)
                        tmdbSaved = false
                    }
                    .disabled(tmdbDefaults.string(forKey: Self.tmdbKeyDefaultsKey)?.isEmpty != false)
                    if tmdbSaved {
                        Label("已保存", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                .onChange(of: tmdbKey) { _, _ in
                    // 修改后「已保存」不再成立，直到再次点保存
                    tmdbSaved = false
                }
                Text("可选。Bangumi 匹配不到时用 TMDB 兜底海报（真人影视更适用）。留空则只用 Bangumi。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("诊断") {
                Button {
                    Task { await runNetworkProbe() }
                } label: {
                    HStack {
                        Text("测试光鸭 API 连通性")
                        Spacer()
                        if probing {
                            ProgressView()
                        }
                    }
                }
                .disabled(probing)

                if let probeResult {
                    Text(probeResult)
                        .font(.footnote)
                        .foregroundStyle(probeResult.contains("✅") ? .green : .red)
                }

                Button("测试扫码授权接口") {
                    Task { await probeDeviceCode() }
                }
                if let deviceCodeProbe {
                    Text(deviceCodeProbe)
                        .font(.footnote)
                        .foregroundStyle(deviceCodeProbe.contains("✅") ? .green : .red)
                }

                NavigationLink("诊断日志") {
                    DiagnosticsView()
                }
                Text("登录失败时：先跑连通性测试，再导出诊断日志发给开发者。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            // 调试功能只在开发者模式显示：access_token 等同于账号登录凭据，不该出现在普通用户的页面上
            if developerMode {
                Section("调试") {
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

    /// 用一个故意无效的 token 请求 /user/me：
    /// - 401/117 → 网络可达（符合预期）
    /// - 传输错误 → 本机网络无法直连光鸭
    private func runNetworkProbe() async {
        probing = true
        probeResult = nil
        defer { probing = false }

        do {
            _ = try await session.auth.me(accessToken: "invalid-probe-token")
            probeResult = "⚠️ 返回了意外结果，但网络可达"
        } catch {
            if let guangya = error as? GuangyaError, guangya == .tokenExpired {
                probeResult = "✅ 网络可达光鸭 API（401 属预期：探测用 token 无效）"
            } else if let http = error as? HTTPError {
                probeResult = "❌ 网络无法访问光鸭 API：\(http.localizedDescription)"
            } else {
                probeResult = "❌ 网络异常：\(error.localizedDescription)"
            }
        }
    }

    /// 申请一次设备码（不轮询、不展示）：判断扫码登录的入口接口是否正常。
    private func probeDeviceCode() async {
        deviceCodeProbe = nil
        do {
            let code = try await session.auth.requestDeviceCode()
            deviceCodeProbe = "✅ 设备码接口正常（有效期 \(code.expiresIn)s / 轮询间隔 \(code.interval)s）"
        } catch {
            deviceCodeProbe = "❌ 设备码接口失败：\(error.localizedDescription)"
        }
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .environment(SessionStore())
}
