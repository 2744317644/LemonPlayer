import SwiftUI
import LemonGuangya
import LemonMedia
import LemonPersistence

struct LibraryView: View {
    @Environment(SessionStore.self) private var session
    @Environment(AppNavigator.self) private var navigator
    @State private var model: LibraryViewModel?
    @State private var showHidden = false
    @State private var matchingSeries: LibrarySeries?
    @State private var showClearCacheConfirm = false
    @State private var playingQueue: PlaybackQueue?

    var body: some View {
        Group {
            if let model {
                content(model)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("媒体库")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await model?.scan() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model?.phase == .scanning)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await model?.scan() }
                    } label: {
                        Label("重新扫描", systemImage: "arrow.clockwise")
                    }
                    Button {
                        showHidden = true
                    } label: {
                        Label("已隐藏的番剧（\(model?.hiddenSeries.count ?? 0)）", systemImage: "eye.slash")
                    }
                    Button(role: .destructive) {
                        showClearCacheConfirm = true
                    } label: {
                        Label("清除媒体库缓存", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .disabled(model?.phase == .scanning)
            }
        }
        .sheet(isPresented: $showHidden) {
            if let model {
                HiddenSeriesListView()
                    .environment(model)
            }
        }
        .sheet(item: $matchingSeries) { series in
            if let model {
                SeriesMatchPickerView(series: series)
                    .environment(model)
            }
        }
        // 「清除缓存」会抹掉扫描结果和匹配缓存：先确认，并让用户选择是否连同手动纠正一起清除
        .confirmationDialog("清除媒体库缓存？", isPresented: $showClearCacheConfirm, titleVisibility: .visible) {
            Button("清除（保留纠正匹配的结果）", role: .destructive) {
                Task { await model?.clearAllCaches(keepingOverrides: true) }
            }
            Button("连同纠正匹配的结果一起清除", role: .destructive) {
                Task { await model?.clearAllCaches(keepingOverrides: false) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("海报墙会被清空，下次需要重新扫描。「纠正匹配」是你手动指定的结果，默认会保留。")
        }
        .task {
            guard model == nil else { return }
            let created = LibraryViewModel(session: session)
            model = created
            await created.loadCached()
        }
        .onAppear {
            Task { await model?.loadRecent() }
        }
    }

    @ViewBuilder
    private func content(_ model: LibraryViewModel) -> some View {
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
            libraryContent(model)
                .overlay(alignment: .top) {
                    if model.phase == .scanning || model.scanError != nil {
                        scanBanner(model)
                    }
                }
        }
    }

