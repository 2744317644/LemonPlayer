import SwiftUI
import LemonGuangya
import LemonMedia
import LemonPersistence

/// iPad（regular 宽度）媒体库分栏：左侧番剧与继续观看，右侧详情。
/// 播放器不放进详情列：宽度和返回手势都有问题，改为全屏覆盖（见 `playerPresentation`）。
struct LibrarySplitView: View {
    @Environment(SessionStore.self) private var session
    @Environment(AppNavigator.self) private var navigator
    @State private var model: LibraryViewModel?
    @State private var selection: Selection?
    @State private var showHidden = false
    @State private var matchingSeries: LibrarySeries?
    @State private var showClearCacheConfirm = false
    @State private var playingQueue: PlaybackQueue?
    @State private var toast: Toast?

    enum Selection: Hashable {
        case series(String)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationTitle("媒体库")
                .toolbar {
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
        } detail: {
            detail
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
        .fullScreenCover(item: $playingQueue) { queue in
            PlayerView(files: queue.files, startIndex: queue.startIndex)
        }
    }

    @ViewBuilder
    private var sidebar: some View {
        if let model {
            if model.series.isEmpty {
                switch model.phase {
                case .scanning:
                    scanningView(model)
                case .failed(let message):
                    ContentUnavailableView {
                        Label("扫描失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("重试") { Task { await model.scan() } }
                    }
                case .idle, .loaded:
                    seriesList(model)
                }
            } else {
                // 已有内容：扫描中/刷新失败都保留列表，只在顶部提示
                seriesList(model)
                    .safeAreaInset(edge: .top) {
                        if model.phase == .scanning || model.scanError != nil {
                            scanBanner(model)
                        }
                    }
                    .toast($toast)
                    .onChange(of: model.lastHiddenSeries?.id) { _, _ in
                        guard let hidden = model.lastHiddenSeries else { return }
                        toast = Toast(message: "已隐藏「\(hidden.title)」", actionTitle: "撤销") {
                            model.undoHide()
                        }
                    }
                    .onChange(of: toast) { _, value in
                        if value == nil {
                            model.dismissHideNotice()
                        }
                    }
            }
        } else {
            ProgressView()
        }
    }

    private func scanningView(_ model: LibraryViewModel) -> some View {
        VStack(spacing: 10) {
            if let progress = model.scanProgress, progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total))
                    .frame(maxWidth: 200)
            } else {
                ProgressView()
            }
            Text(model.statusMessage ?? "扫描中…")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("取消扫描", role: .cancel) { model.cancelScan() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func scanBanner(_ model: LibraryViewModel) -> some View {
        VStack(spacing: 4) {
            if model.phase == .scanning {
                ProgressView()
                Text(model.statusMessage ?? "扫描中…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("取消", role: .cancel) { model.cancelScan() }
                    .font(.caption)
            } else if let error = model.scanError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                Button("重试") { Task { await model.scan() } }
                    .font(.caption)
                if model.canApplyPartialScan {
                    Button("仍要更新（使用不完整的结果）") { Task { await model.applyPartialScan() } }
                        .font(.caption)
                }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func seriesList(_ model: LibraryViewModel) -> some View {
        List {
            if !recentItems(model).isEmpty {
                Section("继续观看") {
                    ForEach(recentItems(model), id: \.fileID) { progress in
                        Button {
                            playingQueue = continueWatchingQueue(for: progress, model: model)
                        } label: {
                            recentRow(progress, model: model)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section("番剧（\(model.series.count)）") {
                if model.series.isEmpty {
                    Button("扫描网盘") {
                        Task { await model.scan() }
                    }
                } else {
                    ForEach(model.sortedSeries) { series in
                        Button {
                            selection = .series(series.id)
                        } label: {
                            seriesRow(series, model: model)
                        }
                        .buttonStyle(.plain)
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
            }
        }
        .listStyle(.sidebar)
        .refreshable { await model.scan() }
    }

    @ViewBuilder
    private var detail: some View {
        if let model {
            switch selection {
            case .series(let id):
                if let series = model.series.first(where: { $0.id == id }) {
                    NavigationStack {
                        SeriesDetailView(series: series)
                            .environment(model)
                    }
                } else {
                    placeholder
                }
            case nil:
                placeholder
            }
        } else {
            ProgressView()
        }
    }

    private var placeholder: some View {
        ContentUnavailableView {
            Label("选择一个番剧", systemImage: "rectangle.stack")
        } description: {
            Text("从左侧选择番剧查看剧集，或在「继续观看」里直接接着看。")
        }
    }

    private func recentItems(_ model: LibraryViewModel) -> [PlaybackProgress] {
        model.recent.filter { $0.fileName != nil }
    }

    /// 「继续观看」进入这部番的播放队列，播完当前集能接着连播。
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
        return PlaybackQueue(
            files: [
                GuangyaFile(
                    id: progress.fileID,
                    parentID: progress.parentID ?? "",
                    name: progress.fileName ?? "",
                    size: 0,
                    kind: .video
                )
            ],
            startIndex: 0
        )
    }

    private func recentRow(_ progress: PlaybackProgress, model: LibraryViewModel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // 番剧名 + 集数，而不是原始文件名
            if let target = model.continueWatchingTarget(for: progress) {
                Text(target.series.title)
                    .lineLimit(1)
                let episode = target.series.episodes[target.index].episode ?? target.index + 1
                Text("第 \(episode) 集")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(progress.fileName ?? "未知视频")
                    .lineLimit(1)
            }
            ProgressView(value: progress.progressFraction)
                .tint(.yellow)
        }
        .padding(.vertical, 2)
    }

    /// 侧栏的番剧行：稍大的海报缩略图，并显示整部番的观看进度。
    private func seriesRow(_ series: LibrarySeries, model: LibraryViewModel) -> some View {
        HStack(spacing: AppSpacing.m) {
            poster(for: series)
                .frame(width: 44, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.tag))

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(series.title)
                    .lineLimit(1)
                Text("\(series.episodes.count) 集" + (series.year.map { " · \($0)" } ?? ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let state = model.watchStates[series.id], !state.isUnwatched {
                    ThinProgressBar(fraction: state.progressFraction, track: Color.secondary.opacity(0.2))
                }
            }
        }
        .padding(.vertical, AppSpacing.xs)
    }

    @ViewBuilder
    private func poster(for series: LibrarySeries) -> some View {
        if let raw = series.coverURL, let url = URL(string: raw) {
            PosterImage(url: url, contentMode: .fill) {
                PosterPlaceholder(title: series.title)
            }
        } else {
            Color.secondary.opacity(0.2)
                .overlay(Image(systemName: "film").foregroundStyle(.secondary))
        }
    }
}
