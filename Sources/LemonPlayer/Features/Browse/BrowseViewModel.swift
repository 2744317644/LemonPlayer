import Foundation
import Observation
import LemonCore
import LemonDownloads
import LemonGuangya
import LemonMedia

/// 目录浏览状态机：分页、面包屑、排序、错误重试。
@MainActor
@Observable
final class BrowseViewModel {
    struct Crumb: Identifiable, Equatable {
        let id: String
        let name: String
    }

    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    enum SortOption: String, CaseIterable, Identifiable {
        case timeDescending
        case timeAscending
        case nameAscending
        case nameDescending

        var id: String { rawValue }

        var title: String {
            switch self {
            case .timeDescending: return "最新优先"
            case .timeAscending: return "最早优先"
            case .nameAscending: return "名称 A→Z"
            case .nameDescending: return "名称 Z→A"
            }
        }

        /// 依据 `docs/api/GUANGYA_API.md` §3.2：orderBy 3 = 时间，1 = 名称（名称排序待真机验证）。
        var orderBy: Int {
            switch self {
            case .timeDescending, .timeAscending: return 3
            case .nameAscending, .nameDescending: return 1
            }
        }

        /// 0 = 升序，1 = 降序。
        var sortType: Int {
            switch self {
            case .timeDescending, .nameDescending: return 1
            case .timeAscending, .nameAscending: return 0
            }
        }
    }

    /// 「下载」点击后的结果，界面据此给出不同提示。
    enum DownloadFeedback: Equatable {
        case enqueued
        case resumed
        case alreadyDownloading
        case alreadyCompleted
        case failed
    }

    /// 一个目录已经加载好的列表（返回上一级 / 面包屑跳转时直接复用，不再清空重载）。
    private struct CachedListing {
        var items: [GuangyaFile]
        var page: Int
        var hasMore: Bool
        var failedToLoadMore = false
        /// 离开目录时最上面可见的文件，回来时恢复滚动位置
        var anchor: String?
    }

    private(set) var items: [GuangyaFile] = []
    private(set) var phase: Phase = .idle
    private(set) var crumbs: [Crumb] = [Crumb(id: "", name: "根目录")]
    private(set) var sort: SortOption = .timeDescending
    private(set) var hasMore = false
    private(set) var isLoadingMore = false
    /// 翻页失败：保留「加载更多」入口，由用户重试
    private(set) var loadMoreFailed = false
    /// 搜索时正在把剩余分页取完（搜索只覆盖已加载的文件）
    private(set) var isSearchingAllPages = false
    var searchText = ""

    /// 文件对应的番剧海报（fileID → 海报地址）：能匹配到媒体库的视频，在列表里用海报缩略图代替图标
    private(set) var thumbnails: [String: URL] = [:]

    private let session: SessionStore
    private let service: GuangyaFileService
    private let pageSize = 100
    private var page = 0
    /// 每次 reload 递增；旧目录/旧排序的迟到响应据此丢弃，避免翻页错位或混入别的目录。
    private var loadGeneration = 0
    private var listingCache: [String: CachedListing] = [:]
    private var isEntering = false

    init(session: SessionStore) {
        self.session = session
        self.service = GuangyaFileService(identity: session.identity)
    }

    var currentFolderID: String { crumbs.last?.id ?? "" }
    var currentFolderName: String { crumbs.last?.name ?? "网盘" }
    var canGoUp: Bool { crumbs.count > 1 }

    /// 当前目录的本地过滤结果（光鸭无服务端搜索）。文件夹固定排在文件前面。
    /// 为保证顺序正确，目录加载完第一页后会自动取完剩余分页（见 `loadRemainingPages`）。
    var visibleItems: [GuangyaFile] {
        let filtered = FileSearch.filter(items, query: searchText)
        return filtered.filter(\.isFolder) + filtered.filter { !$0.isFolder }
    }

    func start() async {
        guard items.isEmpty, phase == .idle else { return }
        await reload()
        await loadThumbnails()
    }

    /// 从媒体库缓存里找出「文件 → 番剧海报」的对应关系。
    private func loadThumbnails() async {
        thumbnails = await LibraryThumbnails.load()
    }

