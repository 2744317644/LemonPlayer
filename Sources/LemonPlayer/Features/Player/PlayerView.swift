import SwiftUI
import AVKit
import UniformTypeIdentifiers
import LemonGuangya
import LemonMedia
import LemonPlayback
import LemonSubtitle

struct PlayerView: View {
    private let files: [GuangyaFile]
    private let demoSource: PlaybackSource?
    /// 番剧名（从媒体库进入时有）：播放页标题显示为「番剧名 · 第 N 集」
    private let seriesTitle: String?
    @State private var index: Int

    @Environment(SessionStore.self) private var session
    @State private var model: PlayerViewModel?
    /// 用户在结尾倒计时卡片上取消了本次自动连播
    @State private var autoAdvanceCancelled = false
    /// 文件对应的番剧海报（fileID → 海报地址）：取播放地址期间用它做模糊底图
    @State private var thumbnails: [String: URL] = [:]

    init(file: GuangyaFile) {
        files = [file]
        demoSource = nil
        seriesTitle = nil
        _index = State(initialValue: 0)
    }

    /// UI 测试/截图：直接进真实播放器界面（示例 HLS，不需要登录）。
    init(demoSource: PlaybackSource) {
        let displayName = demoSource.title.isEmpty ? "演示视频" : demoSource.title
        files = [GuangyaFile(id: "demo", parentID: "", name: displayName, size: 0, kind: .video)]
        self.demoSource = demoSource
        seriesTitle = nil
        _index = State(initialValue: 0)
    }

    init(files: [GuangyaFile], startIndex: Int = 0, seriesTitle: String? = nil) {
        self.files = files
        self.demoSource = nil
        self.seriesTitle = seriesTitle
        _index = State(initialValue: min(max(0, startIndex), max(0, files.count - 1)))
    }

    private var currentFile: GuangyaFile? {
        guard files.indices.contains(index) else { return nil }
        return files[index]
    }

    /// 播放页标题：从媒体库进入时是「番剧名 · 第 N 集」，否则是清理过的文件名（原始文件名放在「更多」里）。
    private func displayTitle(for file: GuangyaFile?) -> String {
        guard let file else { return "播放" }
        if let seriesTitle {
            if let episode = MediaNameParser.detectEpisode(in: file.name) {
                return "\(seriesTitle) · 第 \(episode) 集"
            }
            return seriesTitle
        }
        let cleaned = SeriesFolderResolver.cleanTitle(file.name)
        return cleaned.isEmpty ? file.name : cleaned
    }

    var body: some View {
        Group {
            if let model {
                PlayerContent(
                    model: model,
                    title: displayTitle(for: currentFile),
                    posterURL: currentFile.flatMap { thumbnails[$0.id] },
                    fileName: currentFile?.name ?? "",
                    episodes: files,
                    currentIndex: index,
                    hasNextEpisode: index + 1 < files.count,
                    hasPreviousEpisode: index > 0,
                    autoAdvanceCancelled: $autoAdvanceCancelled,
                    onSelectEpisode: { selected in
                        guard selected != index, files.indices.contains(selected) else { return }
                        model.stop(deactivatingAudioSession: false)
                        index = selected
                    },
                    onNextEpisode: {
                        advanceToNextEpisode()
                    },
                    onPreviousEpisode: {
                        goToPreviousEpisode()
                    }
                )
            } else {
                ProgressView("准备播放…")
            }
        }
        .navigationTitle(currentFile?.name ?? "播放")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .statusBarHidden(true)
        .task {
            thumbnails = await LibraryThumbnails.load()
        }
        .task(id: index) {
            // 切换剧集：停用音频会话会通知其他 App 恢复播放，两集之间会听到别的声音
            autoAdvanceCancelled = false
            model?.stop(deactivatingAudioSession: false)
            model = nil
            guard let file = currentFile else { return }
            let created = PlayerViewModel(file: file, session: session, demoSource: demoSource)
            // 锁屏 / 耳机的「下一曲 / 上一曲」
            created.onNextEpisode = {
                guard index + 1 < files.count else { return }
                model?.stop(deactivatingAudioSession: false)
                index += 1
            }
            created.onPreviousEpisode = {
                guard index > 0 else { return }
                model?.stop(deactivatingAudioSession: false)
                index -= 1
            }
            model = created
            await created.start()
        }
        .onChange(of: model?.didFinish) { _, finished in
            // 用户在倒计时卡片上点过「取消」，或设置里关闭了自动连播：播完停在结束卡片上，不自动跳到下一集
            guard finished == true, !autoAdvanceCancelled,
                  PlaybackPreferences.isEnabled(PlaybackPreferences.autoPlayNextKey) else { return }
            advanceToNextEpisode()
        }
        .onDisappear {
            model?.stop()
        }
    }

    private func advanceToNextEpisode() {
        guard index + 1 < files.count else { return }
        model?.stop(deactivatingAudioSession: false)
        index += 1
    }

    private func goToPreviousEpisode() {
        guard index > 0 else { return }
        model?.stop(deactivatingAudioSession: false)
        index -= 1
    }
}

/// 播放页浮层的布局常量（单位 pt，横屏）。
private enum PlayerOverlayLayout {
    /// 右侧面板的宽度；iPad 上略宽
    static let panelWidth: CGFloat = 320
    static let panelWidthPad: CGFloat = 380
    /// 面板与屏幕右缘的距离
    static let panelTrailing: CGFloat = 18
    /// 面板底边与屏幕底边的距离：让开底部三行控制区
    static let panelBottom: CGFloat = 119
    /// 计算面板最大高度时预留的底部空间（比 panelBottom 多一点余量）
    static let panelBottomReserve: CGFloat = 131
    /// 底部控制区内容与屏幕底边的距离
    static let bottomBarInset: CGFloat = 16
    /// 结尾倒计时卡片相对画面中心上移的距离：让开画面中央和底部控制区
    static let countdownCardOffset: CGFloat = -96
}

