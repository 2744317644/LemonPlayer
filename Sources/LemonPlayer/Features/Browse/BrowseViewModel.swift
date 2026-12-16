import Foundation
import Observation
import LemonCore
import LemonDownloads
import LemonGuangya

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

    private(set) var items: [GuangyaFile] = []
    private(set) var phase: Phase = .idle
    private(set) var crumbs: [Crumb] = [Crumb(id: "", name: "根目录")]
    private(set) var sort: SortOption = .timeDescending
    private(set) var hasMore = false
    private(set) var isLoadingMore = false
    var searchText = ""

    private let session: SessionStore
    private let service: GuangyaFileService
    private let pageSize = 100
    private var page = 0
    /// 每次 reload 递增；旧目录/旧排序的迟到响应据此丢弃，避免翻页错位或混入别的目录。
    @ObservationIgnored private var loadGeneration = 0

    init(session: SessionStore) {
        self.session = session
        self.service = GuangyaFileService(identity: session.identity)
    }

    var currentFolderID: String { crumbs.last?.id ?? "" }
    var currentFolderName: String { crumbs.last?.name ?? "网盘" }
    var canGoUp: Bool { crumbs.count > 1 }

    /// 当前目录的本地过滤结果（光鸭无服务端搜索）。
    var visibleItems: [GuangyaFile] {
        FileSearch.filter(items, query: searchText)
    }

    func start() async {
        guard items.isEmpty, phase == .idle else { return }
        await reload()
    }

    func reload() async {
        phase = .loading
        page = 0
        hasMore = false
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let result = try await fetch(page: 0)
            guard generation == loadGeneration else { return }
            items = result.items
            hasMore = result.hasMore(pageSize: pageSize, accumulated: result.items.count)
            phase = .loaded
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
        } catch {
            guard generation == loadGeneration else { return }
            // 加载更多失败不打断已加载内容，仅停止继续加载
            hasMore = false
        }
    }

    func changeSort(_ option: SortOption) async {
        guard option != sort else { return }
        sort = option
        await reload()
    }

    func enter(_ folder: GuangyaFile) async {
        guard folder.isFolder else { return }
        crumbs.append(Crumb(id: folder.id, name: folder.name))
        items = []
        await reload()
    }

    func goUp() async {
        guard canGoUp else { return }
        crumbs.removeLast()
        items = []
        await reload()
    }

    func jump(to crumb: Crumb) async {
        guard let index = crumbs.firstIndex(of: crumb), index != crumbs.count - 1 else { return }
        crumbs.removeSubrange((index + 1)...)
        items = []
        await reload()
    }

    /// 从媒体库「在网盘中查看」跳转：不知道完整的上级路径，面包屑按「根目录 → 目标目录」展示。
    func navigate(toFolderID folderID: String, name: String) async {
        loadGeneration += 1
        crumbs = [Crumb(id: "", name: "根目录"), Crumb(id: folderID, name: name)]
        await reload()
    }

    /// 加入下载队列；返回是否成功（界面据此给出提示）。
    @discardableResult
    func download(_ file: GuangyaFile) async -> Bool {
        guard file.isPlayable else { return false }
        do {
            let link = try await session.authorized { token in
                try await service.playbackURL(fileID: file.id, accessToken: token)
            }
            await DownloadManager.shared.enqueue(
                fileID: file.id,
                fileName: file.name,
                parentID: file.parentID,
                url: link.url,
                headers: link.headers
            )
            return true
        } catch {
            let lemon = LemonError.wrap(error)
            await DiagnosticsCenter.shared.log(lemon, category: "download")
            return false
        }
    }

    private func fetch(page: Int) async throws -> FileListPage {
        return try await session.authorized { token in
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

    private func message(for error: Error) -> String {
        if let error = error as? GuangyaError {
            return error.localizedDescription
        }
        return error.localizedDescription
    }
}