    func reload() async {
        phase = .loading
        page = 0
        hasMore = false
        loadMoreFailed = false
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let result = try await fetch(page: 0)
            guard generation == loadGeneration else { return }
            items = result.items
            hasMore = result.hasMore(pageSize: pageSize, accumulated: result.items.count)
            phase = .loaded
            cacheCurrentListing()
            if hasMore {
                // 先显示第一页，其余分页在后台继续取
                Task { await loadRemainingPages() }
            }
        } catch is CancellationError {
            // 切换 Tab 等原因取消了请求：这不是错误，保持现有内容，回来时再刷新
            guard generation == loadGeneration else { return }
            phase = items.isEmpty ? .idle : .loaded
        } catch {
            guard generation == loadGeneration else { return }
            let lemon = LemonError.wrap(error)
            await DiagnosticsCenter.shared.log(lemon, category: "browse")
            phase = .failed(lemon.errorDescription ?? lemon.diagnosticDescription)
        }
    }

    func loadMore() async {
        guard hasMore, !isLoadingMore, phase == .loaded else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }

        let generation = loadGeneration
        let nextPage = page + 1
        do {
            let result = try await fetch(page: nextPage)
            guard generation == loadGeneration else { return }
            page = nextPage
            items.append(contentsOf: result.items)
            hasMore = result.hasMore(pageSize: pageSize, accumulated: items.count)
            loadMoreFailed = false
            cacheCurrentListing()
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration else { return }
            // 加载更多失败不打断已加载内容：保留翻页入口，用户可以重试
            loadMoreFailed = true
        }
    }

    /// 把当前目录剩余的分页取完：搜索要覆盖全部文件，文件夹要固定排在前面，都需要完整的列表。
    func loadRemainingPages() async {
        guard hasMore, !isLoadingMore, !isSearchingAllPages else { return }
        isSearchingAllPages = true
        defer { isSearchingAllPages = false }
        while hasMore {
            let generation = loadGeneration
            await loadMore()
            // 目录变了、或者翻页失败：停止，界面上仍有重试入口
            if generation != loadGeneration || loadMoreFailed { break }
        }
    }

    func changeSort(_ option: SortOption) async {
        guard option != sort else { return }
        sort = option
        listingCache.removeAll()
        await reload()
    }

    func enter(_ folder: GuangyaFile) async {
        guard folder.isFolder, !isEntering else { return }
        // 快速连点同一个文件夹：不重复压栈
        guard folder.id != currentFolderID else { return }
        rememberCurrentAnchor()
        isEntering = true
        defer { isEntering = false }
        crumbs.append(Crumb(id: folder.id, name: folder.name))
        await show(folderID: folder.id)
    }

    func goUp() async {
        guard canGoUp else { return }
        rememberCurrentAnchor()
        crumbs.removeLast()
        await show(folderID: currentFolderID)
    }

    func jump(to crumb: Crumb) async {
        guard let index = crumbs.firstIndex(of: crumb), index != crumbs.count - 1 else { return }
        rememberCurrentAnchor()
        crumbs.removeSubrange((index + 1)...)
        await show(folderID: currentFolderID)
    }

    /// 从媒体库「在网盘中查看」跳转：不知道完整的上级路径，面包屑按「根目录 → 目标目录」展示。
    func navigate(toFolderID folderID: String, name: String) async {
        loadGeneration += 1
        listingCache.removeAll()
        crumbs = [Crumb(id: "", name: "根目录"), Crumb(id: folderID, name: name)]
        items = []
        await reload()
    }

    /// 打开一个目录：优先用缓存（立即出现、保留上次的滚动位置），没有缓存才请求。
    private func show(folderID: String) async {
        if let cached = listingCache[cacheKey(folderID)] {
            loadGeneration += 1
            items = cached.items
            page = cached.page
            hasMore = cached.hasMore
            loadMoreFailed = cached.failedToLoadMore
            phase = .loaded
            return
        }
        items = []
        await reload()
    }

    /// 返回某个目录时应该恢复到的滚动位置（最上面可见的文件）。
    func restoredAnchor(for folderID: String) -> String? {
        listingCache[cacheKey(folderID)]?.anchor
    }

    /// 记录当前目录最上面可见的文件；离开目录后再回来时恢复。
    func rememberAnchor(_ fileID: String?) {
        guard let fileID, !currentFolderID.isEmpty else { return }
        listingCache[cacheKey(currentFolderID)]?.anchor = fileID
    }

    private func rememberCurrentAnchor() {
        // anchor 在视图滚动时已经写进缓存，这里只需要把列表保存下来
        cacheCurrentListing()
    }

    private func cacheCurrentListing() {
        guard !currentFolderID.isEmpty else { return }
        let key = cacheKey(currentFolderID)
        let anchor = listingCache[key]?.anchor
        listingCache[key] = CachedListing(
            items: items,
            page: page,
            hasMore: hasMore,
            failedToLoadMore: loadMoreFailed,
            anchor: anchor
        )
        // 最多缓存 30 个目录
        if listingCache.count > 30, let oldest = listingCache.keys.first {
            listingCache[oldest] = nil
        }
    }

    private func cacheKey(_ folderID: String) -> String {
        "\(folderID)#\(sort.rawValue)"
    }

    /// 加入下载队列；返回结果供界面提示（已存在 / 已完成 / 已继续不能都提示「已加入队列」）。
    func download(_ file: GuangyaFile) async -> DownloadFeedback {
        guard file.isPlayable else { return .failed }
        do {
            let link = try await session.authorized { token in
                try await service.playbackURL(fileID: file.id, accessToken: token)
            }
            let result = await DownloadManager.shared.enqueue(
                fileID: file.id,
                fileName: file.name,
                parentID: file.parentID,
                url: link.url,
                headers: link.headers
            )
            switch result {
            case .enqueued: return .enqueued
            case .resumed: return .resumed
            case .alreadyDownloading: return .alreadyDownloading
            case .alreadyCompleted: return .alreadyCompleted
            }
        } catch {
            let lemon = LemonError.wrap(error)
            await DiagnosticsCenter.shared.log(lemon, category: "download")
            return .failed
        }
    }

    private func fetch(page: Int) async throws -> FileListPage {
        try await session.authorized { token in
            try await service.listFiles(
                parentID: currentFolderID,
                page: page,
                pageSize: pageSize,
                orderBy: sort.orderBy,
                sortType: sort.sortType,
                accessToken: token
            )
        }
    }
}
