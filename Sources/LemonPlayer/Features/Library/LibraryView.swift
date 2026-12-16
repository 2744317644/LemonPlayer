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
                        Task { await model?.clearAllCaches() }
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
        case .idle, .loaded:
            libraryContent(model)

        case .scanning:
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

        case .failed(let message):
            ContentUnavailableView {
                Label("扫描失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("重试") {
                    Task { await model.scan() }
                }
            }
        }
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
                        NavigationLink {
                            PlayerView(file: makeFile(from: progress))
                        } label: {
                            recentCard(progress)
                        }
                        .buttonStyle(PressScaleButtonStyle())
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func recentCard(_ progress: PlaybackProgress) -> some View {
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

            Text(progress.fileName ?? "未知文件")
                .font(.caption)
                .lineLimit(1)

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
    @State private var queue: [GuangyaFile] = []
    @State private var startIndex = 0
    @State private var showPlayer = false
    @State private var showMatchPicker = false
    @State private var hasOverride = false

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
                ForEach(Array(sortedEpisodes.enumerated()), id: \.element.id) { offset, episode in
                    Button {
                        play(from: offset)
                    } label: {
                        HStack {
                            Text(episode.displayName)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "play.circle")
                                .foregroundStyle(.secondary)
                        }
                    }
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
        }
        .navigationDestination(isPresented: $showPlayer) {
            PlayerView(files: queue, startIndex: startIndex)
        }
    }

    private func play(from offset: Int) {
        queue = sortedEpisodes.map {
            GuangyaFile(
                id: $0.id,
                parentID: $0.parentID,
                name: $0.fileName,
                size: 0,
                kind: .video
            )
        }
        startIndex = offset
        showPlayer = true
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
