import SwiftUI
import LemonDownloads
import LemonGuangya

struct DownloadsView: View {
    @Environment(SessionStore.self) private var session
    @State private var model: DownloadsViewModel?
    @State private var playing: PlaybackQueue?

    var body: some View {
        Group {
            if let model {
                content(model)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("下载")
        .playerPresentation(queue: $playing)
        .task {
            guard model == nil else { return }
            let created = DownloadsViewModel(session: session)
            model = created
            await created.start()
        }
        .overlay(alignment: .bottom) {
            if let notice = model?.notice {
                Text(notice)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal)
                    .padding(.bottom, 16)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled {
                            model?.dismissNotice()
                        }
                    }
            }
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
            // 用渲染时的快照换算 id：进度更新会重排列表，按实时下标删除可能删错行
            let records = model.records
            List {
                Section {
                    LabeledContent("已下载", value: Formatters.fileSize(model.totalDownloadedBytes))
                }

                Section("任务") {
                    ForEach(records) { record in
                        row(record, model: model)
                    }
                    .onDelete { offsets in
                        model.remove(ids: offsets.compactMap { records.indices.contains($0) ? records[$0].id : nil })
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
                    // 发布名往往很长：允许两行，而不是截掉中间的集数
                    Text(record.fileName)
                        .lineLimit(2)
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
                        action("play.circle", record.needsNewURL ? "重新获取地址并下载" : "继续") { model.resume(record) }
                    case .queued, .cancelled:
                        EmptyView()
                    case .completed:
                        action("play.circle.fill", "播放") {
                            playing = PlaybackQueue(
                                files: [
                                    GuangyaFile(
                                        id: record.id,
                                        parentID: record.parentID,
                                        name: record.fileName,
                                        size: record.totalBytes,
                                        kind: .video
                                    )
                                ],
                                startIndex: 0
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
