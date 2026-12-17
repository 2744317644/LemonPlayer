import SwiftUI
import UIKit
import LemonCore
import LemonGuangya
import LemonNetwork

/// 诊断首页：网络自检与「诊断日志」的入口（从设置页进入）。
struct DiagnosticsToolsView: View {
    @Environment(SessionStore.self) private var session
    @State private var probeResult: String?
    @State private var probing = false
    @State private var deviceCodeProbe: String?

    var body: some View {
        Form {
            Section {
                Button {
                    Task { await runNetworkProbe() }
                } label: {
                    HStack {
                        Label("测试光鸭 API 连通性", systemImage: "network")
                        Spacer()
                        if probing {
                            ProgressView()
                        }
                    }
                }
                .disabled(probing)

                if let probeResult {
                    Text(probeResult)
                        .font(.footnote)
                        .foregroundStyle(probeResult.contains("✅") ? .green : .red)
                }

                Button {
                    Task { await probeDeviceCode() }
                } label: {
                    Label("测试扫码授权接口", systemImage: "qrcode")
                }
                if let deviceCodeProbe {
                    Text(deviceCodeProbe)
                        .font(.footnote)
                        .foregroundStyle(deviceCodeProbe.contains("✅") ? .green : .red)
                }
            } footer: {
                Text("两个测试各发出一次请求，用来判断本机网络能否访问光鸭的接口；测试结果不会包含账号信息。")
            }

            Section {
                NavigationLink {
                    DiagnosticsView()
                } label: {
                    Label("诊断日志", systemImage: "doc.text.magnifyingglass")
                }
            }
        }
        .navigationTitle("诊断")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 用一个故意无效的 token 请求 /user/me：
    /// - 401/117 → 网络可达（符合预期）
    /// - 传输错误 → 本机网络无法直连光鸭
    private func runNetworkProbe() async {
        probing = true
        probeResult = nil
        defer { probing = false }

        do {
            _ = try await session.auth.me(accessToken: "invalid-probe-token")
            probeResult = "⚠️ 返回了意外结果，但网络可达"
        } catch {
            if let guangya = error as? GuangyaError, guangya == .tokenExpired {
                probeResult = "✅ 网络可达光鸭 API（401 属预期：探测用 token 无效）"
            } else if let http = error as? HTTPError {
                probeResult = "❌ 网络无法访问光鸭 API：\(http.localizedDescription)"
            } else {
                probeResult = "❌ 网络异常：\(error.localizedDescription)"
            }
        }
    }

    /// 申请一次设备码（不轮询、不展示）：判断扫码登录的入口接口是否正常。
    private func probeDeviceCode() async {
        deviceCodeProbe = nil
        do {
            let code = try await session.auth.requestDeviceCode()
            deviceCodeProbe = "✅ 设备码接口正常（有效期 \(code.expiresIn)s / 轮询间隔 \(code.interval)s）"
        } catch {
            deviceCodeProbe = "❌ 设备码接口失败：\(error.localizedDescription)"
        }
    }
}

struct DiagnosticsView: View {
    @State private var entries: [DiagnosticEntry] = []
    @State private var exportURL: URL?
    @State private var showShare = false
    @State private var filter: Filter = .all
    @State private var showClearConfirm = false
    /// 被展开显示全文的日志条目
    @State private var expanded: Set<UUID> = []

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case errors = "错误"
        case warnings = "警告"

        var id: String { rawValue }
    }

    private var filteredEntries: [DiagnosticEntry] {
        switch filter {
        case .all: return entries
        case .errors: return entries.filter { $0.level.rawValue == "error" }
        case .warnings: return entries.filter { $0.level.rawValue == "warning" }
        }
    }

    var body: some View {
        List {
            Section("概览") {
                LabeledContent("日志", value: "\(entries.count) 条")
                LabeledContent("错误", value: "\(entries.filter { $0.level.rawValue == "error" }.count) 条")
                LabeledContent("启动耗时", value: AppMetrics.launchText)
                LabeledContent("内存占用", value: AppMetrics.memoryText)
                Button("复制最近错误") {
                    Task {
                        let list = await DiagnosticsCenter.shared.recent(limit: 200)
                        let body = list
                            .filter { $0.level.rawValue == "error" }
                            .map { "[\($0.category)] \($0.message)" }
                            .joined(separator: "\n")
                        UIPasteboard.general.string = metadataHeader() + "\n\n" + body
                    }
                }
            }

            Picker("筛选", selection: $filter) {
                ForEach(Filter.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            if filteredEntries.isEmpty {
                ContentUnavailableView("暂无日志", systemImage: "doc.text.magnifyingglass", description: Text("操作 App 后会在这里记录关键事件（已脱敏）。"))
            } else {
                ForEach(filteredEntries) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(entry.level.rawValue.uppercased())
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(color(for: entry.level))
                            Text(entry.category)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(entry.timestamp, style: .time)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.message)
                            .font(.caption.monospaced())
                            // 默认最多 3 行；点一下展开全文，再点收起
                            .lineLimit(expanded.contains(entry.id) ? nil : 3)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if expanded.contains(entry.id) {
                            expanded.remove(entry.id)
                        } else {
                            expanded.insert(entry.id)
                        }
                    }
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = "[\(entry.category)] \(entry.message)"
                        } label: {
                            Label("复制这条日志", systemImage: "doc.on.doc")
                        }
                    }
                }
            }
        }
        .navigationTitle("诊断日志")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        exportURL = await DiagnosticsCenter.shared.exportFile(header: metadataHeader())
                        showShare = exportURL != nil
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        let body = await DiagnosticsCenter.shared.summary(limit: 100)
                        UIPasteboard.general.string = metadataHeader() + "\n\n" + body
                    }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .accessibilityLabel("复制诊断摘要")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("清空", role: .destructive) {
                    showClearConfirm = true
                }
            }
        }
        .task { await reload() }
        .confirmationDialog("清空诊断日志？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                Task {
                    await DiagnosticsCenter.shared.clear()
                    expanded.removeAll()
                    entries = await DiagnosticsCenter.shared.recent(limit: 200)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("日志只保存在本机内存里，清空后无法恢复。排查问题时建议先导出再清空。")
        }
        .sheet(isPresented: $showShare) {
            if let exportURL {
                ShareSheet(items: [exportURL])
            }
        }
    }

    private func metadataHeader() -> String {
        let device = UIDevice.current
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return """
        App: LemonPlayer \(LemonCore.version) (\(LemonCore.build))
        System: \(device.systemName) \(device.systemVersion)
        Device: \(device.model) / \(device.machineIdentifier)
        Time: \(formatter.string(from: Date()))
        Launch: \(AppMetrics.launchText)
        Memory: \(AppMetrics.memoryText)
        """
    }

    private func reload() async {
        let list = await DiagnosticsCenter.shared.recent(limit: 200)
        entries = Array(list.reversed())
    }

    private func color(for level: DiagnosticLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private extension UIDevice {
    var machineIdentifier: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }
}
