import SwiftUI
import WebKit

/// 网页登录留下的站点数据（cookie / localStorage）。
@MainActor
enum WebLoginSession {
    /// 退出登录时清除：否则下次点「网页登录」，轮询会立刻读到旧的 `credentials_*`，直接登回旧账号。
    static func clearStoredData() {
        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) { }
    }
}

/// App 内网页登录：加载光鸭官网登录页，用户在网页里完成登录（可过验证码），
/// 登录成功后官网 SDK 会把 credentials 写入 localStorage（key 以 `credentials_` 开头），
/// 这里轮询读取并自动完成 App 登录。
struct WebLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var message = "在网页中登录（手机验证码 / 密码），成功后自动返回 App"
    @State private var isFinishing = false
    @State private var loadFailed: String?
    /// 变了就重建 WKWebView，用于「重新加载」。
    @State private var reloadID = UUID()

    let onTokens: @MainActor (String, String) async -> TokenLoginResult

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if isFinishing { ProgressView() }
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.secondary.opacity(0.08))

                WebLoginWebView(
                    onCredentials: { accessToken, refreshToken in
                        guard !isFinishing else { return }
                        isFinishing = true
                        message = "已获取登录凭据，正在验证…"
                        Task {
                            let result = await onTokens(accessToken, refreshToken)
                            isFinishing = false
                            switch result {
                            case .success:
                                dismiss()
                            case .failed(let reason):
                                message = "登录失败：\(reason)"
                            case .unauthorized:
                                message = "凭据无效，请重新登录"
                            case .invalidCredentials:
                                message = "账号或密码错误"
                            case .invalidFormat:
                                message = "凭据格式异常，请重试"
                            case .verificationRequired:
                                message = "需要安全验证，请在网页中完成验证"
                            }
                        }
                    },
                    onLoadFailed: { text in
                        loadFailed = text
                    }
                )
                .id(reloadID)
                // 加载失败时是白屏：盖一层提示和重试按钮
                .overlay {
                    if let loadFailed {
                        VStack(spacing: 10) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.title)
                                .foregroundStyle(.secondary)
                            Text("网页加载失败")
                                .font(.headline)
                            Text(loadFailed)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("重新加载") {
                                // 这里的 loadFailed 是 if let 解包出来的常量，要改的是状态本身
                                self.loadFailed = nil
                                reloadID = UUID()
                            }
                            .buttonStyle(.lemonProminent)
                        }
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
            .navigationTitle("网页登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        loadFailed = nil
                        message = "正在重新加载网页…"
                        reloadID = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("重新加载")
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

private struct WebLoginWebView: UIViewRepresentable {
    let onCredentials: (String, String) -> Void
    let onLoadFailed: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCredentials: onCredentials, onLoadFailed: onLoadFailed)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // 不持久化站点数据：每次打开都是干净的会话，不会带着上次登录的 cookie 进来
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.installProgressView(on: webView)

        // 官网登录页（路由是 /oauth/login；/login 会落到营销首页）
        if let url = URL(string: "https://www.guangyapan.com/oauth/login") {
            webView.load(URLRequest(url: url))
        }
        context.coordinator.startPolling(webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onCredentials: (String, String) -> Void
        private let onLoadFailed: (String) -> Void
        // Swift 6 的 deinit 是 nonisolated，Timer / KVO 非 Sendable，需要显式标注
        nonisolated(unsafe) private var timer: Timer?
        nonisolated(unsafe) private var progressObservation: NSKeyValueObservation?
        private var finished = false
        /// 只在主线程访问
        private var progressView: UIProgressView?

        init(onCredentials: @escaping (String, String) -> Void, onLoadFailed: @escaping (String) -> Void) {
            self.onCredentials = onCredentials
            self.onLoadFailed = onLoadFailed
        }

        deinit {
            timer?.invalidate()
        }

        /// 顶部细进度条：官网首屏较慢，没有进度会以为页面卡住了。
        @MainActor
        func installProgressView(on webView: WKWebView) {
            let progress = UIProgressView(progressViewStyle: .bar)
            progress.trackTintColor = .clear
            progress.progressTintColor = UIColor(AppColors.accent)
            progress.frame = CGRect(x: 0, y: 0, width: max(webView.bounds.width, 320), height: 2)
            progress.autoresizingMask = [.flexibleWidth]
            progress.isHidden = true
            webView.addSubview(progress)
            progressView = progress
            progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, change in
                let value = change.newValue ?? 0
                Task { @MainActor in self?.updateProgress(value) }
            }
        }

        @MainActor
        private func updateProgress(_ value: Double) {
            guard let progressView else { return }
            progressView.isHidden = value >= 1
            progressView.frame = CGRect(x: 0, y: 0, width: progressView.superview?.bounds.width ?? 0, height: 2)
            progressView.setProgress(Float(value), animated: true)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            reportFailure(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            reportFailure(error)
        }

        private func reportFailure(_ error: Error) {
            // 用户主动取消的加载（点击了别的链接）不算失败
            let nsError = error as NSError
            guard nsError.code != NSURLErrorCancelled else { return }
            finished = true
            timer?.invalidate()
            onLoadFailed(error.localizedDescription)
        }

        func startPolling(_ webView: WKWebView) {
            timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self, weak webView] _ in
                guard let self, let webView else { return }
                self.scanLocalStorage(webView)
            }
        }

        /// 读取 localStorage 里 `credentials_*` 的 JSON，找 access_token / refresh_token。
        private func scanLocalStorage(_ webView: WKWebView) {
            guard !finished else { return }
            let script = """
            (function(){
              var out = {};
              for (var i = 0; i < localStorage.length; i++) {
                var k = localStorage.key(i);
                if (k && k.indexOf('credentials_') === 0) {
                  out[k] = localStorage.getItem(k);
                }
              }
              return JSON.stringify(out);
            })()
            """
            webView.evaluateJavaScript(script) { [weak self] result, _ in
                guard let self, !self.finished else { return }
                guard let string = result as? String,
                      let data = string.data(using: .utf8),
                      let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
                    return
                }
                for (_, value) in dict {
                    guard let valueData = value.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: valueData) as? [String: Any] else {
                        continue
                    }
                    guard let access = object["access_token"] as? String, !access.isEmpty else {
                        continue
                    }
                    let refresh = object["refresh_token"] as? String ?? ""
                    self.finished = true
                    self.timer?.invalidate()
                    self.onCredentials(access, refresh)
                    return
                }
            }
        }
    }
}