/// 播放页中间的手势提示：图标 + 文字，可以带一条进度（亮度 / 音量）。
private struct PlayerHUD: Equatable {
    let icon: String
    let text: String
    var fraction: Double?
}

private struct PlayerContent: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let model: PlayerViewModel
    /// 显示用的标题（「番剧名 · 第 N 集」）
    let title: String
    /// 番剧海报：加载期间做模糊底图；没有匹配到媒体库的文件为空
    let posterURL: URL?
    /// 原始文件名，显示在「更多」面板里
    let fileName: String
    let episodes: [GuangyaFile]
    let currentIndex: Int
    let hasNextEpisode: Bool
    let hasPreviousEpisode: Bool
    /// 用户取消了本次自动连播
    @Binding var autoAdvanceCancelled: Bool
    let onSelectEpisode: (Int) -> Void
    let onNextEpisode: () -> Void
    let onPreviousEpisode: () -> Void

    @State private var showControls = true
    @State private var isLocked = false
    @State private var showFontImporter = false
    @State private var activePanel: PlayerPanel?
    @State private var hud: PlayerHUD?
    @State private var dragStartBrightness: Double?
    @State private var dragStartVolume: Float?
    /// 本次拖动的方向：手指刚开始移动时判定，之后不再改变
    @State private var dragAxis: DragAxis?
    /// 拖动调整进度：按下时的播放位置，以及已经拖出的偏移（秒）
    @State private var seekDragStart: Double?
    @State private var seekDragDelta: Double = 0
    @State private var hideTask: Task<Void, Never>?
    /// 进入播放页之前的屏幕亮度，退出时恢复
    @State private var originalBrightness: Double?
    /// 正在拖动进度条：期间控制层不自动隐藏
    @State private var isScrubbing = false
    /// 本次进入播放页是否锁定过横屏；退出时据此恢复，不依赖当下的 size class（旋转会改变它）
    @State private var didLockOrientation = false
    /// 快进 / 快退的次数，用来触发触感反馈
    @State private var seekCount = 0
    /// 长按临时倍速是否生效中
    @State private var isRateBoosting = false

    enum PlayerPanel: String, Identifiable {
        case subtitles
        case audio
        case speed
        case style
        case episodes
        case more

        var id: String { rawValue }
    }

    private enum DragAxis {
        case horizontal
        case vertical
    }

    /// 左侧边缘右滑退出播放器（导航栏已隐藏，需要自己实现返回手势）。
    private var edgeSwipe: some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .global)
            .onEnded { value in
                guard !isLocked,
                      value.startLocation.x < 48,
                      value.translation.width > 80 else { return }
                dismiss()
            }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // 尺寸不能为 0，否则系统音量滑杆不会被创建，音量手势就没有起点
            VolumeControlView()
                .frame(width: 10, height: 10)
                .allowsHitTesting(false)
                .offset(x: -40, y: -40)

            // 取播放地址、加载失败时的底图：模糊的番剧海报（没有海报时是强调色渐变），等待期间不只是一片黑
            if model.phase != .ready {
                backdrop
                    .ignoresSafeArea()
            }

            // 按引擎身份决定视图身份：切集后换了内核，渲染视图必须重建才能绑定到新的播放器
            surface
                .id(ObjectIdentifier(model.engine))
                .ignoresSafeArea()
                .transaction { $0.animation = nil }

            if model.phase == .loading {
                loadingStatus("获取播放地址…")
                loadingBackButton
            }

            if case .failed(let message) = model.phase {
                VStack(spacing: 12) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                    Text(message)
                        .multilineTextAlignment(.center)
                        .font(.footnote)
                    Button("重试") {
                        Task { await model.retry() }
                    }
                    .buttonStyle(.lemonProminent)
                }
                .foregroundStyle(.white)
                .padding()

                loadingBackButton
            }

            if model.phase == .ready {
                if isLocked {
                    lockOverlay
                } else {
                    subtitleOverlay

                    gestureLayer

                    if model.isBuffering, !model.didFinish {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.3)
                            .transition(.opacity)
                            .animation(.easeInOut(duration: 0.2), value: model.isBuffering)
                    }

                    // 结尾倒计时：提前告知要连播下一集，可以取消
                    if let countdown = nextEpisodeCountdown {
                        nextEpisodeCard(countdown)
                    }

                    // 最后一集播完：提供重播 / 选集，而不是停在最后一帧
                    if model.didFinish {
                        endedCard
                    }

                    if let hud {
                        // 手势提示：图标 + 文字，亮度 / 音量再带一条进度
                        VStack(spacing: AppSpacing.s) {
                            Image(systemName: hud.icon)
                                .font(.title2.weight(.semibold))
                            Text(hud.text)
                                .font(.headline)
                            if let fraction = hud.fraction {
                                ThinProgressBar(fraction: fraction, color: .white)
                                    .frame(width: 160)
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, AppSpacing.l)
                        .padding(.vertical, AppSpacing.m)
                        .background(
                            .black.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                        )
                        .transition(.opacity)
                        .animation(.easeOut(duration: 0.15), value: hud)
                    }

                    controls
                        .opacity(showControls ? 1 : 0)
                        .allowsHitTesting(showControls)
                        .animation(.easeInOut(duration: 0.2), value: showControls)

                    if let panel = activePanel {
                        GeometryReader { proxy in
                            panelCard(panel)
                                // 面板高度不得超过屏幕减去底部留白，否则会把 ZStack 撑高、视频层跟着放大
                                .frame(
                                    maxHeight: max(proxy.size.height - PlayerOverlayLayout.panelBottomReserve, 120),
                                    alignment: .bottomTrailing
                                )
                                .padding(.trailing, PlayerOverlayLayout.panelTrailing)
                                .padding(.bottom, PlayerOverlayLayout.panelBottom)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        }
                        .transition(.opacity)
                        .animation(.easeOut(duration: 0.18), value: activePanel)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onAppear {
            // iPhone 进入播放默认横屏；iPad 上不旋转整个 App，播放器全屏呈现即可
            if !DeviceClass.isPad {
                OrientationManager.lock(to: .landscape)
                didLockOrientation = true
            }
            if originalBrightness == nil {
                originalBrightness = BrightnessController.value
            }
            scheduleHide()
        }
        .onDisappear {
            if didLockOrientation {
                OrientationManager.lock(to: nil)
                didLockOrientation = false
            }
            // 亮度手势改过屏幕亮度：退出播放页后恢复
            if let originalBrightness {
                BrightnessController.set(originalBrightness)
            }
            originalBrightness = nil
        }
        .onChange(of: model.isPlaying) { _, playing in
            if playing, activePanel == nil { scheduleHide() }
        }
        .onChange(of: scenePhase) { _, phase in
            // 退到后台自动暂停；回前台保持横屏（否则从桌面返回会变竖屏）
            if phase == .background {
                // 画中画播放中退到后台不能暂停
                if !model.isPiPActive {
                    model.pauseForBackground()
                }
            } else if phase == .active, didLockOrientation {
                OrientationManager.lock(to: .landscape)
            }
        }
        .simultaneousGesture(edgeSwipe)
        // 双指缩放：切换画面比例（铺满 / 保持比例）
        .gesture(
            MagnifyGesture().onEnded { value in
                guard abs(value.magnification - 1) > 0.15 else { return }
                model.toggleFillMode()
                showHUD(PlayerHUD(icon: "arrow.up.left.and.arrow.down.right", text: model.isFillMode ? "画面：铺满" : "画面：保持比例"))
            }
        )
        // 轻触感反馈：播放 / 暂停、锁定、快进快退
        .sensoryFeedback(.impact(weight: .light), trigger: model.isPlaying)
        .sensoryFeedback(.impact(weight: .medium), trigger: isLocked)
        .sensoryFeedback(.selection, trigger: seekCount)
        .fileImporter(
            isPresented: $showFontImporter,
            allowedContentTypes: [.font],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                model.importSubtitleFonts(urls)
            }
        }
    }

    /// 加载期间的底图：模糊的海报，或没有海报时的强调色渐变。
    private var backdrop: some View {
        ZStack {
            if let posterURL {
                PosterImage(url: posterURL, contentMode: .fill) {
                    Color.clear
                }
                .clipped()
                .blur(radius: 40)
                .overlay(Color.black.opacity(0.5))
            } else {
                LinearGradient(
                    colors: [AppColors.accentText.opacity(0.35), .black],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }

    /// 等待画面：标题、转圈和状态文字，压在模糊底图上。
    private func loadingStatus(_ text: String) -> some View {
        VStack(spacing: AppSpacing.m) {
            Text(title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, AppSpacing.xl)
            ProgressView()
                .tint(.white)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.8))
        }
        .foregroundStyle(.white)
    }

    /// 锁屏后只保留解锁按钮（VidHub 左侧锁屏）。
    private var lockOverlay: some View {
        VStack {
            Spacer()
            HStack {
                Button {
                    withAnimation { isLocked = false; showControls = true }
                    scheduleHide()
                } label: {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("解锁屏幕")
                .padding(.leading, 18)
                Spacer()
            }
            Spacer()
        }
    }

    /// 加载中 / 失败时也保留左上角的返回按钮：取直链慢或失败时不必依赖左缘滑动退出。
    private var loadingBackButton: some View {
        VStack {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("返回")
                Spacer()
            }
            Spacer()
        }
        .padding(.leading, 12)
        .padding(.top, 8)
    }

    /// 最后一集播完后的结束卡片。
    private var endedCard: some View {
        VStack(spacing: 14) {
            Text("已播完")
                .font(.headline)
                .foregroundStyle(.white)
            HStack(spacing: 14) {
                Button {
                    model.replay()
                } label: {
                    Label("重新播放", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.lemonProminent)
                if episodes.count > 1 {
                    Button {
                        openPanel(.episodes)
                    } label: {
                        Label("选集", systemImage: "list.bullet")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: 360)
        }
        .padding(AppSpacing.l + AppSpacing.xs)
        // 与右侧面板同样是深色外观的材质，画面上的浮层只有一种质感
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous)
        )
        .environment(\.colorScheme, .dark)
    }

    /// 手势区域：整块画面。双击分左 / 中 / 右三区（快退、播放暂停、快进）。
    /// 拖动不分区域：左右拖动调整进度，上下拖动调整亮度（左半边）或音量（右半边）。
    private var gestureLayer: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                // 左侧双击快退
                Color.clear
                    .contentShape(Rectangle())
                    .simultaneousGesture(tapZone { skip(-10) })

                centerZone

                // 右侧双击快进
                Color.clear
                    .contentShape(Rectangle())
                    .simultaneousGesture(tapZone { skip(10) })
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(width: proxy.size.width))
        }
    }

    /// 中间双击播放 / 暂停；长按临时 2 倍速（设置里可以关闭长按）。
    @ViewBuilder
    private var centerZone: some View {
        let zone = Color.clear
            .contentShape(Rectangle())
            .simultaneousGesture(tapZone {
                model.togglePlay()
                showControls = true
                scheduleHide()
            })
        if PlaybackPreferences.isEnabled(PlaybackPreferences.longPressBoostKey) {
            zone
                .onLongPressGesture(minimumDuration: 0.5, maximumDistance: 30) {
                    // 按满 0.5 秒才开始加速，和单击显示控制层区分开
                    model.beginRateBoost()
                    isRateBoosting = true
                    showHUD(PlayerHUD(icon: "forward.fill", text: "2 倍速（松开恢复）"), hold: true)
                } onPressingChanged: { pressing in
                    guard !pressing else { return }
                    if isRateBoosting {
                        isRateBoosting = false
                        model.endRateBoost()
                        showHUD(PlayerHUD(icon: "forward.fill", text: "\(PlaybackRates.label(model.rate)) 倍速"))
                    }
                }
        } else {
            zone
        }
    }

    /// 双击画面左 / 右两侧：快退或快进 10 秒（设置里可以关闭）。
    private func skip(_ delta: Double) {
        guard PlaybackPreferences.isEnabled(PlaybackPreferences.doubleTapSkipKey) else { return }
        let backward = delta < 0
        showHUD(PlayerHUD(icon: backward ? "gobackward.10" : "goforward.10", text: backward ? "快退 10 秒" : "快进 10 秒"))
        seekCount += 1
        let target = model.currentTime + delta
        model.seek(to: backward ? max(0, target) : min(model.duration, target))
        scheduleHide()
    }

    /// 距结束不足 5 秒、且还有下一集时的剩余秒数；用户取消后不再出现。
    private var nextEpisodeCountdown: Int? {
        guard hasNextEpisode, !autoAdvanceCancelled, !model.didFinish, model.duration > 0,
              PlaybackPreferences.isEnabled(PlaybackPreferences.autoPlayNextKey) else { return nil }
        let remaining = model.duration - model.currentTime
        guard remaining > 0, remaining < 5 else { return nil }
        return Int(remaining.rounded(.up))
    }

    /// 结尾倒计时卡片：「即将播放 第 N+1 集」，带「取消」。
    private func nextEpisodeCard(_ countdown: Int) -> some View {
        let nextNumber = episodes.indices.contains(currentIndex + 1)
            ? (MediaNameParser.detectEpisode(in: episodes[currentIndex + 1].name) ?? currentIndex + 2)
            : currentIndex + 2
        return HStack(spacing: AppSpacing.xl) {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text("即将播放 第 \(nextNumber) 集")
                    .font(.subheadline.weight(.semibold))
                Text("\(countdown) 秒后开始")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .monospacedDigit()
            }
            Button("取消") {
                autoAdvanceCancelled = true
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, AppSpacing.l)
        .padding(.vertical, AppSpacing.m)
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
        )
        .environment(\.colorScheme, .dark)
        .offset(y: PlayerOverlayLayout.countdownCardOffset)
    }

    /// 双击快进/快退、调整亮度音量时短暂显示提示。
    /// - Parameter hold: 为 true 时提示不会自动消失（松手后再换一条会自动消失的提示）。
    private func showHUD(_ value: PlayerHUD, hold: Bool = false) {
        hud = value
        guard !hold else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            if hud == value { hud = nil }
        }
    }

    /// VidHub 手势：双击执行 doubleTap，单击显示/隐藏控制层。
    private func tapZone(doubleTap: @escaping () -> Void) -> some Gesture {
        ExclusiveGesture(TapGesture(count: 2), TapGesture())
            .onEnded { value in
                switch value {
                case .first:
                    doubleTap()
                case .second:
                    handleSurfaceTap()
                }
            }
    }

    private func handleSurfaceTap() {
        if activePanel != nil {
            activePanel = nil
            scheduleHide()
            return
        }
        showControls.toggle()
        if showControls { scheduleHide() }
    }

    private func openPanel(_ panel: PlayerPanel) {
        hideTask?.cancel()
        // 再次点击同一个按钮：收起面板
        if activePanel == panel {
            activePanel = nil
            scheduleHide()
            return
        }
        // 不包 withAnimation：避免视频层跟随布局动画出现“放大/缩放”
        activePanel = panel
    }

    /// 左右拖动调整进度，上下拖动调整亮度（左半边）或音量（右半边）。
    /// 方向在手指刚开始移动时判定一次；调整进度是松手后才跳转，拖动过程中只显示将跳到的时间。
    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                // 长按倍速进行中：这是「按住不动」之后的小幅移动，不当作拖动
                guard !isRateBoosting else { return }
                if dragAxis == nil {
                    let horizontal = abs(value.translation.width) > abs(value.translation.height)
                    if horizontal {
                        // 画面最左缘留给「右滑退出播放器」的手势；设置里关闭了滑动调整进度时也不响应
                        guard value.startLocation.x >= 48,
                              PlaybackPreferences.isEnabled(PlaybackPreferences.swipeSeekKey) else { return }
                        dragAxis = .horizontal
                        seekDragStart = model.currentTime
                        seekDragDelta = 0
                        // 拖动期间控制层不自动隐藏
                        hideTask?.cancel()
                    } else {
                        dragAxis = .vertical
                        if value.startLocation.x < width / 2 {
                            dragStartBrightness = BrightnessController.value
                        } else {
                            // 滑杆还没创建时取不到系统音量：从中等音量起算，而不是从 0（静音）开始
                            dragStartVolume = VolumeController.shared.value ?? 0.5
                        }
                    }
                }

                switch dragAxis {
                case .vertical:
                    let delta = -Double(value.translation.height) / 250
                    if dragStartBrightness != nil {
                        let next = min(max((dragStartBrightness ?? 0.5) + delta, 0), 1)
                        BrightnessController.set(next)
                        hud = PlayerHUD(icon: "sun.max", text: "亮度 \(Int(next * 100))%", fraction: next)
                    } else {
                        let next = Float(min(max(delta, -1), 1))
                        let volume = min(max((dragStartVolume ?? 0.5) + next, 0), 1)
                        VolumeController.shared.set(volume)
                        hud = PlayerHUD(icon: "speaker.wave.2.fill", text: "音量 \(Int(volume * 100))%", fraction: Double(volume))
                    }

                case .horizontal:
                    // 每 1pt 对应 0.25 秒：拖动约 250pt 是一分钟
                    let delta = Double(value.translation.width) * 0.25
                    seekDragDelta = delta
                    let target = min(max((seekDragStart ?? 0) + delta, 0), model.duration)
                    let forward = delta >= 0
                    hud = PlayerHUD(
                        icon: forward ? "goforward" : "gobackward",
                        text: "\(forward ? "快进" : "快退") \(Self.lengthText(delta)) · \(PlayerProgressBar.format(target))",
                        fraction: model.duration > 0 ? target / model.duration : 0
                    )

                case nil:
                    break
                }
            }
            .onEnded { _ in
                defer {
                    dragAxis = nil
                    seekDragStart = nil
                    seekDragDelta = 0
                }
                switch dragAxis {
                case .vertical:
                    dragStartBrightness = nil
                    dragStartVolume = nil
                    let current = hud
                    Task {
                        try? await Task.sleep(for: .milliseconds(700))
                        // 期间没有出现新的提示才清除
                        if hud == current { withAnimation { hud = nil } }
                    }
                case .horizontal:
                    let target = min(max((seekDragStart ?? 0) + seekDragDelta, 0), model.duration)
                    if abs(seekDragDelta) >= 1 {
                        seekCount += 1
                        model.seek(to: target)
                        showHUD(PlayerHUD(icon: "clock", text: PlayerProgressBar.format(target)))
                    }
                    scheduleHide()
                case nil:
                    break
                }
            }
    }

    /// 时长写成「32 秒」或「1 分 05 秒」。
    private static func lengthText(_ seconds: Double) -> String {
        let total = Int(abs(seconds).rounded())
        if total < 60 { return "\(total) 秒" }
        return String(format: "%d 分 %02d 秒", total / 60, total % 60)
    }

    @ViewBuilder
    private var surface: some View {
        if let engine = model.engine as? AVPlayerEngine {
            AVPlayerSurface(engine: engine)
        } else {
            #if canImport(MobileVLCKit)
            if let engine = model.engine as? VLCKitEngine {
                VLCVideoSurface(engine: engine)
            } else {
                unsupportedSurface
            }
            #else
            unsupportedSurface
            #endif
        }
    }

    private var unsupportedSurface: some View {
        VStack(spacing: 10) {
            Image(systemName: "play.slash")
                .font(.largeTitle)
            Text("当前构建未包含播放内核（需要 CocoaPods + MobileVLCKit）")
                .font(.footnote)
                .multilineTextAlignment(.center)
            Text("状态：\(String(describing: model.engine.state))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.white.opacity(0.8))
        .padding()
    }

    @ViewBuilder
    private var subtitleOverlay: some View {
        if !model.activeSubtitleLines.isEmpty {
            VStack {
                Spacer()
                SubtitleOverlayView(lines: model.activeSubtitleLines, style: model.subtitleStyle)
                    .padding(.bottom, model.subtitleStyle.bottomInset)
            }
            .allowsHitTesting(false)
        }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            bottomBar
        }
        // 底部控制区贴近屏幕底边（见 bottomBar 的下方留白），而不是停在 Home 指示条上方；
        // 顶部与左右的安全区照旧
        .ignoresSafeArea(.container, edges: .bottom)
        .background(
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.7), location: 0),
                    .init(color: .clear, location: 0.22),
                    .init(color: .clear, location: 0.62),
                    .init(color: .black.opacity(0.8), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            // 背景只是装饰，不参与点击：否则控制层可见时视频区域的单击会被它吞掉，
            // 手势层收不到，面板无法通过点击空白处关闭
            .allowsHitTesting(false)
        )
        // 暂停时的播放按钮相对整个屏幕居中。上下两条控制栏的高度不同（底部有三行），
        // 放进上面的纵向布局会被顶上去，所以单独盖在画面上。
        .overlay {
            GeometryReader { proxy in
                if !model.isPlaying {
                    centerPlayButton
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .ignoresSafeArea()
        }
        .opacity(showControls ? 1 : 0)
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .animation(.easeInOut(duration: 0.2), value: model.isPlaying)
    }

    /// 顶栏：左边是关闭 / 画面比例 / 从头播放，中间是标题，右边是截图 / 倍速
    /// （AVPlayer 内核时还有 AirPlay 和画中画）。全部是白色图标，不带底色。
    /// 标题只占按钮剩下的宽度：小屏横屏上先缩小字号，再截断，不会把按钮挤出屏幕。
    private var topBar: some View {
        HStack(spacing: AppSpacing.l) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("返回")

                Button {
                    model.toggleFillMode()
                    showHUD(
                        PlayerHUD(
                            icon: "arrow.up.left.and.arrow.down.right",
                            text: model.isFillMode ? "画面：铺满" : "画面：保持比例"
                        )
                    )
                    scheduleHide()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("切换画面比例")

                Button {
                    model.replay()
                    scheduleHide()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("从头播放")

                Text(title)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .layoutPriority(-1)
                .accessibilityAddTraits(.isHeader)

                if model.isAVPlayerEngine {
                    AirPlayRouteView()
                        .frame(width: 26, height: 26)

                    if model.isPiPAvailable {
                        Button {
                            model.togglePiP()
                        } label: {
                            Image(systemName: "pip")
                                .font(.system(size: 18, weight: .medium))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("画中画")
                    }
                }

                Button {
                    Task {
                        await model.saveSnapshot()
                        scheduleHide()
                    }
                } label: {
                    Image(systemName: "camera")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("截图")

                Button {
                    openPanel(.speed)
                } label: {
                    Image(systemName: "speedometer")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("播放速度")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, AppSpacing.l)
        .padding(.top, AppSpacing.s)
    }

    /// 画面正中的播放按钮（暂停时显示），白色图标，不带底色；位置见 `controls`。
    private var centerPlayButton: some View {
        Button {
            model.togglePlay()
            scheduleHide()
        } label: {
            Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 34, weight: .medium))
                .frame(width: 84, height: 84)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(model.isPlaying ? "暂停" : "播放")
    }

    /// 底部控制区（从上到下）：提示文字 → 影片信息与工具按钮 → 时间与进度条 → 锁屏 / 上一集 / 播放暂停 / 下一集 / 选集。
    /// 全部是白色图标，不带底色。
    private var bottomBar: some View {
        VStack(spacing: AppSpacing.s + 2) {
            if let notice = model.subtitleNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            if let resume = model.resumeNotice {
                Text(resume)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
            }
            if let notice = model.playbackNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
            }

            // 影片信息（左）与工具按钮（右）：音轨 / 字幕 / 字幕设置 / 更多
            HStack(spacing: AppSpacing.l) {
                Text(mediaInfo)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)

                Spacer(minLength: AppSpacing.l)

                HStack(spacing: AppSpacing.m) {
                    circledButton("waveform", "音轨") {
                        openPanel(.audio)
                    }
                    circledButton(
                        model.attachedSubtitleName == nil ? "captions.bubble" : "captions.bubble.fill",
                        "字幕"
                    ) {
                        openPanel(.subtitles)
                    }
                    circledButton("textformat.size", "字幕设置") {
                        openPanel(.style)
                    }
                    circledButton("ellipsis", "更多") {
                        openPanel(.more)
                    }
                }
            }

            // 时间与进度条：整行宽度
            HStack(spacing: AppSpacing.m) {
                Text(model.formattedPosition)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize()

                PlayerProgressBar(
                    current: model.currentTime,
                    duration: model.duration,
                    buffered: model.bufferedFraction,
                    onScrubbingChanged: { scrubbing in
                        isScrubbing = scrubbing
                        if scrubbing {
                            hideTask?.cancel()
                            showControls = true
                        } else {
                            scheduleHide()
                        }
                    },
                    onSeek: { value in
                        model.seek(to: value)
                        scheduleHide()
                    }
                )
                .frame(height: 30)

                Text(model.formattedDuration)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize()
            }

            // 锁屏（左）；上一集 / 播放暂停 / 下一集（中，只有一集时是快退 / 快进 10 秒）；选集（右）
            HStack(spacing: AppSpacing.l) {
                Button {
                    withAnimation { isLocked = true; showControls = false; activePanel = nil }
                } label: {
                    Image(systemName: "lock.open")
                        .font(.system(size: 21, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("锁定屏幕")

                Spacer()

                if episodes.count > 1 {
                    controlButton("backward.end.fill", "上一集", size: 22, enabled: hasPreviousEpisode) {
                        onPreviousEpisode()
                        scheduleHide()
                    }
                    playPauseButton
                    controlButton("forward.end.fill", "下一集", size: 22, enabled: hasNextEpisode) {
                        onNextEpisode()
                        scheduleHide()
                    }
                } else {
                    controlButton("gobackward.10", "快退 10 秒", size: 22) {
                        seekCount += 1
                        model.seek(to: max(0, model.currentTime - 10))
                        scheduleHide()
                    }
                    playPauseButton
                    controlButton("goforward.10", "快进 10 秒", size: 22) {
                        seekCount += 1
                        model.seek(to: min(model.duration, model.currentTime + 10))
                        scheduleHide()
                    }
                }

                Spacer()

                if episodes.count > 1 {
                    Button {
                        openPanel(.episodes)
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 21, weight: .medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("选集")
                } else {
                    // 右侧留一个同样宽度的占位，中间的按钮才会居中
                    Color.clear
                        .frame(width: 44, height: 44)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, AppSpacing.l)
        .padding(.top, AppSpacing.s)
        .padding(.bottom, PlayerOverlayLayout.bottomBarInset)
    }

    /// 影片信息（如「HEVC   1080P   MKV」），来自文件名和扩展名。
    private var mediaInfo: String {
        let lowered = fileName.lowercased()
        var parts: [String] = []
        if lowered.contains("x265") || lowered.contains("h265") || lowered.contains("hevc") {
            parts.append("HEVC")
        } else if lowered.contains("x264") || lowered.contains("h264") || lowered.contains("avc") {
            parts.append("AVC")
        }
        if let resolution = MediaNameParser.detectResolution(in: fileName) {
            parts.append(resolution.uppercased())
        }
        let ext = (fileName as NSString).pathExtension.uppercased()
        if !ext.isEmpty {
            parts.append(ext)
        }
        return parts.joined(separator: "   ")
    }

    /// 主操作按钮：默认 22pt 图标，可点区域不小于 44pt。
    private func controlButton(
        _ symbol: String,
        _ accessibility: String,
        size: CGFloat = 22,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(accessibility)
    }

    private var playPauseButton: some View {
        Button {
            model.togglePlay()
            scheduleHide()
        } label: {
            Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 26, weight: .medium))
                .frame(width: 56, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(model.isPlaying ? "暂停" : "播放")
    }

    /// 圆圈描边的工具按钮（音轨 / 字幕 / 更多）。
    private func circledButton(
        _ symbol: String,
        _ accessibility: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .background(
                    Circle()
                        .strokeBorder(.white.opacity(0.9), lineWidth: 1.2)
                )
                // 可点区域仍不小于 44pt，只是圆圈画得小一些
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .accessibilityLabel(accessibility)
    }

    /// 面板内容放不下时（如横屏下的字幕面板）改为内部滚动，而不是把整个播放器撑大。
    private func panelCard(_ panel: PlayerPanel) -> some View {
        ViewThatFits(in: .vertical) {
            panelContent(panel)
            ScrollView(.vertical, showsIndicators: false) {
                panelContent(panel)
            }
        }
        .frame(width: DeviceClass.isPad ? PlayerOverlayLayout.panelWidthPad : PlayerOverlayLayout.panelWidth, alignment: .leading)
        .padding(8)
        // 右侧面板用液态玻璃
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous))
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
    }

    @ViewBuilder
    private func panelContent(_ panel: PlayerPanel) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            switch panel {
            case .subtitles:
                subtitlePanel
            case .audio:
                audioPanel
            case .speed:
                speedPanel
            case .style:
                stylePanel
            case .episodes:
                episodesPanel
            case .more:
                morePanel
            }
        }
    }

    /// 右上角更多（VidHub 的「三个点」）。
    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("更多")
                .font(.headline)
                .padding(.horizontal, AppSpacing.s)
                .padding(.bottom, AppSpacing.xs)

            // 原始文件名只在这里显示
            Text(fileName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .padding(.horizontal, AppSpacing.s)
                .padding(.bottom, AppSpacing.s)

            if episodes.count > 1 {
                panelRowButton("选集（\(currentIndex + 1)/\(episodes.count)）", systemImage: "list.bullet") {
                    openPanel(.episodes)
                }
            }
            panelRowButton("字幕", systemImage: "captions.bubble") { openPanel(.subtitles) }
            panelRowButton("音轨", systemImage: "waveform") { openPanel(.audio) }
            panelRowButton("播放速度", systemImage: "speedometer") { openPanel(.speed) }
            panelRowButton("字幕设置", systemImage: "textformat.size") { openPanel(.style) }
            Divider().padding(.vertical, AppSpacing.s)
            panelRowButton("锁定屏幕", systemImage: "lock") {
                withAnimation {
                    isLocked = true
                    showControls = false
                    activePanel = nil
                }
            }
        }
    }

    /// 同文件夹选集（VidHub 左侧选集）。
    private var episodesPanel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("选集（\(currentIndex + 1)/\(episodes.count)）")
                .font(.headline)
                .padding(.horizontal, AppSpacing.s)
                .padding(.bottom, AppSpacing.xs)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(episodes.enumerated()), id: \.offset) { offset, episode in
                        panelRowButton(
                            SeriesFolderResolver.cleanTitle(episode.name),
                            systemImage: offset == currentIndex ? "play.circle.fill" : "circle",
                            isSelected: offset == currentIndex
                        ) {
                            activePanel = nil
                            onSelectEpisode(offset)
                        }
                    }
                }
            }
            .frame(maxHeight: 300)
        }
    }

    private var subtitlePanel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.attachedSubtitleName.map { "当前：\($0)" } ?? "当前：关闭")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, AppSpacing.s)
                .padding(.bottom, 2)

            panelRowButton("关闭字幕", systemImage: "eye.slash", isSelected: model.attachedSubtitleName == nil) {
                model.disableSubtitles()
            }
            panelRowButton("重新匹配同目录字幕", systemImage: "arrow.triangle.2.circlepath") {
                Task { await model.autoAttachSubtitle() }
            }

            // 视频文件自带的字幕轨（MKV 内封字幕、MP4/HLS 字幕）
            if !embeddedSubtitleTracks.isEmpty {
                Divider().padding(.vertical, AppSpacing.s)
                Text("内嵌字幕")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, AppSpacing.s)
                ForEach(embeddedSubtitleTracks) { track in
                    panelRowButton(track.name, systemImage: "captions.bubble", isSelected: model.selectedEmbeddedSubtitleID == track.id) {
                        model.selectEmbeddedSubtitle(id: track.id)
                    }
                }
            }

            Divider().padding(.vertical, AppSpacing.s)
            Text("字幕延迟（字幕比声音晚就调大）")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, AppSpacing.s)
            HStack(spacing: AppSpacing.s) {
                delayButton("-0.5s", -0.5)
                delayButton("-0.1s", -0.1)
                delayButton("+0.1s", 0.1)
                delayButton("+0.5s", 0.5)
            }
            .padding(.horizontal, AppSpacing.s)
            panelRowButton(
                "重置延迟（当前 \(String(format: "%+.1f", model.subtitleOffsetValue))s）",
                systemImage: "arrow.counterclockwise"
            ) {
                Task { await model.resetSubtitleOffset() }
            }
            Divider().padding(.vertical, AppSpacing.s)

            ForEach(model.subtitleCandidates) { candidate in
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("\(candidate.fileName) · \(candidate.language.displayName)")
                        .font(.subheadline)
                        .lineLimit(1)
                    HStack(spacing: AppSpacing.s) {
                        Button {
                            Task { await model.attachCandidate(candidate) }
                        } label: {
                            Label("设为主字幕", systemImage: "star.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button {
                            Task { await model.attachSecondary(candidate) }
                        } label: {
                            Label("设为副字幕", systemImage: "star")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, AppSpacing.s)
                .padding(.vertical, AppSpacing.xs)
            }
            if model.subtitleCandidates.isEmpty {
                Text("同目录未找到字幕")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, AppSpacing.s)
            }
            Divider().padding(.vertical, AppSpacing.s)
            panelRowButton("字幕设置（字号 / 颜色 / 描边 / 背景）", systemImage: "textformat.size") {
                openPanel(.style)
            }
            panelRowButton("导入 ASS 字体…", systemImage: "doc.badge.plus") { showFontImporter = true }
            if SubtitleFontStore.count > 0 {
                Text("已导入字体 \(SubtitleFontStore.count) 个（重播生效）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, AppSpacing.s)
            }
        }
    }

    /// 内核报告的字幕轨里，不是我们外挂的那些（外挂字幕在上方按文件列出）；
    /// 序号为负的是内核的「关闭字幕」占位项，不作为可选轨道显示。
    private var embeddedSubtitleTracks: [PlaybackTrack] {
        model.engine.subtitleTracks.filter { !$0.isExternal && $0.id >= 0 }
    }

    private func delayButton(_ title: String, _ delta: Double) -> some View {
        Button {
            Task { await model.adjustSubtitleOffset(delta) }
        } label: {
            Text(title)
                .font(.caption.monospacedDigit())
                .frame(maxWidth: .infinity)
                .padding(.vertical, AppSpacing.xs + 2)
        }
        .buttonStyle(.bordered)
    }

    private var audioPanel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("音轨")
                .font(.headline)
                .padding(.horizontal, AppSpacing.s)
                .padding(.bottom, AppSpacing.xs)
            // 没有手动选过时，默认生效的是第一条音轨
            let activeID = model.selectedAudioTrackID ?? model.engine.audioTracks.first?.id
            ForEach(model.engine.audioTracks) { track in
                panelRowButton(track.name, systemImage: "waveform", isSelected: activeID == track.id) {
                    model.selectAudioTrack(id: track.id)
                }
            }
            if model.engine.audioTracks.isEmpty {
                Text("无音轨信息")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, AppSpacing.s)
            }
        }
    }

    private var speedPanel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("播放速度")
                .font(.headline)
                .padding(.horizontal, AppSpacing.s)
                .padding(.bottom, AppSpacing.xs)
            ForEach(PlaybackRates.options, id: \.self) { value in
                panelRowButton(PlaybackRates.label(value), isSelected: abs(model.rate - value) < 0.01) {
                    model.setRate(value)
                }
            }
        }
    }

    private var stylePanel: some View {
        VStack(alignment: .leading, spacing: AppSpacing.m) {
            Text("字幕设置")
                .font(.headline)
                .padding(.horizontal, AppSpacing.s)

            // 示例字幕实时反映字号、颜色、描边与背景的效果
            SubtitleStylePreview(style: model.subtitleStyle)

            // 字号 / 边距 / 描边 / 背景都能在这里直接调，改动实时生效
            SubtitleStyleControls(
                style: Binding(
                    get: { model.subtitleStyle },
                    set: { model.updateStyle($0) }
                )
            )
            .padding(.horizontal, AppSpacing.s)
        }
    }

    /// 面板里的一行按钮：行高 44，可带前导图标；`isSelected` 为 true 时右侧显示强调色实心圆加勾。
    private func panelRowButton(
        _ title: String,
        systemImage: String? = nil,
        isSelected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            HStack(spacing: AppSpacing.m) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.subheadline)
                        .foregroundStyle(isSelected ? AppColors.accent : Color.secondary)
                        .frame(width: 22)
                }
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 0)
                // 当前选中项：实心圆加勾；未选中时占位但不显示，也不参与无障碍
                ZStack {
                    Circle()
                        .fill(AppColors.accent)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.black)
                }
                .frame(width: 18, height: 18)
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(true)
            }
            .font(.subheadline)
            .padding(.horizontal, AppSpacing.s)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func scheduleHide() {
        // 拖动进度条期间不隐藏控制层，避免它在手指下面消失
        guard !isScrubbing else { return }
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation { showControls = false }
        }
    }

}

