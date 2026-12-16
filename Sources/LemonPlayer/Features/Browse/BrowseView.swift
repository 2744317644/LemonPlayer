import SwiftUI
import UIKit
import LemonCore
import LemonGuangya

/// 进入播放器时携带的队列（同目录视频，供选集使用）。
struct PlaybackQueue: Identifiable, Hashable {
    let id: String
    let files: [GuangyaFile]
    let startIndex: Int

    init(files: [GuangyaFile], startIndex: Int) {
        self.files = files
        self.startIndex = max(0, min(startIndex, max(0, files.count - 1)))
        self.id = "\(files.first?.id ?? "empty")#\(self.startIndex)#\(files.count)"
    }
}

struct BrowseView: View {
    @Environment(SessionStore.self) private var session
    @Environment(AppNavigator.self) private var navigator
    @State private var model: BrowseViewModel?
    @State private var playing: PlaybackQueue?

    var body: some View {
        Group {
            if let model {
                BrowseContent(model: model, playing: $playing)
            } else {
                ProgressView()
            }
        }
        .task {
            if model == nil {
                model = BrowseViewModel(session: session)
            }
            await model?.start()
        }
        .navigationDestination(item: $playing) { queue in
            PlayerView(files: queue.files, startIndex: queue.startIndex)
        }
        .onChange(of: navigator.browseDestination) { _, destination in
            // 媒体库「在网盘中查看」：切到本页后打开对应目录（置空以便下次同一目录也能触发）
            guard let destination, let model else { return }
            navigator.browseDestination = nil
            playing = nil
            Task { await model.navigate(toFolderID: destination.folderID, name: destination.folderName) }
        }
    }
}

private struct BrowseContent: View {
    @Bindable var model: BrowseViewModel
    @Binding var playing: PlaybackQueue?

    var body: some View {
        List {
            if model.phase == .loading && model.items.isEmpty {
                ForEach(0..<8, id: \.self) { _ in
                    SkeletonRow()
                }
            } else {
                if model.canGoUp {
                    Button {
                        Task { await model.goUp() }
                    } label: {
                        Label("返回上一级", systemImage: "chevron.backward")
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(model.visibleItems) { file in
                    Button {
                        open(file)
                    } label: {
                        row(for: file)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if file.isPlayable {
                            Button {
                                Task { await model.download(file) }
                            } label: {
                                Label("下载", systemImage: "arrow.down.circle")
                            }
                            .tint(.yellow)
                        }
                    }
                    .contextMenu {
                        if file.isPlayable {
                            Button {
                                Task { await model.download(file) }
                            } label: {
                                Label("下载", systemImage: "arrow.down.circle")
                            }
                        }
                        Button {
                            UIPasteboard.general.string = file.name
                        } label: {
                            Label("复制文件名", systemImage: "doc.on.doc")
                        }
                    }
                    .onAppear {
                        if file.id == model.items.last?.id {
                            Task { await model.loadMore() }
                        }
                    }
                }

                if model.isLoadingMore {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }

                if case .failed(let message) = model.phase {
                    VStack(spacing: 8) {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                        Button("重试") {
                            Task { await model.reload() }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity)
                } else if model.phase == .loaded, model.visibleItems.isEmpty {
                    ContentUnavailableView(
                        model.searchText.isEmpty ? "空目录" : "没有匹配的文件",
                        systemImage: model.searchText.isEmpty ? "folder" : "magnifyingglass",
                        description: Text(model.searchText.isEmpty ? "这个目录里没有文件" : "换个关键词试试")
                    )
                }
            }
        }
        .refreshable { await model.reload() }
        .searchable(text: $model.searchText, prompt: "搜索当前目录")
        .navigationTitle(model.currentFolderName)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(BrowseViewModel.SortOption.allCases) { option in
                        Button {
                            Task { await model.changeSort(option) }
                        } label: {
                            if option == model.sort {
                                Label(option.title, systemImage: "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await model.reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
    }

    private func open(_ file: GuangyaFile) {
        if file.isFolder {
            Task { await model.enter(file) }
        } else if file.isPlayable {
            let queue = model.items.filter(\.isPlayable)
            let index = queue.firstIndex(of: file) ?? 0
            playing = PlaybackQueue(files: queue, startIndex: index)
        }
    }

    private func row(for file: GuangyaFile) -> some View {
        HStack(spacing: 12) {
            FileIconView(file: file)

            VStack(alignment: .leading, spacing: 3) {
                Text(file.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(metadata(for: file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if file.isFolder {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    /// 「MKV · 1.2 GB · 3 天前」；文件夹只有修改时间。
    private func metadata(for file: GuangyaFile) -> String {
        let ext = (file.name as NSString).pathExtension.uppercased()
        var parts: [String] = []
        if !file.isFolder, !ext.isEmpty { parts.append(ext) }
        if let subtitle = Formatters.subtitle(for: file).nonEmpty { parts.append(subtitle) }
        return parts.joined(separator: " · ")
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// 首次加载的占位行（配合 .redacted）。
private struct SkeletonRow: View {
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.secondary.opacity(0.18))
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(Color.secondary.opacity(0.18)).frame(width: 180, height: 12)
                Capsule().fill(Color.secondary.opacity(0.18)).frame(width: 90, height: 10)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    NavigationStack { BrowseView() }
        .environment(SessionStore())
        .environment(AppNavigator())
}
