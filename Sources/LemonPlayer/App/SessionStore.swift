import Foundation
import Observation
import LemonCore
import LemonDownloads
import LemonGuangya
import LemonNetwork
import LemonPersistence

/// 登录结果（UI 据此给出具体原因）。
enum TokenLoginResult: Equatable {
    case success(String)
    case invalidFormat
    case invalidCredentials
    case unauthorized
    /// 账号密码登录需要验证码 / 安全验证：只能改用网页登录
    case verificationRequired
    case failed(String)
}

/// 登录态与依赖装配。App 内唯一持有 `GuangyaAuthClient` / `TokenStore` 的地方。
@MainActor
@Observable
final class SessionStore {
    enum State: Equatable {
        case checking
        case loggedOut
        case loggedIn(subject: String)
        case failed(String)
    }

    private(set) var state: State = .checking

    let auth: GuangyaAuthClient
    let identity: DeviceIdentity
    private let tokens: TokenStore
    /// Keychain 写入失败时的内存兜底（侧载环境偶发），保证本次会话可用。
    @ObservationIgnored private var volatileCredentials: Credentials?
    @ObservationIgnored private var refreshTask: Task<String, Error>?
    /// 每次新建/作废刷新任务递增；任务结束时只有「还是最新那个」才清掉 refreshTask
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var isRestoring = false

    init(
        auth: GuangyaAuthClient? = nil,
        tokens: TokenStore = TokenStore(),
        identity: DeviceIdentity = SessionStore.loadOrCreateIdentity()
    ) {
        self.identity = identity
        self.tokens = tokens
        self.auth = auth ?? GuangyaAuthClient(identity: identity)
    }

    /// 冷启动：恢复登录态，token 过期则静默刷新。
    func restore() async {
        // 「重试」按钮会再次调用，同时 .checking 分支的 .task 也会调用：只允许一个在跑，
        // 否则两个刷新请求会互相顶掉轮换中的 refresh_token
        guard !isRestoring else { return }
        isRestoring = true
        defer { isRestoring = false }

        state = .checking
        do {
            let stored: Credentials?
            do {
                stored = try await tokens.load()
            } catch {
                // Keychain 暂时不可读（如解锁前后台启动）：保留登录态让用户重试，而不是当作未登录
                await DiagnosticsCenter.shared.log(.warning, "auth", "Keychain 读取失败：\(error.localizedDescription)")
                state = .failed("读取登录信息失败，请稍后重试")
                return
            }
            guard var credentials = stored ?? volatileCredentials else {
                state = .loggedOut
                return
            }
            volatileCredentials = credentials
            if credentials.isExpired() {
                let refreshed = try await auth.refresh(refreshToken: credentials.refreshToken)
                credentials = Credentials(
                    accessToken: refreshed.accessToken,
                    refreshToken: refreshed.refreshToken,
                    expiresAt: Date().addingTimeInterval(TimeInterval(refreshed.expiresIn)),
                    subject: refreshed.subject ?? credentials.subject
                )
                try? await tokens.save(credentials)
                volatileCredentials = credentials
            }
            // 本地数据（媒体库、进度、下载）按账号隔离
            await adoptAccount(credentials.subject)
            state = .loggedIn(subject: credentials.subject ?? "已登录")
        } catch {
            // 刷新失败：区分「登录态失效」与「网络异常」，后者保留 token 以便重试。
            let lemon = LemonError.wrap(error)
            await DiagnosticsCenter.shared.log(lemon, category: "auth")
            if let guangya = error as? GuangyaError, guangya.isAuthFailure {
                // 登录态已失效：清掉 Keychain 里的旧 token，否则每次启动都会再拿它请求一次
                volatileCredentials = nil
                try? await tokens.clear()
                state = .loggedOut
            } else {
                state = .failed(lemon.errorDescription ?? "登录状态恢复失败，请检查网络后重试")
            }
        }
    }