/// 自定义进度条：点击任意位置直接跳转，拖动时显示目标时间，圆点在拖动时放大；浅色部分是已缓冲的区间。
private struct PlayerProgressBar: View {
    let current: Double
    let duration: Double
    /// 已缓冲的比例
    var buffered: Double = 0
    var onScrubbingChanged: (Bool) -> Void = { _ in }
    let onSeek: (Double) -> Void

    @State private var dragValue: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let total = max(duration, 1)
            let progress = min(max((dragValue ?? current) / total, 0), 1)
            let bufferedProgress = min(max(max(buffered, progress), 0), 1)

            ZStack(alignment: .topLeading) {
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.25))
                        .frame(height: 5)

                    // 已缓冲的区间（内核不提供时没有这一段）
                    if bufferedProgress > progress {
                        Capsule()
                            .fill(.white.opacity(0.35))
                            .frame(width: width * bufferedProgress, height: 5)
                    }

                    Capsule()
                        .fill(.white)
                        .frame(width: width * progress, height: 5)

                    // 平时没有圆点，拖动时才出现并放大；拖动时用强调色，和画面上的白色区分开
                    Circle()
                        .fill(AppColors.accent)
                        .frame(width: 14, height: 14)
                        .opacity(dragValue == nil ? 0 : 1)
                        .scaleEffect(dragValue == nil ? 0.8 : 1.2)
                        .animation(.easeOut(duration: 0.15), value: dragValue == nil)
                        .offset(x: max(0, min(width - 14, width * progress - 7)))
                }
                .frame(maxHeight: .infinity)

                // 拖动中显示将要跳到的时间
                if let dragValue {
                    Text(Self.format(dragValue))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, AppSpacing.s)
                        .padding(.vertical, AppSpacing.xs + 2)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: AppRadius.tag))
                        .offset(x: min(max(width * progress - 28, 0), max(width - 56, 0)), y: -34)
                }
            }
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragValue == nil {
                            onScrubbingChanged(true)
                        }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        dragValue = fraction * total
                    }
                    .onEnded { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        let target = fraction * total
                        dragValue = nil
                        onScrubbingChanged(false)
                        onSeek(target)
                    }
            )
        }
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(Int(current)) / \(Int(duration)) 秒")
    }

    fileprivate static func format(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%02d:%02d", (total % 3600) / 60, total % 60)
    }
}


#Preview {
    NavigationStack {
        PlayerView(
            file: GuangyaFile(id: "1", parentID: "", name: "示例影片.mkv", size: 100, kind: .video)
        )
    }
    .environment(SessionStore())
}