    /// 已有内容时的扫描状态条：细进度条 + 取消；失败时显示原因 + 重试。
    @ViewBuilder
    private func scanBanner(_ model: LibraryViewModel) -> some View {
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

    private func libraryContent(_ model: LibraryViewModel) -> some View {
        ScrollView {
            if !model.recent.isEmpty {
                recentSection(model)
            }

            if model.series.isEmpty {
                VStack(spacing: 14) {
                    ContentUnavailableView {
                        Label("还没有媒体库", systemImage: "rectangle.stack.badge.play")
                    } description: {
                        Text("扫描光鸭云盘中的视频，按 Bangumi 自动匹配番剧海报与剧集。")
                    }
                    Button("扫描网盘") {
                        Task { await model.scan() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 24)
            } else {
                sectionHeader(
                    title: "全部番剧 · \(model.series.count)",
                    caption: model.lastScanAt.map { "上次扫描 " + $0.formatted(.relative(presentation: .named)) }
                )

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 12, alignment: .top)], spacing: 16) {
                    ForEach(model.series) { series in
                        NavigationLink {
                            SeriesDetailView(series: series)
                                .environment(model)
                        } label: {
                            posterCard(series)
                        }
                        .buttonStyle(PressScaleButtonStyle())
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
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
        }
        .refreshable { await model.scan() }
        .playerPresentation(queue: $playingQueue)
        .overlay(alignment: .bottom) {
            hideUndoNotice(model)
        }
    }

    /// 「从媒体库隐藏」后的撤销提示：误触不必去「已隐藏的番剧」里找回来。
    @ViewBuilder
    private func hideUndoNotice(_ model: LibraryViewModel) -> some View {
        if let hidden = model.lastHiddenSeries {
            HStack(spacing: 14) {
                Text("已隐藏「\(hidden.title)」")
                    .font(.footnote)
                    .lineLimit(1)
                Button("撤销") {
                    model.undoHide()
                }
                .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.bottom, 16)
            .task(id: hidden.id) {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled {
                    model.dismissHideNotice()
                }
            }
        }
    }

    private func sectionHeader(title: String, caption: String?) -> some View {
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
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func recentSection(_ model: LibraryViewModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "继续观看", caption: nil)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(model.recent.filter { $0.fileName != nil }, id: \.fileID) { progress in
                        Button {
                            playingQueue = continueWatchingQueue(for: progress, model: model)
                        } label: {
                            recentCard(progress, model: model)
                        }
                        .buttonStyle(PressScaleButtonStyle())
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// 「继续观看」进入这部番的播放队列：这一集播完能接着连播，而不是单文件播放。
    private func continueWatchingQueue(for progress: PlaybackProgress, model: LibraryViewModel) -> PlaybackQueue? {
        if let target = model.continueWatchingTarget(for: progress) {
            return PlaybackQueue(
                files: target.series.episodes.map {
                    GuangyaFile(id: $0.id, parentID: $0.parentID, name: $0.fileName, size: 0, kind: .video)
                },
                startIndex: target.index
            )
        }
        return PlaybackQueue(file: makeFile(from: progress))
    }

    private func recentCard(_ progress: PlaybackProgress, model: LibraryViewModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                LinearGradient(
                    colors: [Color.secondary.opacity(0.28), Color.secondary.opacity(0.12)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Image(systemName: "play.circle.fill")
                    .font(.title)
                    .foregroundStyle(.secondary)
                ProgressView(value: progress.progressFraction)
                    .tint(.yellow)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(width: 160, height: 90)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            // 显示番剧名和集数，而不是原始文件名
            if let target = model.continueWatchingTarget(for: progress) {
                Text(target.series.title)
                    .font(.caption)
                    .lineLimit(1)
                let episode = target.series.episodes[target.index].episode ?? target.index + 1
                Text("第 \(episode) 集")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(progress.fileName ?? "未知文件")
                    .font(.caption)
                    .lineLimit(1)
            }

            Text(remainingText(progress))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(width: 160)
    }

    private func remainingText(_ progress: PlaybackProgress) -> String {
        guard progress.duration > 0 else { return "继续观看" }
        let remaining = max(0, progress.duration - progress.position)
        if remaining < 60 { return "即将看完" }
        return "还剩 \(Int(remaining / 60)) 分钟"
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

    private func posterCard(_ series: LibrarySeries) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PosterImage(url: series.coverURL.flatMap { URL(string: $0) }, contentMode: .fill) {
                PosterPlaceholder(title: series.title)
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)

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

    /// 以模型里的最新数据为准：纠正匹配/恢复自动匹配后，已推入的详情页才会刷新。
    private var current: LibrarySeries {
        model.series.first { $0.id == series.id } ?? series
    }

    private var sortedEpisodes: [SeriesEpisode] {
        current.episodes
    }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    poster
                        .frame(width: 88, height: 132)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(current.title)
                            .font(.headline)
                        if let year = current.year {
                            Text(String(year))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let score = current.score {
                            Label(String(format: "%.1f", score), systemImage: "star.fill")
                                .font(.caption)
                                .foregroundStyle(.yellow)
                        }
                        Text("\(current.episodes.count) 集")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            Section("剧集") {
                // 下一集要看的：第一个没有任何观看记录的剧集，用它标记「接着看」的位置
                let nextUp = sortedEpisodes.first { progressByID[$0.id] == nil }?.id
                ForEach(Array(sortedEpisodes.enumerated()), id: \.element.id) { offset, episode in
                    Button {
                        play(from: offset)
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(episode.displayName)
                                    .lineLimit(1)
                                if let progress = progressByID[episode.id], progress.progressFraction > 0 {
                                    ProgressView(value: progress.progressFraction)
                                        .tint(.yellow)
                                        .frame(height: 3)
                                }
                            }
                            Spacer()
                            if let progress = progressByID[episode.id] {
                                Text(progress.progressFraction >= 0.95 ? "已看" : "看到 \(Int(progress.progressFraction * 100))%")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else if episode.id == nextUp {
                                Text("下一集")
                                    .font(.caption2)
                                    .foregroundStyle(AppColors.accentText)
                            }
                            Image(systemName: episode.id == nextUp ? "play.circle.fill" : "play.circle")
                                .foregroundStyle(episode.id == nextUp ? AppColors.accentText : Color.secondary)
                        }
                    }
                    .accessibilityHint(progressByID[episode.id] == nil ? "尚未观看" : "有观看记录")
                }
            }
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
        }
        // 从播放器返回时刷新观看进度
        .onAppear {
            Task { progressByID = await model.episodeProgress(for: current) }
        }
        .playerPresentation(queue: $playerQueue)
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
            startIndex: offset
        )
    }

    @ViewBuilder
    private var poster: some View {
        if let raw = current.coverURL, let url = URL(string: raw) {
            PosterImage(url: url, contentMode: .fill) {
                PosterPlaceholder(title: current.title)
            }
        } else {
            PosterPlaceholder(title: current.title)
        }
    }
}

#Preview {
    NavigationStack { LibraryView() }
        .environment(SessionStore())
}
