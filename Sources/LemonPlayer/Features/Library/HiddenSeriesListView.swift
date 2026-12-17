import SwiftUI
import LemonMedia

/// 已隐藏的番剧列表：可逐个或全部恢复显示。
struct HiddenSeriesListView: View {
    @Environment(LibraryViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.hiddenSeries.isEmpty {
                    Text("没有被隐藏的番剧")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.hiddenSeries) { series in
                    HStack(spacing: 12) {
                        PosterImage(url: series.coverURL.flatMap { URL(string: $0) }, contentMode: .fill) {
                            PosterPlaceholder(title: series.title)
                        }
                        .frame(width: 30, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(series.title)
                                .lineLimit(1)
                            Text("\(series.episodes.count) 集")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button("取消隐藏") {
                            model.unhide(series)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .navigationTitle("已隐藏的番剧")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("全部取消隐藏") {
                        model.unhideAll()
                    }
                    .disabled(model.hiddenSeries.isEmpty)
                }
            }
        }
    }
}
