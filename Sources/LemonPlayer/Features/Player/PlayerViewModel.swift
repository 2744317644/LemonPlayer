import Foundation
import Observation
import AVFAudio
import Photos
import LemonCore
import LemonDownloads
import LemonGuangya
import LemonMedia
import LemonNetwork
import LemonPersistence
import LemonPlayback
import LemonSubtitle

/// 播放页状态：取直链 → 加载内核 → 恢复进度 + 字幕（overlay/libass）→ 进度轮询/上报 → 控制。
@MainActor
@Observable
final class PlayerViewModel {
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    let file: GuangyaFile

    /// 当前内核。MP4 先用 AVPlayer；它加载失败且 VLCKit 可用时自动换成 VLCKit（见 `fallbackToVLCKit`），
    /// 视图层按引擎身份重建渲染视图（`PlayerContent` 里的 `.id`）。
    private(set) var engine: PlaybackEngine

    private(set) var phase: Phase = .loading
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var subtitleCandidates: [SubtitleCandidate] = []
    private(set) var attachedSubtitleName: String?
    private(set) var secondarySubtitleName: String?
    private(set) var subtitleNotice: String?
    private(set) var resumeNotice: String?
    /// 播放器自身的提示（如「已切换到备用播放内核」）。
    private(set) var playbackNotice: String?
    private(set) var subtitleOffsetValue: TimeInterval = 0
    var subtitleStyle: SubtitleStyle = .default
    /// 倍速在剧集之间记住（`PlaybackRateStore`）。
    private(set) var rate: Float = PlaybackRates.default

    /// SRT/VTT 自绘字幕开关（ASS 走内核 libass，不经过这里）
    private(set) var isOverlaySubtitleActive = false
    private(set) var activeSubtitleLines: [String] = []
    /// 自然播放结束（用于剧集自动连播与结束卡片）
    private(set) var didFinish = false
    /// 引擎缓冲中（UI 显示转圈）
    private(set) var isBuffering = false
    /// 已缓冲到的位置占时长的比例（进度条上的浅色部分）
    private(set) var bufferedFraction: Double = 0
    /// 画面铺满（true）或保持比例完整显示（false），双指手势切换
    private(set) var isFillMode = false
    /// 长按临时倍速之前的倍速
    @ObservationIgnored private var rateBeforeBoost: Float?
    /// 用户选过的内嵌音轨 / 内嵌字幕轨：切换内核、断线恢复后要重新应用
    private(set) var selectedAudioTrackID: Int32?
    private(set) var selectedEmbeddedSubtitleID: Int32?
    /// 已经用过 VLCKit 兜底（只兜底一次，避免两个内核之间来回切换）
    private(set) var usedFallbackEngine = false
    /// AVPlayer 加载失败后，已经用新的条目重试过的次数（只重试一次）
    @ObservationIgnored private var avPlayerRetries = 0
    /// 内核最近一次报告的失败原因
    @ObservationIgnored private var engineFailureReason = ""

    /// 锁屏 / 耳机的「下一集 / 上一集」由视图决定（播放器本身不知道播放队列）。
    @ObservationIgnored var onNextEpisode: (() -> Void)?
    @ObservationIgnored var onPreviousEpisode: (() -> Void)?

    @ObservationIgnored private let session: SessionStore
    @ObservationIgnored private let service: GuangyaFileService
    @ObservationIgnored private let http = HTTPClient()
    @ObservationIgnored private let progressStore = PlaybackProgressStore()
    @ObservationIgnored private let subtitlePreferenceStore = SubtitlePreferenceStore()
    @ObservationIgnored private let subtitleStyleStore = SubtitleStyleStore()
    @ObservationIgnored private let rateStore = PlaybackRateStore()
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var kernelRefreshTask: Task<Void, Never>?
    /// seek 后 1.2s 内不用引擎时间覆盖 UI（避免进度条被弹回原位置）
    @ObservationIgnored private var seekGuardUntil: Date?
    @ObservationIgnored private var subtitleFiles: [GuangyaFile] = []
    @ObservationIgnored private var primaryCues: [SubtitleCue] = []
    @ObservationIgnored private var secondaryCues: [SubtitleCue] = []
    @ObservationIgnored private var kernelSubtitleFile: GuangyaFile?
    @ObservationIgnored private var kernelSubtitleText: String?
    @ObservationIgnored private var kernelSubtitleTempURL: URL?
    @ObservationIgnored private var lastRecoveryAt: Date?
    @ObservationIgnored private var mergedOffset: TimeInterval = 0
    @ObservationIgnored private var recoveryAttempts = 0
    @ObservationIgnored private var isRecovering = false
    @ObservationIgnored private var tickCount = 0
    /// 上一次引擎时间，用于判断缓冲是否只是状态噪声（画面其实在走）。
    @ObservationIgnored private var lastObservedEngineTime: TimeInterval = 0
    /// 每次开始/恢复播放递增；旧一代的异步流程在 `stop()` 之后醒来时据此放弃，
    /// 不会在退出播放页后又启动进度循环、改写锁屏信息。
    @ObservationIgnored private var sessionID = 0
    /// 字幕挂载的请求代号：快速连续切换时，只有最后一次请求的结果会生效。
    @ObservationIgnored private var attachGeneration = 0
    /// 用户在这个文件上主动关闭过字幕（写入偏好，下次不再自动匹配）。
    @ObservationIgnored private var userDisabledSubtitle = false
    /// 恢复播放后还有音轨/字幕轨选择没来得及重新应用（内核的轨道列表是异步出来的）。
    @ObservationIgnored private var trackSelectionsPending = false
    @ObservationIgnored private var audioSelectionRestored = false
    @ObservationIgnored private var subtitleSelectionRestored = false
    @ObservationIgnored private var currentSource: PlaybackSource?
    @ObservationIgnored private var isPlayingDownload = false
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private var lastNowPlaying = NowPlayingSnapshot()
    // Swift 6 的 deinit 是 nonisolated，移除观察者要在这里访问 token，需要显式标注
    nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?
    /// UI 测试/截图用：直接播放给定来源，跳过网盘取链与字幕网络请求。
    @ObservationIgnored private let demoSource: PlaybackSource?

