import SwiftUI
import LemonDownloads
import LemonGuangya

struct DownloadsView: View {
    @State private var model: DownloadsViewModel?
    @State private var playing: GuangyaFile?

    var body: some View {
        Group {
            if let model {
                content(model)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("下载")
        .navigationDestination(item: $playing) { file in
            PlayerView(file: file)
        }
        .task {
            guard model == nil else { return }
            let created = DownloadsViewModel()
            model = created
            await created.start()
        }
    }

    @ViewBuilder
    private func content(_ model: DownloadsViewModel) -> some View {
        if model.records.isEmpty {
            ContentUnavailableView {
                Label("还没有下载", systemImage: "arrow.down.circle")
            } description: {
                Text("在网盘文件上长按 → 选择「下载」，即可离线播放。")
            }
        } else {
            List {
                Section {
                    LabeledContent("已下载", value: Formatters.fileSize(model.totalDownloadedBytes))
                }

                Section("任务") {
                    ForEach(model.records) { record in
                        row(record, model: model)
                    }
                    .onDelete { offsets in
                        model.remove(at: offsets)
                    }
                }
            }
        }
    }

    private func row(_ record: DownloadRecord, model: DownloadsViewModel) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "film")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.blue)
                .frame(width: 36, height: 36)
                .background(Color.blue.opacity(0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(record.fileName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    HStack(spacing: 4) {
                        Circle()
                            .fill(statusColor(record.state))
                            .frame(width: 7, height: 7)
                        Text(record.stateText)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if record.state == .downloading || record.state == .paused {
                    ProgressView(value: record.progressFraction)
                        .tint(.yellow)
                    HStack {
                        Text(Formatters.fileSize(record.downloadedBytes))
                        Text("/")
                        Text(Formatters.fileSize(record.totalBytes))
                        Spacer()
                        Text("\(Int(record.progressFraction * 100))%")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                if let error = record.errorMessage {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }

                HStack(spacing: 16) {
                    switch record.state {
                    case .downloading:
                        action("pause.circle", "暂停") { model.pause(record) }
                    case .paused, .failed:
                        action("play.circle", "继续") { model.resume(record) }
                    case .queued:
                        action("xmark.circle", "取消") { model.cancel(record) }
                    case .completed:
                        action("play.circle.fill", "播放") {
                            playing = GuangyaFile(
                                id: record.id,
                                parentID: record.parentID,
                                name: record.fileName,
                                size: record.totalBytes,
                                kind: .video
                            )
                        }
                    default:
                        EmptyView()
                    }
                    action("trash", "删除", role: .destructive) { model.remove(record) }
                    Spacer()
                }
                .font(.title2)
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }

    /// 图标按钮（保留文字作为无障碍标签）。
    private func action(
        _ symbol: String,
        _ title: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
        }
    }

    private func statusColor(_ state: DownloadState) -> Color {
        switch state {
        case .queued, .downloading: return .yellow
        case .completed: return .green
        case .failed: return .red
        case .paused, .cancelled: return .gray
        }
    }
}

#Preview {
    NavigationStack { DownloadsView() }
}
