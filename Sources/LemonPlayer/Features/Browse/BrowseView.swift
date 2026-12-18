import SwiftUI
import UIKit
import LemonCore
import LemonGuangya
import LemonMedia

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
        .playerPresentation(queue: $playing)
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
    @State private var toast: Toast?
    /// 列表最上面可见的文件：离开目录时记下，返回时恢复滚动位置
    @State private var scrollAnchor: String?

    var body: some View {
        VStack(spacing: 0) {
            searchField

            // 根目录也显示面包屑（只有「根目录」一项），和进入子目录后保持一致
            breadcrumbs

            if !NetworkMonitor.shared.isConnected, model.items.isEmpty {
                // 断网时直接提示，而不是等请求超时（最长 20 秒）后才报错
                ContentUnavailableView {
                    Label("无网络连接", systemImage: "wifi.slash")
                } description: {
                    Text("请检查网络后重试")
                } actions: {
                    Button("重试") {
                        Task { await model.reload() }
                    }
                }
            } else if model.phase == .loading && model.items.isEmpty {
                // 进入目录后先转圈，而不是先显示占位行再刷新
                Spacer()
                ProgressView()
                Spacer()
            } else {
                list
            }
        }
        .simultaneousGesture(swipeBackGesture)
        .toast($toast)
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

    /// 底部提示（加入下载、暂不支持的文件类型等）。
    private func showToast(_ text: String) {
        toast = Toast(message: text)
    }

    /// 面包屑：可横向滚动的小胶囊，当前层级用强调色底；点任意层级一步跳回。
    private var breadcrumbs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xs) {
                ForEach(Array(model.crumbs.enumerated()), id: \.element.id) { offset, crumb in
                    let isCurrent = offset == model.crumbs.count - 1
                    Button {
                        Task { await model.jump(to: crumb) }
                    } label: {
                        Text(crumb.name)
                            .font(.caption.weight(isCurrent ? .semibold : .regular))
                            .lineLimit(1)
                            .padding(.horizontal, AppSpacing.m)
                            .padding(.vertical, AppSpacing.xs + 2)
                            .background(
                                isCurrent ? AppColors.accentText.opacity(0.18) : Color.secondary.opacity(0.1),
                                in: Capsule()
                            )
                            .foregroundStyle(isCurrent ? AppColors.accentText : Color.secondary)
                    }
                    .disabled(isCurrent)
                    if !isCurrent {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, AppSpacing.l)
            .padding(.vertical, AppSpacing.xs)
        }
    }

    /// 搜索框常驻在列表上方，不需要下拉才出现。
    private var searchField: some View {
        HStack(spacing: AppSpacing.s) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索当前目录", text: $model.searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, AppSpacing.m)
        .padding(.vertical, AppSpacing.s)
        // 材质底 + 细描边：灰色底块在浅色模式下显得脏
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 1)
        )
        .padding(.horizontal, AppSpacing.l)
        .padding(.vertical, AppSpacing.s)
    }

    /// 从左边缘右滑返回上一级：目录切换没有页面转场，系统自带的返回手势不会生效。
    private var swipeBackGesture: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .onEnded { value in
                guard model.canGoUp,
                      value.startLocation.x < 44,
                      value.translation.width > 80,
                      abs(value.translation.height) < 60 else { return }
                Task { await model.goUp() }
            }
    }

    private var list: some View {
        List {
                if model.canGoUp {
                    Button {
                        Task { await model.goUp() }
                    } label: {
                        Label("返回上一级", systemImage: "chevron.backward")
                            .foregroundStyle(.secondary)
                    }
                    .listRowInsets(EdgeInsets(
                        top: 2,
                        leading: AppSpacing.l,
                        bottom: 2,
                        trailing: AppSpacing.l
                    ))
                }

                ForEach(model.visibleItems) { file in
                    Button {
                        open(file)
                    } label: {
                        row(for: file)
                    }
                    .buttonStyle(.plain)
                    // 行内边距收紧：行与行之间不留大块空白
                    .listRowInsets(EdgeInsets(
                        top: 2,
                        leading: AppSpacing.l,
                        bottom: 2,
                        trailing: AppSpacing.l
                    ))
                    // 文件夹行垫一层很淡的强调色，和文件行区分开
                    .listRowBackground(file.isFolder ? AppColors.accentText.opacity(0.05) : nil)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if file.isPlayable {
                            Button {
                                download(file)
                            } label: {
                                Label("下载", systemImage: "arrow.down.circle")
                            }
                            .tint(AppColors.accentText)
                        }
                    }
                    .contextMenu {
                        if file.isPlayable {
                            Button {
                                download(file)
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

                if model.isLoadingMore || model.isSearchingAllPages {
                    HStack(spacing: 6) {
                        Spacer()
                        ProgressView()
                        if model.isSearchingAllPages {
                            Text("正在搜索全部文件…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }

                // 翻页失败不悄悄停下：保留入口让用户重试
                if model.loadMoreFailed {
                    Button {
                        Task { await model.loadMore() }
                    } label: {
                        Label("加载更多失败，点击重试", systemImage: "arrow.clockwise")
                            .font(.footnote)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderless)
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
                        description: Text(
                            model.searchText.isEmpty
                                ? "这个目录里没有文件"
                                : (model.hasMore ? "还有文件没加载完，稍后再试" : "换个关键词试试")
                        )
                    )
                    // 空状态：不画自己的分割线，行内边距与上一行一致，上下两条分割线长度才相同
                    .listRowInsets(EdgeInsets(
                        top: 0,
                        leading: AppSpacing.l,
                        bottom: 0,
                        trailing: AppSpacing.l
                    ))
                    .listRowSeparator(.hidden)
                }
        }
        .scrollDismissesKeyboard(.immediately)
        // 通栏行、统一的行内边距：和媒体库的观感一致
        .listStyle(.plain)
        .scrollPosition(id: $scrollAnchor)
        .onChange(of: scrollAnchor) { _, anchor in
            model.rememberAnchor(anchor)
        }
        .onChange(of: model.currentFolderID) { _, folderID in
            // 返回上一级 / 面包屑跳转：恢复到离开时的滚动位置
            scrollAnchor = model.restoredAnchor(for: folderID)
        }
        .onChange(of: model.searchText) { _, text in
            // 搜索只覆盖已加载的文件：先把剩余分页取完，后面的文件也能被搜到
            guard !text.isEmpty else { return }
            Task { await model.loadRemainingPages() }
        }
        .refreshable { await model.reload() }
    }

    private func open(_ file: GuangyaFile) {
        if file.isFolder {
            Task { await model.enter(file) }
        } else if file.isPlayable {
            // 播放队列按集号排序：列表默认「最新优先」，直接沿用会让选集和自动连播倒着走
            let queue = MediaNameParser.sortedForPlayback(model.items.filter(\.isPlayable)) { $0.name }
            let index = queue.firstIndex(of: file) ?? 0
            playing = PlaybackQueue(files: queue, startIndex: index)
        } else {
            let ext = (file.name as NSString).pathExtension.uppercased()
            showToast("暂不支持打开 \(ext.isEmpty ? "此类型" : ext) 文件")
        }
    }

    private func download(_ file: GuangyaFile) {
        Task {
            showToast(Self.message(for: await model.download(file)))
        }
    }

    private static func message(for feedback: BrowseViewModel.DownloadFeedback) -> String {
        switch feedback {
        case .enqueued: return "已加入下载队列"
        case .resumed: return "已继续下载"
        case .alreadyDownloading: return "这个文件已在下载中"
        case .alreadyCompleted: return "已下载完成，可在「下载」中播放"
        case .failed: return "加入下载失败，请稍后重试"
        }
    }

    /// 列表行：结构化显示——标题最多两行，下面一行是集数胶囊和「1080p · MKV · 1.2 GB」。
    /// 行高完全由内容决定：单行标题的行很紧凑，标题换行的行自然高一些。
    private func row(for file: GuangyaFile) -> some View {
        HStack(spacing: AppSpacing.m) {
            thumbnail(for: file)

            VStack(alignment: .leading, spacing: 2) {
                Text(displayTitle(for: file))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    // 集数做成小胶囊，和后面的分辨率、格式区分开
                    if let episode = episodeNumber(for: file) {
                        Text("第 \(episode) 集")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppColors.accentText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(AppColors.accentText.opacity(0.12), in: Capsule())
                    }
                    Text(metadata(for: file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if file.isFolder {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, AppSpacing.xs)
        .contentShape(Rectangle())
    }

    /// 文件夹和未匹配的视频用类型图标；能匹配到媒体库的视频用番剧海报。
    @ViewBuilder
    private func thumbnail(for file: GuangyaFile) -> some View {
        // 海报和类型图标放在同样大小的框里（图标居中）：有海报的行和没有海报的行高度一致
        let icon = FileIconView(file: file)
            .frame(width: PosterThumb.row.width, height: PosterThumb.row.height)
        if !file.isFolder, let poster = model.thumbnails[file.id] {
            PosterImage(url: poster, contentMode: .fill) {
                icon
            }
            .posterThumb(PosterThumb.row)
        } else {
            icon
        }
    }

    /// 视频文件的集数（文件名里能识别出来时）。
    private func episodeNumber(for file: GuangyaFile) -> Int? {
        guard !file.isFolder, file.kind == .video else { return nil }
        return MediaNameParser.detectEpisode(in: file.name)
    }

    /// 标题：视频文件显示解析出的作品名，而不是整串发布名（原始文件名可在长按菜单里复制）。
    private func displayTitle(for file: GuangyaFile) -> String {
        guard !file.isFolder, file.kind == .video else { return file.name }
        let parsed = MediaNameParser.parse(file.name)
        let base = (file.name as NSString).deletingPathExtension
        if !parsed.title.isEmpty, parsed.title != base {
            return parsed.title.trimmingCharacters(in: .whitespaces)
        }
        let cleaned = SeriesFolderResolver.cleanTitle(file.name)
        return cleaned.isEmpty ? file.name : cleaned
    }

    /// 第二行里胶囊后面的部分：视频显示「1080p · MKV · 1.2 GB」，其他文件显示「格式 · 大小 · 时间」。
    private func metadata(for file: GuangyaFile) -> String {
        let ext = (file.name as NSString).pathExtension.uppercased()
        var parts: [String] = []
        if !file.isFolder, file.kind == .video {
            if let resolution = MediaNameParser.detectResolution(in: file.name) {
                parts.append(resolution.uppercased().replacingOccurrences(of: "P", with: "p"))
            }
        }
        if !file.isFolder, !ext.isEmpty { parts.append(ext) }
        if let subtitle = Formatters.subtitle(for: file).nonEmpty { parts.append(subtitle) }
        return parts.joined(separator: " · ")
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

#Preview {
    NavigationStack { BrowseView() }
        .environment(SessionStore())
        .environment(AppNavigator())
}