    private struct NowPlayingSnapshot: Equatable {
        var title: String = ""
        var duration: TimeInterval = -1
        var position: TimeInterval = -1
        var rate: Float = -1
        var isPlaying = false
    }

    init(file: GuangyaFile, session: SessionStore, demoSource: PlaybackSource? = nil) {
        self.file = file
        self.session = session
        self.service = GuangyaFileService(identity: session.identity)
        self.engine = PlaybackEngineFactory.make(for: file.name)
        self.demoSource = demoSource
    }

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
    }

    // MARK: - 生命周期

    func start() async {
        sessionID += 1
        let generation = sessionID
        phase = .loading
        didFinish = false
        isPlaying = false
        currentTime = 0
        duration = 0

        subtitleStyle = await subtitleStyleStore.load()
        rate = await rateStore.load()
        guard generation == sessionID, !Task.isCancelled else { return }
        configureAudioSession()
        configureRemoteCommands()
        observeInterruptions()

        if let demoSource {
            do {
                try await loadAndPlay(demoSource, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                guard generation == sessionID else { return }
                phase = .failed(message(for: error))
            }
            return
        }

        do {
            let source = try await makeSource()
            try await loadAndPlay(source, generation: generation)
        } catch is CancellationError {
            return
        } catch {
            guard generation == sessionID else { return }
            phase = .failed(message(for: error))
        }
    }

    /// - Parameter deactivatingAudioSession: 切换剧集时传 false：停用音频会话会通知其他 App 恢复播放，
    ///   两集之间会听到别的 App 的声音闪一下。
    func stop(deactivatingAudioSession: Bool = true) {
        sessionID += 1
        progressTask?.cancel()
        progressTask = nil
        kernelRefreshTask?.cancel()
        attachGeneration += 1
        saveProgress(force: true)
        engine.stop()
        NowPlayingController.shared.clear()
        lastNowPlaying = NowPlayingSnapshot()
        if let kernelSubtitleTempURL {
            try? FileManager.default.removeItem(at: kernelSubtitleTempURL)
            self.kernelSubtitleTempURL = nil
        }
        if isPlayingDownload {
            isPlayingDownload = false
            Task { await DownloadManager.shared.playbackFinished(fileID: file.id) }
        }
        if deactivatingAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func retry() async {
        recoveryAttempts = 0
        await start()
    }

    // MARK: - 加载

    /// 优先播已下载的文件（离线可用），否则取直链。
    private func makeSource() async throws -> PlaybackSource {
        if let localURL = await DownloadManager.shared.localURL(for: file.id) {
            isPlayingDownload = true
            // 容量清理不会删除正在播放的文件，并记录「最近播放」
            await DownloadManager.shared.playbackStarted(fileID: file.id)
            return PlaybackSource(url: localURL, headers: [:], title: file.name)
        }
        let link = try await session.authorized { token in
            try await service.playbackURL(fileID: file.id, accessToken: token)
        }
        return PlaybackSource(url: link.url, headers: link.headers, title: file.name)
    }

    private func loadAndPlay(_ source: PlaybackSource, generation: Int) async throws {
        try checkActive(generation)
        var loaded = try await load(source, generation: generation)

        if !loaded, engine is AVPlayerEngine, !usedFallbackEngine {
            // AVPlayer 打不开：先用新的地址和条目再试一次——网络抖动、直链过期都会走到这里，
            // 而换成 VLCKit 就没有画中画和 AirPlay 了
            avPlayerRetries += 1
            loaded = try await retryWithFreshSource(generation: generation)
        }
        if !loaded {
            // 仍然失败（编码不支持等）：换 VLCKit 再试一次，而不是反复重试同一个内核
            if await fallbackToVLCKit(generation: generation) {
                return
            }
            throw PlaybackError.engine(engineFailureReason)
        }
        beginPlayback(generation: generation)
    }

    /// 加载并等待内核给出「可播放」或「失败」。返回 false 表示内核报告失败。
    @discardableResult
    private func load(_ source: PlaybackSource, generation: Int) async throws -> Bool {
        currentSource = source
        try checkActive(generation)
        try await engine.load(source)
        try checkActive(generation)
        await settleEngine(generation)
        try checkActive(generation)
        if case .failed(let reason) = engine.state {
            engineFailureReason = reason
            return false
        }
        return true
    }

    /// 重新获取直链并重新加载（保留当前内核）。取消时抛出，其余失败返回 false。
    private func retryWithFreshSource(generation: Int) async throws -> Bool {
        do {
            let fresh = try await makeSource()
            return try await load(fresh, generation: generation)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            engineFailureReason = message(for: error)
            return false
        }
    }

    /// 刚 load 完内核还在打开媒体：最多等 6 秒，直到它报告「可播放」或「失败」。
    /// 这样 AVPlayer 加载失败能在显示播放界面之前就被发现并切换内核。
    private func settleEngine(_ generation: Int) async {
        var waited = 0.0
        while engine.state == .preparing || engine.state == .idle, waited < 6 {
            try? await Task.sleep(for: .milliseconds(200))
            waited += 0.2
            guard generation == sessionID else { return }
        }
    }

    private func beginPlayback(generation: Int) {
        engine.rate = rate
        phase = .ready
        isPlaying = true
        startProgressLoop(generation: generation)
        // 续播与字幕挂载并行：字幕挂载要等网络，不该让开头的字幕等它完成才出现
        Task { [weak self] in
            guard let self else { return }
            async let subtitles: Void = self.autoAttachSubtitle()
            await self.applyResumePosition()
            await subtitles
        }
    }

    private func checkActive(_ generation: Int) throws {
        try Task.checkCancellation()
        guard generation == sessionID else { throw CancellationError() }
    }

    /// AVPlayer 加载失败且 VLCKit 可用：换内核重新加载一次。
    private func fallbackToVLCKit(generation: Int) async -> Bool {
        guard engine is AVPlayerEngine, !usedFallbackEngine, PlaybackEngineFactory.isVLCKitAvailable else {
            return false
        }
        usedFallbackEngine = true
        let position = currentTime
        engine.stop()
        engine = PlaybackEngineFactory.makeVLCKit()
        do {
            // 直链可能已经过期：重新获取
            let source = try await makeSource()
            guard try await load(source, generation: generation) else {
                return false
            }
            engine.rate = rate
            engine.setFillMode(isFillMode)
            playbackNotice = "已切换到备用播放内核"
            scheduleNoticeClear()
            if position > 1 {
                await waitUntilPlayable()
                await engine.seek(to: position)
                currentTime = position
            }
            beginPlayback(generation: generation)
            return true
        } catch is CancellationError {
            return true
        } catch {
            return false
        }
    }

    // MARK: - 控制

    func togglePlay() {
        // 以本地 isPlaying 为准：VLCKit 在缓冲/seek 时状态会短暂变化，
        // 不能依赖 engine.state == .playing 判断当前是否在播放。
        if isPlaying {
            engine.pause()
            isPlaying = false
        } else {
            engine.play()
            isPlaying = true
        }
        updateNowPlaying()
    }

    /// App 退到后台：暂停并落盘进度（如需后台音频可后续加开关）。
    func pauseForBackground() {
        guard isPlaying else { return }
        engine.pause()
        isPlaying = false
        saveProgress(force: true)
        updateNowPlaying()
    }

    func seek(to value: Double) {
        seekGuardUntil = Date().addingTimeInterval(1.2)
        // 先更新 UI，再让引擎跳转（进度条点击/拖动立即反馈）
        currentTime = value
        refreshOverlayLines()
        updateNowPlaying()
        Task { [weak self] in
            guard let self else { return }
            self.lastObservedEngineTime = value
            await self.engine.seekSafe(to: value)
            // seek 精度校验：偏差过大时记日志（VLC 在缓冲/关键帧附近可能跳不准）
            if self.duration > 0, abs(self.engine.currentTime - value) > 3 {
                await DiagnosticsCenter.shared.log(
                    .warning,
                    "player",
                    "\(self.file.name) seek 偏差：目标 \(Int(value))s，实际 \(Int(self.engine.currentTime))s"
                )
            }
            self.saveProgress(force: false)
        }
    }

    /// 结束卡片上的「重新播放」。
    func replay() {
        Task { @MainActor in
            await engine.seek(to: 0)
            currentTime = 0
            didFinish = false
            if !isPlaying {
                togglePlay()
            }
        }
    }

    func setRate(_ newRate: Float) {
        applyRate(newRate)
        // 非结构化 Task：按钮所在的 Task 结束后仍要写盘
        Task { await rateStore.save(newRate) }
    }

    private func applyRate(_ newRate: Float) {
        rate = newRate
        engine.rate = newRate
        updateNowPlaying()
    }

    /// 长按临时 2 倍速：按住期间生效，不写入记忆。
    func beginRateBoost() {
        guard rateBeforeBoost == nil else { return }
        rateBeforeBoost = rate
        applyRate(min(rate * 2, PlaybackRates.options.last ?? 3))
    }

    /// 松开后恢复原来的倍速。
    func endRateBoost() {
        guard let previous = rateBeforeBoost else { return }
        rateBeforeBoost = nil
        applyRate(previous)
    }

    /// 截取当前画面并保存到系统相册。
    func saveSnapshot() async {
        guard let data = await engine.takeSnapshot() else {
            resumeNotice = "截图失败，当前播放内核不支持截图"
            scheduleNoticeClear()
            return
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            resumeNotice = "没有相册权限，截图未保存"
            scheduleNoticeClear()
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
            resumeNotice = "截图已保存到相册"
        } catch {
            resumeNotice = "截图保存失败：\(error.localizedDescription)"
        }
        scheduleNoticeClear()
    }

    /// 切换画面比例：铺满 / 保持比例。
    func toggleFillMode() {
        isFillMode.toggle()
        engine.setFillMode(isFillMode)
    }

    // MARK: - 断点续播

    private func applyResumePosition() async {
        guard let saved = await progressStore.progress(for: file.id) else { return }
        // 已经看完的从头播放（自然播完后记录仍保留，靠 isFinished 判断）
        guard saved.position > 5, !saved.isFinished else { return }
        if saved.duration > 0, saved.position > saved.duration - 15 { return }
        await waitUntilPlayable()
        await engine.seek(to: saved.position)
        currentTime = saved.position
        resumeNotice = "已跳转到上次位置 \(Self.format(saved.position))"
        scheduleNoticeClear()
    }

    /// 刚 load 完内核可能还在打开媒体，此时 seek 会被丢弃；最多等 3 秒进入可播放状态。
    private func waitUntilPlayable() async {
        var waited = 0.0
        while !engine.state.isActive, waited < 3 {
            try? await Task.sleep(for: .milliseconds(200))
            waited += 0.2
        }
    }

    /// 提示 4 秒后自动消失（避免每次点屏幕都看到「已跳转到上次位置」）。
    private func scheduleNoticeClear() {
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.resumeNotice = nil
            self?.playbackNotice = nil
        }
    }

    private func saveProgress(force: Bool) {
        guard phase == .ready, currentTime > 0 else { return }
        let snapshot = PlaybackProgress(
            fileID: file.id,
            position: currentTime,
            duration: duration,
            fileName: file.name,
            parentID: file.parentID
        )
        Task { [progressStore] in
            await progressStore.save(snapshot, force: force)
        }
    }

    // MARK: - 错误恢复（直链过期 / 网络中断）

    private func handleEngineFailure(generation: Int) async {
        if engine is AVPlayerEngine, !usedFallbackEngine {
            if avPlayerRetries < 1 {
                // 播放中途失败多半是网络抖动：先用新的条目重试一次，保住画中画 / AirPlay
                avPlayerRetries += 1
                await recoverPlayback()
                if case .ready = phase {
                    return
                }
            }
            if await fallbackToVLCKit(generation: generation) {
                return // 已换内核并启动了新的进度循环
            }
        }
        await recoverPlayback()
    }

    private func recoverPlayback() async {
        // 距上次恢复超过 60 秒就重新计数：避免长时间播放中偶发几次中断后再也无法恢复
        if let last = lastRecoveryAt, Date().timeIntervalSince(last) > 60 {
            recoveryAttempts = 0
        }
        guard !isRecovering, recoveryAttempts < 2 else {
            phase = .failed("播放多次中断，请检查网络后重试")
            return
        }
        isRecovering = true
        recoveryAttempts += 1
        lastRecoveryAt = Date()
        let position = currentTime
        defer { isRecovering = false }
        do {
            let source = try await makeSource()
            try await engine.load(source)
            await waitUntilPlayable()
            await engine.seek(to: position)
            currentTime = position
            // 重新加载会重置倍速与轨道选择：都要恢复，否则字幕/音轨会在恢复后丢失
            engine.rate = rate
            markTrackSelectionsForRestore()
            if kernelSubtitleFile != nil {
                await applyKernelSubtitle()
            }
            phase = .ready
            isPlaying = true
            resumeNotice = "播放地址已刷新"
            scheduleNoticeClear()
        } catch {
            phase = .failed("播放恢复失败：\(message(for: error))")
        }
    }

    private func markTrackSelectionsForRestore() {
        guard selectedAudioTrackID != nil || selectedEmbeddedSubtitleID != nil else { return }
        trackSelectionsPending = true
        audioSelectionRestored = selectedAudioTrackID == nil
        subtitleSelectionRestored = selectedEmbeddedSubtitleID == nil
    }

    /// 内核的轨道列表是异步出来的：恢复播放后的几秒内反复尝试，直到重新选中用户选过的轨道。
    private func applyPendingTrackSelections() {
        guard trackSelectionsPending else { return }
        if let id = selectedAudioTrackID, engine.audioTracks.contains(where: { $0.id == id }) {
            engine.selectAudioTrack(id: id)
            audioSelectionRestored = true
        }
        if let id = selectedEmbeddedSubtitleID, engine.subtitleTracks.contains(where: { $0.id == id }) {
            engine.selectSubtitleTrack(id: id)
            // 字幕按钮的开关状态依据这个名字；轨道列表出来之前它是空的
            attachedSubtitleName = engine.subtitleTracks.first { $0.id == id }?.name
            subtitleSelectionRestored = true
        }
        if audioSelectionRestored, subtitleSelectionRestored {
            trackSelectionsPending = false
        }
    }

    // MARK: - 音轨 / 内嵌字幕轨

    func selectAudioTrack(id: Int32) {
        engine.selectAudioTrack(id: id)
        selectedAudioTrackID = id
    }

    /// 选择内核里的字幕轨（MKV 内封字幕、AVPlayer 的字幕轨）；传 nil 表示不使用内嵌字幕。
    func selectEmbeddedSubtitle(id: Int32?) {
        attachGeneration += 1
        engine.selectSubtitleTrack(id: id)
        selectedEmbeddedSubtitleID = id
        // 外挂/自绘字幕全部让位给内嵌字幕
        isOverlaySubtitleActive = false
        primaryCues = []
        kernelSubtitleFile = nil
        kernelSubtitleText = nil
        if id == nil {
            attachedSubtitleName = nil
            userDisabledSubtitle = true
        } else {
            attachedSubtitleName = engine.subtitleTracks.first { $0.id == id }?.name
            userDisabledSubtitle = false
        }
        refreshOverlayLines()
        Task { await persistPreference() }
    }

    // MARK: - 字幕字体

    /// 导入 ASS 自定义字体（写入字体库，VLCKit 下次 load 生效）。
    func importSubtitleFonts(_ urls: [URL]) {
        var imported = 0
        for url in urls {
            if SubtitleFontStore.importFont(from: url) != nil {
                imported += 1
            }
        }
        if imported > 0 {
            subtitleNotice = "已导入 \(imported) 个字体，重新播放后生效"
        } else {
            subtitleNotice = "字体导入失败（请选择 ttf/otf 文件）"
        }
    }

    // MARK: - 画中画 / AirPlay（仅 AVPlayer 内核）

    var isAVPlayerEngine: Bool { engine is AVPlayerEngine }

    var isPiPAvailable: Bool { (engine as? AVPlayerEngine)?.isPiPAvailable ?? false }

    var isPiPActive: Bool { (engine as? AVPlayerEngine)?.isPiPActive ?? false }

    func togglePiP() {
        (engine as? AVPlayerEngine)?.togglePiP()
    }

    // MARK: - 字幕

    /// 同目录下的全部字幕文件（翻页取完；超过 200 个文件的目录不再只看第一页）。
    private func listSubtitleFiles() async throws -> [GuangyaFile] {
        let pageSize = 200
        var result: [GuangyaFile] = []
        for page in 0..<5 {
            let list = try await session.authorized { token in
                try await service.listFiles(
                    parentID: file.parentID,
                    page: page,
                    pageSize: pageSize,
                    orderBy: 3,
                    sortType: 0,
                    accessToken: token
                )
            }
            result += list.items.filter { SubtitleMatcher.isSubtitleFile($0.name) }
            if list.items.count < pageSize { break }
        }
        return result
    }

    func autoAttachSubtitle() async {
        guard file.isPlayable else { return }
        let generation = attachGeneration
        do {
            let subtitleFiles = try await listSubtitleFiles()
            guard generation == attachGeneration else { return }
            self.subtitleFiles = subtitleFiles
            let candidates = SubtitleMatcher.candidates(
                videoName: file.name,
                subtitleNames: subtitleFiles.map(\.name)
            )
            subtitleCandidates = candidates

            // 优先恢复该文件记住的字幕选择与偏移
            if let preference = await subtitlePreferenceStore.preference(for: file.id) {
                guard generation == attachGeneration else { return }
                mergedOffset = preference.offset
                subtitleOffsetValue = preference.offset
                // 用户在这个文件上关闭过字幕：不要每次播放又自动挂回来
                if preference.shouldSkipAutoMatch {
                    userDisabledSubtitle = true
                    return
                }
                // 上次选的是内嵌字幕轨：内核报出轨道列表后再选中它（见 applyPendingTrackSelections），
                // 不再重新自动匹配外挂字幕
                if preference.primaryFileName == nil, let trackID = preference.embeddedSubtitleID {
                    selectedEmbeddedSubtitleID = trackID
                    userDisabledSubtitle = false
                    trackSelectionsPending = true
                    audioSelectionRestored = true
                    subtitleSelectionRestored = false
                    return
                }
                if let name = preference.primaryFileName,
                   let matched = subtitleFiles.first(where: { $0.name == name }) {
                    await attach(matched, asSecondary: false)
                    if let secondaryName = preference.secondaryFileName,
                       let secondaryMatched = subtitleFiles.first(where: { $0.name == secondaryName }) {
                        await attach(secondaryMatched, asSecondary: true)
                    }
                    return
                }
            }

            if let best = candidates.first,
               let matched = subtitleFiles.first(where: { $0.name == best.fileName }) {
                await attach(matched, asSecondary: false)
            }
        } catch is CancellationError {
            return
        } catch {
            Task {
                await DiagnosticsCenter.shared.log(
                    .warning,
                    "subtitle",
                    "\(self.file.name) 字幕匹配失败：\(LemonError.wrap(error).diagnosticDescription)"
                )
            }
            subtitleNotice = "字幕匹配失败（不影响播放）"
        }
    }

    func attachCandidate(_ candidate: SubtitleCandidate) async {
        guard let matched = subtitleFiles.first(where: { $0.name == candidate.fileName }) else {
            subtitleNotice = "字幕文件不在当前目录"
            return
        }
        await attach(matched, asSecondary: false)
    }

    func attachSecondary(_ candidate: SubtitleCandidate) async {
        guard let matched = subtitleFiles.first(where: { $0.name == candidate.fileName }) else {
            subtitleNotice = "字幕文件不在当前目录"
            return
        }
        await attach(matched, asSecondary: true)
    }

    /// 下载字幕 → 识别编码 → SRT/VTT 走自绘 overlay，ASS 走内核 libass。
    /// 每次调用领取一个请求代号：网络请求返回时若已有更新的请求，本次结果直接丢弃。
    func attach(_ subtitleFile: GuangyaFile, asSecondary: Bool) async {
        attachGeneration += 1
        let generation = attachGeneration
        do {
            let link = try await session.authorized { token in
                try await service.playbackURL(fileID: subtitleFile.id, accessToken: token)
            }
            guard generation == attachGeneration else { return }

            // CDN 对 Accept/Referer 敏感：先按 */* + Range 请求，失败再退普通 GET
            var headers = link.headers
            headers["Accept"] = "*/*"
            headers["Range"] = "bytes=0-"
            var response = try await http.send(HTTPRequest(url: link.url, headers: headers))
            if !response.isSuccess {
                headers.removeValue(forKey: "Range")
                response = try await http.send(HTTPRequest(url: link.url, headers: headers))
            }
            guard generation == attachGeneration else { return }
            guard response.isSuccess else {
                let status = response.statusCode
                subtitleNotice = "字幕下载失败（HTTP \(status)）"
                Task {
                    await DiagnosticsCenter.shared.log(
                        .error,
                        "subtitle",
                        "\(subtitleFile.name) 下载失败 HTTP \(status) host=\(link.url.host ?? "?")"
                    )
                }
                return
            }

            let decoded = SubtitleTextDecoder.decode(response.data)
            let format = SubtitleParser.detectFormat(fileExtension: subtitleFile.ext, text: decoded.text)

            if !asSecondary, format == .ass, engine.supportsNativeASS {
                // ASS：内核 libass 渲染（完整特效）
                kernelSubtitleFile = subtitleFile
                kernelSubtitleText = decoded.text
                isOverlaySubtitleActive = false
                primaryCues = []
                secondaryCues = []
                secondarySubtitleName = nil
                selectedEmbeddedSubtitleID = nil
                subtitleNotice = nil
                userDisabledSubtitle = false
                await applyKernelSubtitle()
            } else {
                // SRT/VTT（或作为副字幕的 ASS）：自绘 overlay，样式可控
                let cues = SubtitleParser.parseCues(text: decoded.text, format: format)
                if asSecondary {
                    secondaryCues = cues
                    secondarySubtitleName = subtitleFile.name
                } else {
                    primaryCues = cues
                    attachedSubtitleName = subtitleFile.name
                    isOverlaySubtitleActive = true
                    kernelSubtitleFile = nil
                    kernelSubtitleText = nil
                    selectedEmbeddedSubtitleID = nil
                    userDisabledSubtitle = false
                    engine.selectSubtitleTrack(id: nil)
                }
                refreshOverlayLines()
                subtitleNotice = nil
            }
            await persistPreference()
        } catch is CancellationError {
            return
        } catch {
            guard generation == attachGeneration else { return }
            let lemon = LemonError.wrap(error)
            Task {
                await DiagnosticsCenter.shared.log(
                    .error,
                    "subtitle",
                    "\(subtitleFile.name) 字幕加载失败：\(lemon.diagnosticDescription)"
                )
            }
            subtitleNotice = "字幕加载失败：\(lemon.errorDescription ?? lemon.diagnosticDescription)"
        }
    }

    func adjustSubtitleOffset(_ delta: TimeInterval) async {
        mergedOffset = ((mergedOffset + delta) * 10).rounded() / 10
        subtitleOffsetValue = mergedOffset
        if isOverlaySubtitleActive {
            refreshOverlayLines()
        } else {
            // 内核字幕要重新挂载才能生效：连续调整只在停手后挂一次，不会每点一下就多出一条字幕轨
            scheduleKernelSubtitleRefresh()
        }
        await persistPreference()
    }

    func resetSubtitleOffset() async {
        mergedOffset = 0
        subtitleOffsetValue = 0
        if isOverlaySubtitleActive {
            refreshOverlayLines()
        } else {
            scheduleKernelSubtitleRefresh()
        }
        await persistPreference()
    }

    func disableSubtitles() {
        attachGeneration += 1
        engine.selectSubtitleTrack(id: nil)
        selectedEmbeddedSubtitleID = nil
        isOverlaySubtitleActive = false
        primaryCues = []
        secondaryCues = []
        attachedSubtitleName = nil
        secondarySubtitleName = nil
        activeSubtitleLines = []
        kernelSubtitleFile = nil
        kernelSubtitleText = nil
        userDisabledSubtitle = true
        Task { await persistPreference() }
    }

    func updateStyle(_ style: SubtitleStyle) {
        subtitleStyle = style
        Task { [subtitleStyleStore] in
            await subtitleStyleStore.save(style)
        }
    }

    func refreshOverlayLines() {
        // 主字幕是 ASS（内核渲染）时，副字幕仍然走 overlay
        guard isOverlaySubtitleActive || !secondaryCues.isEmpty else {
            activeSubtitleLines = []
            return
        }
        let time = currentTime - mergedOffset
        var lines = isOverlaySubtitleActive ? SubtitleTimeline.activeTexts(in: primaryCues, at: time) : []
        if !secondaryCues.isEmpty {
            lines += SubtitleTimeline.activeTexts(in: secondaryCues, at: time)
        }
        activeSubtitleLines = lines
    }

    private func scheduleKernelSubtitleRefresh() {
        kernelRefreshTask?.cancel()
        kernelRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            await self.applyKernelSubtitle()
        }
    }

    private func applyKernelSubtitle() async {
        guard let subtitleFile = kernelSubtitleFile, let rawText = kernelSubtitleText else { return }
        do {
            let shifted = ASSSubtitleShifter.shift(rawText, after: mergedOffset)
            let tempURL = try writeTemporarySubtitle(text: shifted, fileName: subtitleFile.name)
            let previous = kernelSubtitleTempURL
            kernelSubtitleTempURL = tempURL
            // 先取消选中旧的外部字幕，再挂上偏移后的新文件
            engine.removeExternalSubtitles()
            try await engine.addExternalSubtitle(url: tempURL, encoding: .utf8)
            attachedSubtitleName = subtitleFile.name
            activeSubtitleLines = []
            // 旧文件只保留到新字幕挂载成功，避免临时文件越积越多
            if let previous {
                try? FileManager.default.removeItem(at: previous)
            }
        } catch {
            let lemon = LemonError.wrap(error)
            Task {
                await DiagnosticsCenter.shared.log(
                    .error,
                    "subtitle",
                    "\(subtitleFile.name) 字幕加载失败：\(lemon.diagnosticDescription)"
                )
            }
            subtitleNotice = "字幕加载失败：\(lemon.errorDescription ?? lemon.diagnosticDescription)"
        }
    }

    private func persistPreference() async {
        let preference = SubtitlePreference(
            primaryFileName: assignedPrimaryName,
            secondaryFileName: secondarySubtitleName,
            offset: mergedOffset,
            subtitlesDisabled: userDisabledSubtitle,
            embeddedSubtitleID: assignedPrimaryName == nil ? selectedEmbeddedSubtitleID : nil
        )
        await subtitlePreferenceStore.save(preference, for: file.id)
    }

    private var assignedPrimaryName: String? {
        if isOverlaySubtitleActive { return attachedSubtitleName }
        return kernelSubtitleFile?.name
    }

    private func writeTemporarySubtitle(text: String, fileName: String) throws -> URL {
        let ext = fileName.split(separator: ".").last.map(String.init) ?? "srt"
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LemonPlayerSubtitles", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - 音频会话 / 远程控制 / 中断

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            // 不阻塞播放
        }
    }

    private func configureRemoteCommands() {
        let controller = NowPlayingController.shared
        controller.onPlay = { [weak self] in self?.togglePlay() }
        // 缓冲期间引擎状态不是「播放中」，以播放器自己的 isPlaying 为准，锁屏暂停才不会失效
        controller.onPause = { [weak self] in
            guard let self, self.isPlaying else { return }
            self.togglePlay()
        }
        controller.onSeek = { [weak self] time in self?.seek(to: time) }
        controller.onSkip = { [weak self] delta in
            guard let self else { return }
            self.seek(to: min(max(self.currentTime + delta, 0), max(self.duration, self.currentTime)))
        }
        controller.onNextTrack = { [weak self] in
            guard let self, let next = self.onNextEpisode else { return false }
            next()
            return true
        }
        controller.onPreviousTrack = { [weak self] in
            guard let self, let previous = self.onPreviousEpisode else { return false }
            previous()
            return true
        }
        controller.configure()
    }

    /// 来电、Siri 等音频中断：开始时暂停，结束且系统允许时恢复播放。
    private func observeInterruptions() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Notification 不是 Sendable：先在回调里取出需要的值，再切回主线程处理
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in self?.handleInterruption(type: type, options: options) }
        }
    }

    private func handleInterruption(type: UInt?, options: UInt?) {
        guard let rawType = type, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            resumeAfterInterruption = isPlaying
            pauseForBackground()
        case .ended:
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options ?? 0).contains(.shouldResume)
            if resumeAfterInterruption, shouldResume, !isPlaying {
                togglePlay()
            }
            resumeAfterInterruption = false
        @unknown default:
            break
        }
    }

    // MARK: - 进度轮询

    var formattedPosition: String { Self.format(currentTime) }
    var formattedDuration: String { Self.format(duration) }

    private func startProgressLoop(generation: Int) {
        progressTask?.cancel()
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(300))
                } catch {
                    break
                }
                guard let self, generation == self.sessionID else { return }
                self.tick()
                if case .failed = self.engine.state, !self.isRecovering {
                    await self.handleEngineFailure(generation: generation)
                }
            }
        }
    }

    private func tick() {
        if let guardUntil = seekGuardUntil, Date() > guardUntil {
            seekGuardUntil = nil
        }
        let engineTime = engine.currentTime
        let progressed = engineTime > lastObservedEngineTime + 0.05
        lastObservedEngineTime = engineTime
        if seekGuardUntil == nil {
            currentTime = engineTime
        }
        if duration == 0 {
            duration = engine.duration
        }
        bufferedFraction = duration > 0 ? min(engine.bufferedDuration / duration, 1) : 0
        switch engine.state {
        case .playing:
            isPlaying = true
            isBuffering = false
        case .paused, .ended:
            isPlaying = false
            isBuffering = false
        case .buffering:
            // 时间还在推进说明画面正常，不显示“无限转圈”
            isBuffering = !progressed
        default:
            break // 准备中保持原状态
        }
        refreshOverlayLines()
        applyPendingTrackSelections()

        if engine.state == .ended {
            // 进度记录保留：位置已接近结尾，`isFinished` 为真，「继续观看」会过滤掉它，
            // 详情页据此显示「已看」。不删除的原因是退出播放页时还会保存一次进度，删了又会被写回来。
            didFinish = true
        } else if engine.state == .playing {
            didFinish = false
        }

        updateNowPlaying()

        tickCount += 1
        if tickCount % 16 == 0 {
            saveProgress(force: false)
        }
    }

    /// 锁屏信息只在标题、时长、倍速、播放状态变化或跳转时更新；
    /// 剩余时间由系统按倍速自行推算，进度每 30 秒对齐一次即可。
    private func updateNowPlaying() {
        let position = currentTime
        let snapshot = NowPlayingSnapshot(
            title: file.name,
            duration: duration,
            position: position,
            rate: rate,
            isPlaying: isPlaying
        )
        let stateChanged = snapshot.title != lastNowPlaying.title
            || snapshot.duration != lastNowPlaying.duration
            || snapshot.rate != lastNowPlaying.rate
            || snapshot.isPlaying != lastNowPlaying.isPlaying
        let drifted = abs(snapshot.position - lastNowPlaying.position) > 30
        guard stateChanged || drifted else { return }
        lastNowPlaying = snapshot
        NowPlayingController.shared.update(
            title: snapshot.title,
            duration: snapshot.duration,
            position: snapshot.position,
            rate: snapshot.rate,
            isPlaying: snapshot.isPlaying
        )
    }

    private func message(for error: Error) -> String {
        let text: String
        if let error = error as? GuangyaError {
            text = error.localizedDescription
        } else if let error = error as? PlaybackError {
            text = error.localizedDescription
        } else {
            text = error.localizedDescription
        }
        Task { await DiagnosticsCenter.shared.log(.error, "player", "\(file.name): \(text)") }
        return text
    }

    private static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}
