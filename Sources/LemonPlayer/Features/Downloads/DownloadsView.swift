import SwiftUI
import LemonDownloads
import LemonGuangya

struct DownloadsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(AppNavigator.self) private var navigator
    @State private var model: DownloadsViewModel?
    @State private var playing: PlaybackQueue?
    @State private var toast: Toast?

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
        .toast($toast)
        .onChange(of: model?.notice) { _, notice in
            // 视图模型只负责产生提示文字，显示统一交给 Toast
            guard let notice else { return }
            toast = Toast(message: notice)
            model?.dismissNotice()
        }
    }

    @ViewBuilder
    private func content(_ model: DownloadsViewModel) -> some View {
        if model.records.isEmpty {
            ContentUnavailableView {
                Label("还没有下载", systemImage: "arrow.down.circle")
            } description: {
                Text("在网盘文件上长按 → 选择「下载」，即可离线播放。")
            } actions: {
                // 空态给出出口：直接跳到网盘
                Button("去网盘看看") {
                    navigator.selectedTab = .browse
                }
                .buttonStyle(.lemonProminent)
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
        HStack(alignment: .top, spacing: AppSpacing.m) {
            // 能匹配到媒体库的视频用番剧海报，否则用文件类型图标；两者占同样大小的框，行高一致
            Group {
                if let poster = model.thumbnails[record.id] {
                    PosterImage(url: poster, contentMode: .fill) {
                        Color.secondary.opacity(0.2)
                    }
                    .posterThumb(PosterThumb.card)
                } else {
                    FileIconView(kind: .video)
                        .frame(width: PosterThumb.card.width, height: PosterThumb.card.height)
                }
            }

            VStack(alignment: .leading, spacing: AppSpacing.s) {
                HStack(alignment: .top) {
                    // 发布名往往很长：允许两行，而不是截掉中间的集数
                    Text(record.fileName)
                        .lineLimit(2)
                    Spacer(minLength: AppSpacing.s)
                    statusCapsule(record.state)
                }

                if record.state == .downloading || record.state == .paused {
                    ThinProgressBar(
                        fraction: record.progressFraction,
                        thickness: 4,
                        track: Color.secondary.opacity(0.2)
                    )
                    HStack {
                        Text(Formatters.fileSize(record.downloadedBytes))
                        Text("/")
                        Text(Formatters.fileSize(record.totalBytes))
                        Spacer()
                        Text("\(Int(record.progressFraction * 100))%")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    // 百分比和大小每秒都在变：等宽数字，不抖动
                    .monospacedDigit()
                    // 下载中：速度与剩余时间
                    if record.state == .downloading, let transfer = model.transfers[record.id] {
                        let speed = Formatters.speed(transfer.bytesPerSecond)
                        if !speed.isEmpty {
                            let remaining = transfer.remaining.map(Formatters.remaining) ?? ""
                            Text([speed, remaining].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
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

    /// 状态做成带颜色的小胶囊：下载中 / 已暂停 / 已完成 / 失败，一眼能分清。失败态带感叹号，隔着一段距离也能认出来。
    private func statusCapsule(_ state: DownloadState) -> some View {
        let color = statusColor(state)
        return Group {
            if state == .failed {
                Label(stateText(state), systemImage: "exclamationmark.circle.fill")
            } else {
                Text(stateText(state))
            }
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, AppSpacing.s)
        .padding(.vertical, 2)
        .background(color.opacity(0.15), in: Capsule())
        .foregroundStyle(color)
    }

    private func stateText(_ state: DownloadState) -> String {
        switch state {
        case .queued: return "排队中"
        case .downloading: return "下载中"
        case .paused: return "已暂停"
        case .completed: return "已完成"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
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
                // 图标本身只有二十多点：可点区域撑到 44pt
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
    }

    private func statusColor(_ state: DownloadState) -> Color {
        switch state {
        case .queued, .downloading: return AppColors.accentText
        case .completed: return .green
        case .failed: return .red
        case .paused, .cancelled: return .gray
        }
    }
}

#Preview {
    NavigationStack { DownloadsView() }
}