    func completeLogin(_ bundle: TokenBundle) async {
        cancelPendingRefresh()
        let credentials = Credentials(
            accessToken: bundle.accessToken,
            refreshToken: bundle.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(bundle.expiresIn)),
            subject: bundle.subject
        )
        volatileCredentials = credentials
        do {
            try await tokens.save(credentials)
        } catch {
            // 侧载/描述文件异常时 Keychain 可能不可写：本次会话先用内存凭据
            Task { await DiagnosticsCenter.shared.log(.warning, "auth", "Keychain 写入失败，使用内存凭据：\(error.localizedDescription)") }
        }
        await adoptAccount(credentials.subject)
        state = .loggedIn(subject: credentials.subject ?? "已登录")
    }

    func logout() async {
        // 作废进行中的刷新，否则它会用旧账号的 token 覆盖刚清掉的登录态
        cancelPendingRefresh()
        volatileCredentials = nil
        try? await tokens.clear()
        // 网页登录用的 cookie / localStorage 也要清掉：否则下次点「网页登录」会直接登回旧账号
        WebLoginSession.clearStoredData()
        await adoptAccount(nil)
        state = .loggedOut
    }

    /// 网页登录抓到的 token 直接落库（refresh_token 可用时保存）。
    func loginWithTokens(accessToken: String, refreshToken: String, subject: String? = nil) async -> TokenLoginResult {
        var resolvedSubject = subject
        do {
            resolvedSubject = try await auth.me(accessToken: accessToken).subject
        } catch {
            Task {
                await DiagnosticsCenter.shared.log(
                    .warning,
                    "auth",
                    "网页登录 /user/me 探测失败（继续登录）：\(error.localizedDescription)"
                )
            }
        }
        cancelPendingRefresh()
        let credentials = Credentials(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: Date().addingTimeInterval(3600),
            subject: resolvedSubject
        )
        volatileCredentials = credentials
        try? await tokens.save(credentials)
        await adoptAccount(resolvedSubject)
        state = .loggedIn(subject: resolvedSubject ?? "已登录")
        Task { await DiagnosticsCenter.shared.log(.info, "auth", "网页登录成功") }
        return .success(resolvedSubject ?? "已登录")
    }

    /// 账号密码登录：/v1/auth/signin → token → /user/me 探针 → 落库。
    func signin(username: String, password: String) async -> TokenLoginResult {
        do {
            let bundle = try await auth.signin(username: username, password: password)

            // 探针失败不阻断：token 可能对 /user/me 不可见，但文件接口仍可用
            var subject: String? = bundle.subject
            do {
                subject = try await auth.me(accessToken: bundle.accessToken).subject
            } catch {
                Task {
                    await DiagnosticsCenter.shared.log(
                        .warning,
                        "auth",
                        "signin 后 /user/me 探测失败（继续登录）：\(error.localizedDescription)"
                    )
                }
            }

            cancelPendingRefresh()
            let credentials = Credentials(
                accessToken: bundle.accessToken,
                refreshToken: bundle.refreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(bundle.expiresIn)),
                subject: subject
            )
            volatileCredentials = credentials
            try? await tokens.save(credentials)
            await adoptAccount(subject)
            state = .loggedIn(subject: subject ?? "已登录")
            Task {
                await DiagnosticsCenter.shared.log(
                    .info,
                    "auth",
                    "账号密码登录成功（token \(bundle.accessToken.count) 字符，refresh \(bundle.refreshToken.isEmpty ? "无" : "有")）"
                )
            }
            return .success(subject ?? "已登录")
        } catch {
            Task { await DiagnosticsCenter.shared.log(.error, "auth", "账号密码登录失败：\(error.localizedDescription)") }
            if let guangya = error as? GuangyaError {
                switch guangya {
                case .tokenExpired, .unauthorized:
                    return .unauthorized
                case .api(let code, _) where code == 4022:
                    return .invalidCredentials
                case .verificationRequired:
                    // 验证码校验失败不是密码错误：提示改用网页登录
                    return .verificationRequired
                default:
                    return .failed(guangya.localizedDescription)
                }
            }
            return .failed(error.localizedDescription)
        }
    }

    /// 有效 access_token；过期时自动刷新（single-flight，避免并发互踢 refresh_token）。
    func validAccessToken() async throws -> String {
        guard let credentials = await currentCredentials() else {
            throw GuangyaError.unauthorized
        }
        if !credentials.isExpired() {
            return credentials.accessToken
        }
        return try await refreshAccessToken()
    }

    /// 当前凭据：内存里的永远是本进程最新的（Keychain 写入失败时磁盘上还是旧 token），优先用它。
    private func currentCredentials() async -> Credentials? {
        if let volatile = volatileCredentials {
            return volatile
        }
        return try? await tokens.load()
    }

    /// 带「401/117 自动重登一次」的调用入口：业务只关心成功结果。
    /// 刷新失败会置为登出并抛出未授权错误。
    func authorized<T>(_ operation: (String) async throws -> T) async throws -> T {
        let token = try await validAccessToken()
        do {
            return try await operation(token)
        } catch {
            guard let guangya = error as? GuangyaError, guangya.isAuthFailure else {
                throw error
            }
            let status = guangya.statusCode ?? 401
            await DiagnosticsCenter.shared.log(
                LemonError.unauthorized(
                    statusCode: status,
                    message: guangya.localizedDescription
                ),
                category: "auth"
            )
            do {
                _ = try await refreshAccessToken()
            } catch {
                // 只有鉴权失败才登出；网络异常/限流时保留登录态，把原始错误抛给调用方
                if Self.isAuthFailure(error) {
                    state = .loggedOut
                    throw LemonError.unauthorized(statusCode: status, message: "登录已过期，请重新登录")
                }
                throw error
            }
            let refreshed = try await validAccessToken()
            return try await operation(refreshed)
        }
    }

    private static func isAuthFailure(_ error: Error) -> Bool {
        (error as? GuangyaError)?.isAuthFailure == true
    }

    private func cancelPendingRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        refreshGeneration += 1
    }

    @discardableResult
    func refreshAccessToken() async throws -> String {
        if let existing = refreshTask {
            return try await existing.value
        }

        refreshGeneration += 1
        let generation = refreshGeneration
        let task = Task { [self] () throws -> String in
            guard let credentials = await currentCredentials() else {
                throw GuangyaError.unauthorized
            }
            let refreshed = try await auth.refresh(refreshToken: credentials.refreshToken)
            try Task.checkCancellation()
            let newCredentials = Credentials(
                accessToken: refreshed.accessToken,
                refreshToken: refreshed.refreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(refreshed.expiresIn)),
                subject: refreshed.subject ?? credentials.subject
            )
            try? await tokens.save(newCredentials)
            volatileCredentials = newCredentials
            await adoptAccount(newCredentials.subject)
            return newCredentials.accessToken
        }
        refreshTask = task

        do {
            let token = try await task.value
            // 期间可能已经被 logout / 重新登录作废并换了新任务：只有「还是最新那个」才清
            if generation == refreshGeneration {
                refreshTask = nil
            }
            state = .loggedIn(subject: volatileCredentials?.subject ?? "已登录")
            return token
        } catch {
            if generation == refreshGeneration {
                refreshTask = nil
            }
            // 网络异常、限流、5xx 都会走到这里：不能把用户踢回登录页
            if Self.isAuthFailure(error) {
                state = .loggedOut
            }
            throw error
        }
    }

    /// 记录当前账号，并让下载记录/目录切换到该账号（同一次运行里换账号登录时，下载列表不能还停留在上一个账号）。
    private func adoptAccount(_ subject: String?) async {
        AccountScope.setCurrentSubject(subject)
        await DownloadManager.shared.useAccount(AccountScope.currentSubject())
    }

    private nonisolated static func loadOrCreateIdentity() -> DeviceIdentity {
        let key = "guangya.device.identity"
        if let data = UserDefaults.standard.data(forKey: key),
           let identity = try? JSONDecoder().decode(DeviceIdentity.self, from: data) {
            return identity
        }
        let identity = DeviceIdentity.random()
        if let data = try? JSONEncoder().encode(identity) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return identity
    }
}
