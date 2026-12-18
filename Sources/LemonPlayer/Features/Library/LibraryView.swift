import SwiftUI
import LemonGuangya
import LemonMedia
import LemonPersistence

struct LibraryView: View {
    // 模型由 Tab 栏创建并放进环境：扫描状态要同时显示在 Tab 角标上
    @Environment(LibraryViewModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @State private var showHidden = false
    /// 继续观看卡片的尺寸：宽屏下放大一些
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var matchingSeries: LibrarySeries?
    @State private var showClearCacheConfirm = false
    @State private var playingQueue: PlaybackQueue?
    @State private var toast: Toast?
    /// 海报 → 详情页的缩放转场
    @Namespace private var posterTransition

    var body: some View {
        content
            .navigationTitle("媒体库")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.scan() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(model.phase == .scanning)
                }
                // 「全部番剧」的排序方式
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(LibraryViewModel.LibrarySort.allCases) { option in
                            Button {
                                model.setSort(option)
                            } label: {
                                if option == model.sort {
                                    Label(option.title, systemImage: "checkmark")
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("排序")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            Task { await model.scan() }
                        } label: {
                            Label("重新扫描", systemImage: "arrow.clockwise")
                        }
                        Button {
                            showHidden = true
                        } label: {
                            Label("已隐藏的番剧（\(model.hiddenSeries.count)）", systemImage: "eye.slash")
                        }
                        Button(role: .destructive) {
                            showClearCacheConfirm = true
                        } label: {
                            Label("清除媒体库缓存", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .disabled(model.phase == .scanning)
                }
            }
            .sheet(isPresented: $showHidden) {
                HiddenSeriesListView()
            }
            .sheet(item: $matchingSeries) { series in
                SeriesMatchPickerView(series: series)
            }
            // 「清除缓存」会抹掉扫描结果和匹配缓存：先确认，并让用户选择是否连同手动纠正一起清除
            .confirmationDialog("清除媒体库缓存？", isPresented: $showClearCacheConfirm, titleVisibility: .visible) {
                Button("清除（保留纠正匹配的结果）", role: .destructive) {
                    Task { await model.clearAllCaches(keepingOverrides: true) }
                }
                Button("连同纠正匹配的结果一起清除", role: .destructive) {
                    Task { await model.clearAllCaches(keepingOverrides: false) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("海报墙会被清空，下次需要重新扫描。「纠正匹配」是你手动指定的结果，默认会保留。")
            }
            .onAppear {
                Task { await model.loadRecent() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .scanning where model.series.isEmpty:
            // 第一次扫描：还没有内容，显示整页进度
            VStack(spacing: 12) {
                if let progress = model.scanProgress, progress.total > 0 {
                    ProgressView(value: Double(progress.done), total: Double(progress.total))
                        .frame(maxWidth: 240)
                } else {
                    ProgressView()
                }
                Text(model.statusMessage ?? "扫描中…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    // 「匹配中 3/12」这类数字一直在变：等宽才不会左右抖动
                    .monospacedDigit()
                Button("取消扫描", role: .cancel) {
                    model.cancelScan()
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message) where model.series.isEmpty:
            ContentUnavailableView {
                Label("扫描失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("重试") {
                    Task { await model.scan() }
                }
            }

        case .idle, .loaded, .scanning, .failed:
            // 已有海报墙：重新扫描、刷新失败都不替换整页，只在顶部显示进度或错误
            // 顶部横幅用 safeAreaInset：不遮挡海报墙的内容
            libraryContent
                .safeAreaInset(edge: .top) {
                    if model.phase == .scanning || model.scanError != nil {
                        scanBanner
                    }
                }
        }
    }

    /// 已有内容时的扫描状态条：细进度条 + 取消；失败时显示原因 + 重试。
    @ViewBuilder
    private var scanBanner: some View {
        VStack(spacing: 6) {
            if model.phase == .scanning {
                if let progress = model.scanProgress, progress.total > 0 {
                    ProgressView(value: Double(progress.done), total: Double(progress.total))
                        .frame(maxWidth: 240)
                } else {
                    ProgressView()
                }
                HStack(spacing: 12) {
                    Text(model.statusMessage ?? "扫描中…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Button("取消", role: .cancel) {
                        model.cancelScan()
                    }
                    .font(.footnote)
                }
            } else if let error = model.scanError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                Button("重试") {
                    Task { await model.scan() }
                }
                .font(.footnote)
                if model.canApplyPartialScan {
                    // 个别目录一直失败时，用户仍然可以用这次拿到的结果更新媒体库
                    Button("仍要更新（使用不完整的结果）") {
                        Task { await model.applyPartialScan() }
                    }
                    .font(.footnote)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var libraryContent: some View {
        ScrollView {
            if !model.recent.isEmpty {
                continueWatchingSection
            }

            if model.series.isEmpty {
                VStack(spacing: AppSpacing.l) {
                    ContentUnavailableView {
                        Label("还没有媒体库", systemImage: "rectangle.stack.badge.play")
                    } description: {
                        Text("扫描光鸭云盘中的视频，按 Bangumi 自动匹配番剧海报与剧集。")
                    }
                    Button("扫描网盘") {
                        Task { await model.scan() }
                    }
                    .buttonStyle(.lemonProminent)
                }
                .padding(.top, AppSpacing.xl)
            } else {
                pageHeader(
                    "全部番剧 · \(model.series.count)",
                    caption: model.lastScanAt.map { "上次扫描 " + $0.formatted(.relative(presentation: .named)) }
                )

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 108), spacing: AppSpacing.m, alignment: .top)],
                    // 行距比列距略大就够了：一屏能多露出半行，看得出可以往下滚动
                    spacing: AppSpacing.l
                ) {
                    ForEach(model.sortedSeries) { series in
                        NavigationLink {
                            SeriesDetailView(series: series)
                                .environment(model)
                                .navigationTransition(.zoom(sourceID: series.id, in: posterTransition))
                        } label: {
                            posterCard(series, model: model)
                        }
                        .buttonStyle(PressScaleButtonStyle())
                        .matchedTransitionSource(id: series.id, in: posterTransition)
                        .contextMenu {
                            Button {
                                matchingSeries = series
                            } label: {
                                Label("纠正匹配", systemImage: "magnifyingglass")
                            }
                            Button {
                                navigator.openFolder(series: series)
                            } label: {
                                Label("在网盘中查看", systemImage: "folder")
                            }
                            Button(role: .destructive) {
                                model.hide(series)
                            } label: {
                                Label("从媒体库隐藏", systemImage: "eye.slash")
                            }
                        }
                    }
                }
                .padding(.horizontal, AppSpacing.l)
                .padding(.top, AppSpacing.xs)
                .padding(.bottom, AppSpacing.xl)
                // 第一次扫描完成、海报墙出现时淡入，而不是硬切
                .transition(.opacity.combined(with: .scale(0.98)))
            }
        }
        .animation(.easeOut(duration: 0.25), value: model.series.isEmpty)
        .refreshable { await model.scan() }
        .playerPresentation(queue: $playingQueue)
        .toast($toast)
        // 「从媒体库隐藏」后的撤销提示：误触不必去「已隐藏的番剧」里找回来
        .onChange(of: model.lastHiddenSeries?.id) { _, _ in
            guard let hidden = model.lastHiddenSeries else { return }
            toast = Toast(message: "已隐藏「\(hidden.title)」", actionTitle: "撤销") {
                model.undoHide()
            }
        }
        .onChange(of: toast) { _, value in
            // 提示消失后清掉记录，再次隐藏同一部番剧时还能弹出提示
            if value == nil {
                model.dismissHideNotice()
            }
        }
    }

    /// 页面里的节标题，带统一的左右与顶部留白。
    private func pageHeader(_ title: String, caption: String? = nil) -> some View {
        SectionHeader(title: title, caption: caption)
            .padding(.horizontal, AppSpacing.l)
            .padding(.top, AppSpacing.s)
    }

    // MARK: - 继续观看

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.m) {
            pageHeader("继续观看")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.m) {
                    ForEach(model.recent.filter { $0.fileName != nil }, id: \.fileID) { progress in
                        Button {
                            playingQueue = continueWatchingQueue(for: progress, model: model)
                        } label: {
                            continueWatchingCard(progress, model: model)
                        }
                        .buttonStyle(PressScaleButtonStyle())
                    }
                }
                .padding(.horizontal, AppSpacing.l)
            }
        }
    }

    /// 「继续观看」卡片：番剧海报按 16:9 裁切做背景，底部渐变遮罩上叠标题与集数，进度条贴在卡片底边。
    private func continueWatchingCard(_ progress: PlaybackProgress, model: LibraryViewModel) -> some View {
        let target = model.continueWatchingTarget(for: progress)
        let title = target?.series.title ?? (progress.fileName ?? "未知视频")
        let coverURL = target?.series.coverURL.flatMap { URL(string: $0) }

        return ZStack(alignment: .bottomLeading) {
            PosterImage(url: coverURL, contentMode: .fill) {
                LinearGradient(
                    colors: [AppColors.accentText.opacity(0.45), AppColors.accentText.opacity(0.2)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            // 没有海报时用强调色渐变兜底，有海报时它被完全盖住
            LinearGradient(
                colors: [.clear, .black.opacity(0.78)],
                startPoint: .center,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(continueWatchingSubtitle(progress, target: target))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(AppSpacing.m)
            .padding(.bottom, AppSpacing.s)

            // 进度条贴在卡片底边
            ThinProgressBar(fraction: progress.progressFraction)
                .padding(.bottom, 0)
        }
        .frame(width: cardSize.width, height: cardSize.height)
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
    }

    /// 继续观看卡片的尺寸：宽屏（regular 宽度）下放大一些。
    private var cardSize: CGSize {
        horizontalSizeClass == .regular ? CGSize(width: 280, height: 158) : CGSize(width: 224, height: 126)
    }

    private func continueWatchingSubtitle(_ progress: PlaybackProgress, target: (series: LibrarySeries, index: Int)?) -> String {
        var parts: [String] = []
        if let target {
            let episode = target.series.episodes[target.index].episode ?? target.index + 1
            parts.append("第 \(episode) 集")
        }
        if progress.duration > 0 {
            let remaining = max(0, progress.duration - progress.position)
            if remaining >= 60 {
                parts.append("还剩 \(Int(remaining / 60)) 分钟")
            } else {
                parts.append("即将看完")
            }
        }
        return parts.joined(separator: " · ")
    }

    /// 「继续观看」进入这部番的播放队列：这一集播完能接着连播，而不是单文件播放。
    private func continueWatchingQueue(for progress: PlaybackProgress, model: LibraryViewModel) -> PlaybackQueue? {
        if let target = model.continueWatchingTarget(for: progress) {
            return PlaybackQueue(
                files: target.series.episodes.map {
                    GuangyaFile(id: $0.id, parentID: $0.parentID, name: $0.fileName, size: 0, kind: .video)
                },
                startIndex: target.index,
                seriesTitle: target.series.title
            )
        }
        return PlaybackQueue(file: makeFile(from: progress))
    }

    private func makeFile(from progress: PlaybackProgress) -> GuangyaFile {
        GuangyaFile(
            id: progress.fileID,
            parentID: progress.parentID ?? "",
            name: progress.fileName ?? "",
            size: 0,
            kind: .video
        )
    }

    // MARK: - 海报卡片

    private func posterCard(_ series: LibrarySeries, model: LibraryViewModel) -> some View {
        let state = model.watchStates[series.id]
        return VStack(alignment: .leading, spacing: AppSpacing.s) {
            PosterImage(url: series.coverURL.flatMap { URL(string: $0) }, contentMode: .fill) {
                PosterPlaceholder(title: series.title)
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            .overlay {
                // 一集都没看过的番剧：海报四周一圈强调色描边。
                // 原先的 8pt 小圆点在色彩丰富的海报上几乎看不见。
                if state?.isUnwatched != false {
                    RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                        .strokeBorder(AppColors.accent, lineWidth: 2)
                }
            }
            .overlay(alignment: .bottom) {
                // 看过一部分的番剧：海报底部一条细进度
                if let state, !state.isUnwatched {
                    ThinProgressBar(fraction: state.progressFraction)
                        .padding(.horizontal, AppSpacing.xs)
                        .padding(.bottom, AppSpacing.xs)
                }
            }

            Text(series.title)
                .font(.footnote.weight(.medium))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text([series.year.map(String.init), "\(series.episodes.count) 集"].compactMap { $0 }.joined(separator: " · "))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

// MARK: - 详情页

struct SeriesDetailView: View {
    let series: LibrarySeries
    @Environment(LibraryViewModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @State private var showMatchPicker = false
    @State private var hasOverride = false
    /// 每一集的播放进度（fileID → 进度）
    @State private var progressByID: [String: PlaybackProgress] = [:]
    @State private var playerQueue: PlaybackQueue?
    /// 头部背景用的海报（模糊铺满）
    @State private var headerImage: UIImage?
    /// 页面可视高度：头部按它自适应
    @State private var viewportHeight: CGFloat = 320
    @State private var isSummaryExpanded = false

    /// 以模型里的最新数据为准：纠正匹配/恢复自动匹配后，已推入的详情页才会刷新。
    private var current: LibrarySeries {
        model.series.first { $0.id == series.id } ?? series
    }

    private var sortedEpisodes: [SeriesEpisode] {
        current.episodes
    }

    /// 「下一集」：有看到一半的集就是它，否则是第一集没看过的
    private var nextUpID: String? {
        sortedEpisodes.indices.contains(model.resumeIndex(for: current))
            ? sortedEpisodes[model.resumeIndex(for: current)].id
            : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header

                summaryBlock

                Button {
                    play(from: model.resumeIndex(for: current))
                } label: {
                    Label(primaryTitle, systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.lemonProminent)
                .padding(.horizontal, AppSpacing.l)
                .padding(.top, AppSpacing.l)

                SectionHeader(title: "剧集")
                    .padding(.horizontal, AppSpacing.l)
                    .padding(.top, AppSpacing.xl)
                    .padding(.bottom, AppSpacing.xs)

                VStack(spacing: 0) {
                    ForEach(Array(sortedEpisodes.enumerated()), id: \.element.id) { offset, episode in
                        episodeRow(episode, offset: offset)
                    }
                }
            }
            .padding(.bottom, AppSpacing.xl)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            viewportHeight = height
        }
        .navigationTitle(current.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showMatchPicker = true
                    } label: {
                        Label("纠正匹配", systemImage: "magnifyingglass")
                    }
                    Button {
                        navigator.openFolder(series: current)
                    } label: {
                        Label("在网盘中查看", systemImage: "folder")
                    }
                    if hasOverride {
                        Button(role: .destructive) {
                            Task { await model.restoreAutomaticMatch(seriesID: current.id) }
                        } label: {
                            Label("恢复自动匹配", systemImage: "arrow.uturn.backward")
                        }
                    }
                    Button(role: .destructive) {
                        model.hide(current)
                        dismiss()
                    } label: {
                        Label("从媒体库隐藏", systemImage: "eye.slash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showMatchPicker) {
            SeriesMatchPickerView(series: current)
                .environment(model)
        }
        .task(id: current) {
            hasOverride = await model.hasOverride(for: current)
            progressByID = await model.episodeProgress(for: current)
            headerImage = await loadHeaderImage()
        }
        // 从播放器返回时刷新观看进度
        .onAppear {
            Task { progressByID = await model.episodeProgress(for: current) }
        }
        .playerPresentation(queue: $playerQueue)
    }

    private func loadHeaderImage() async -> UIImage? {
        guard let raw = current.coverURL, let url = URL(string: raw) else { return nil }
        return await PosterImageLoader.shared.image(for: url)
    }

    // MARK: 头部

    /// 大图头：海报的模糊图铺满，向下渐变到页面底色；左侧大海报，右侧标题与信息标签。
    private var header: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { proxy in
                Group {
                    if let headerImage {
                        Image(uiImage: headerImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .blur(radius: 28)
                            .overlay(Color.black.opacity(0.25))
                    } else {
                        LinearGradient(
                            colors: [AppColors.accentText.opacity(0.4), AppColors.accentText.opacity(0.1)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
            }
            .frame(height: headerHeight)
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [.clear, Color(.systemBackground)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .frame(height: headerHeight * 0.5625)
            }

            HStack(alignment: .bottom, spacing: AppSpacing.l) {
                PosterImage(url: current.coverURL.flatMap { URL(string: $0) }, contentMode: .fill) {
                    PosterPlaceholder(title: current.title)
                }
                .frame(width: 120, height: 180)
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                .shadow(color: .black.opacity(0.3), radius: 10, y: 4)

                VStack(alignment: .leading, spacing: AppSpacing.s) {
                    Text(current.title)
                        .font(.title2.bold())
                        .lineLimit(2)
                    HStack(spacing: AppSpacing.s) {
                        if let year = current.year {
                            chip(String(year))
                        }
                        chip("\(current.episodes.count) 集")
                        if let score = current.score {
                            chip(String(format: "%.1f", score), systemImage: "star.fill")
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AppSpacing.l)
            .padding(.bottom, AppSpacing.l)
        }
        .frame(height: headerHeight)
    }

    /// 头部高度：小屏（如 iPhone SE）上不超过可视高度的 42%，否则会占去半屏以上。
    private var headerHeight: CGFloat {
        min(320, viewportHeight * 0.42)
    }

    private func chip(_ text: String, systemImage: String? = nil) -> some View {
        HStack(spacing: AppSpacing.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2)
            }
            Text(text)
                .font(.caption)
        }
        .padding(.horizontal, AppSpacing.s)
        .padding(.vertical, AppSpacing.xs)
        // 材质胶囊：压在深浅不一的海报底图上都能看清，不会和背景糊在一起
        .background(.ultraThinMaterial, in: Capsule())
    }

    @ViewBuilder
    private var summaryBlock: some View {
        if let summary = current.summary, !summary.isEmpty {
            // 整段简介都是「展开 / 收起」的可点区域：只点小字按钮的话，命中区太小
            Button {
                withAnimation { isSummaryExpanded.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: AppSpacing.s) {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(isSummaryExpanded ? nil : 3)
                    Text(isSummaryExpanded ? "收起" : "展开简介")
                        .font(.caption)
                        .foregroundStyle(AppColors.accentText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isSummaryExpanded ? "收起简介" : "展开完整简介")
            .padding(.horizontal, AppSpacing.l)
            .padding(.top, AppSpacing.l)
        }
    }

    private var primaryTitle: String {
        let index = model.resumeIndex(for: current)
        guard sortedEpisodes.indices.contains(index) else { return "开始播放" }
        let number = sortedEpisodes[index].episode ?? index + 1
        if let record = progressByID[sortedEpisodes[index].id], record.progressFraction > 0, !record.isFinished {
            return "继续观看 第 \(number) 集"
        }
        if progressByID.isEmpty {
            return "开始播放"
        }
        return "播放 第 \(number) 集"
    }

    // MARK: 剧集

    /// 剧集行：左侧固定宽度的集号，后面是标题；右侧是「已看」的勾或观看进度；「下一集」用强调色竖条标出。
    private func episodeRow(_ episode: SeriesEpisode, offset: Int) -> some View {
        let progress = progressByID[episode.id]
        let isNextUp = episode.id == nextUpID
        let number = episode.episode ?? offset + 1
        return Button {
            play(from: offset)
        } label: {
            HStack(spacing: AppSpacing.m) {
                Text(String(format: "%02d", number))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(isNextUp ? AppColors.accentText : Color.secondary)
                    .frame(width: 28, alignment: .leading)

                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text(episode.shortDisplayName)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let progress, progress.progressFraction > 0, !progress.isFinished {
                        ThinProgressBar(
                            fraction: progress.progressFraction,
                            track: Color.secondary.opacity(0.2)
                        )
                        .frame(maxWidth: 160)
                    }
                }

                Spacer()

                if let progress {
                    if progress.isFinished {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AppColors.accentText)
                    } else {
                        Text("看到 \(Int(progress.progressFraction * 100))%")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else if isNextUp {
                    Text("下一集")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppColors.accentText)
                }
            }
            .padding(.horizontal, AppSpacing.l)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .leading) {
            if isNextUp {
                RoundedRectangle(cornerRadius: 2)
                    .fill(AppColors.accentText)
                    .frame(width: 3)
                    .padding(.vertical, AppSpacing.s)
            }
        }
        .overlay(alignment: .bottom) {
            Divider()
                .padding(.leading, AppSpacing.l + 28 + AppSpacing.m)
        }
    }

    private func play(from offset: Int) {
        playerQueue = PlaybackQueue(
            files: sortedEpisodes.map {
                GuangyaFile(
                    id: $0.id,
                    parentID: $0.parentID,
                    name: $0.fileName,
                    size: 0,
                    kind: .video
                )
            },
            startIndex: offset,
            seriesTitle: current.title
        )
    }
}

#Preview {
    let session = SessionStore()
    NavigationStack { LibraryView() }
        .environment(session)
        .environment(LibraryViewModel(session: session))
}
