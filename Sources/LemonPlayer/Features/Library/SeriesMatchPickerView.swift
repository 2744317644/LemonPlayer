import SwiftUI
import LemonMedia

/// 「纠正匹配」选择页：搜索 Bangumi 条目并应用到指定系列。
struct SeriesMatchPickerView: View {
    let series: LibrarySeries
    @Environment(LibraryViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var keyword = ""
    @State private var results: [BangumiSubject] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var isApplying = false

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(results) { subject in
                    Button {
                        guard !isApplying else { return }
                        isApplying = true
                        Task {
                            // 条目已改指但分集标题没取到（Bangumi 限流/网络问题）：提示用户，不当作失败
                            let complete = await model.rematch(seriesID: series.id, to: subject)
                            if complete {
                                dismiss()
                            } else {
                                errorMessage = "已改指到「\(subject.displayName)」，但分集标题暂时没有取到；稍后重新扫描会自动补全"
                                isApplying = false
                            }
                        }
                    } label: {
                        row(subject)
                    }
                    .disabled(isApplying)
                }
                if isSearching {
                    ProgressView()
                } else if results.isEmpty, errorMessage == nil, !keyword.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("没有找到相关条目，换个关键词试试")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("纠正匹配")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .searchable(text: $keyword, prompt: "搜索 Bangumi 番剧")
            .onChange(of: keyword) { _, _ in scheduleSearch() }
            .task {
                keyword = series.sourceTitle ?? series.title
            }
            .onDisappear {
                searchTask?.cancel()
            }
        }
    }

    private func row(_ subject: BangumiSubject) -> some View {
        HStack(spacing: 12) {
            PosterImage(url: subject.coverURL, contentMode: .fill) {
                Color.secondary.opacity(0.2)
            }
            .frame(width: 36, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            VStack(alignment: .leading, spacing: 3) {
                Text(subject.displayName)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if let date = subject.date {
                        Text(String(date.prefix(4)))
                    }
                    if let episodes = subject.eps ?? subject.totalEpisodes {
                        Text("\(episodes) 集")
                    }
                    if let score = subject.rating?.score {
                        Label(String(format: "%.1f", score), systemImage: "star.fill")
                            .foregroundStyle(.yellow)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    /// 输入防抖 400ms，避免每输入一个字符都请求一次 Bangumi。
    private func scheduleSearch() {
        searchTask?.cancel()
        let text = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = []
            isSearching = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await runSearch(text)
        }
    }

    private func runSearch(_ text: String) async {
        isSearching = true
        errorMessage = nil
        do {
            let found = try await model.searchBangumi(keyword: text)
            guard !Task.isCancelled else { return }
            results = found
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "搜索失败：\(error.localizedDescription)"
        }
        isSearching = false
    }
}
