import Foundation
import LemonNetwork

/// 光鸭云盘账户域客户端：设备码扫码登录、token 刷新、用户信息探针。
public struct GuangyaAuthClient: Sendable {
    public static let clientID = "aMe-8VSlkrbQXpUR"
    public static let accountBaseURL = URL(string: "https://account.guangyapan.com")!

    private let http: HTTPClient
    private let identity: DeviceIdentity

    public init(http: HTTPClient = HTTPClient(), identity: DeviceIdentity = .random()) {
        self.http = http
        self.identity = identity
    }

    // MARK: - 账号域请求头（字段名来自社区实现，已逐项核对）

    private var accountHeaders: [String: String] {
        [
            "Content-Type": "application/json",
            "x-client-version": "0.0.1",
            "x-sdk-version": "9.0.2",
            "x-protocol-version": "301",
            "x-device-model": "chrome%2F147.0.0.0",
            "x-device-name": "PC-Chrome",
            "x-device-sign": identity.sign,
            "x-os-version": "Win32",
            "x-platform-version": "1",
            "x-provider-name": "NONE",
            "x-net-work-type": "NONE",
            "x-device-id": identity.deviceID,
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36"
        ]
    }

    // MARK: - ① 申请设备码

    public func requestDeviceCode() async throws -> DeviceCode {
        struct Body: Encodable {
            let scope = "user"
            let clientID = GuangyaAuthClient.clientID

            enum CodingKeys: String, CodingKey {
                case scope
                case clientID = "client_id"
            }
        }

        let request = try HTTPRequest.json(
            url: Self.accountBaseURL.appendingPathComponent("v1/auth/device/code"),
            headers: accountHeaders,
            body: Body()
        )
        let response = try await http.send(request)
        guard response.isSuccess else {
            throw GuangyaError.requestFailed(
                statusCode: response.statusCode,
                message: Self.message(from: response.data)
            )
        }
        return try response.decode(DeviceCode.self)
    }

    // MARK: - ② 轮询（未扫码时服务端返回 HTTP 400）

    public func poll(deviceCode: String) async throws -> DevicePollResult {
        struct Body: Encodable {
            let grantType = "urn:ietf:params:oauth:grant-type:device_code"
            let deviceCode: String
            let clientID = GuangyaAuthClient.clientID

            enum CodingKeys: String, CodingKey {
                case grantType = "grant_type"
                case deviceCode = "device_code"
                case clientID = "client_id"
            }
        }

        let request = try HTTPRequest.json(
            url: Self.accountBaseURL.appendingPathComponent("v1/auth/token"),
            headers: accountHeaders,
            body: Body(deviceCode: deviceCode)
        )
        let response = try await http.send(request)
        return DevicePollResult.decode(data: response.data, statusCode: response.statusCode)
    }

    // MARK: - ③ 账号密码登录（/v1/auth/signin，字段：client_id + username + password）

    public func signin(username: String, password: String) async throws -> TokenBundle {
        struct Body: Encodable {
            let clientID = GuangyaAuthClient.clientID
            let username: String
            let password: String

            enum CodingKeys: String, CodingKey {
                case clientID = "client_id"
                case username
                case password
            }
        }

        let request = try HTTPRequest.json(
            url: Self.accountBaseURL.appendingPathComponent("v1/auth/signin"),
            headers: accountHeaders,
            body: Body(username: username, password: password)
        )
        let response = try await http.send(request)
        guard response.isSuccess else {
            throw Self.signinError(
                statusCode: response.statusCode,
                message: Self.message(from: response.data)
            )
        }
        return try TokenBundle.decodeLenient(from: response.data)
    }

    /// 登录接口的错误映射（纯函数，可单测）：
    /// 4022 = invalid_account_or_password；`verification failed` 是验证码校验失败，不是密码错误。
    public static func signinError(statusCode: Int, message: String) -> GuangyaError {
        let lowered = message.lowercased()
        if lowered.contains("invalid_account_or_password") {
            return .api(code: 4022, message: "账号或密码错误")
        }
        if lowered.contains("verification") || lowered.contains("captcha") {
            return .verificationRequired
        }
        return .requestFailed(statusCode: statusCode, message: message)
    }

    // MARK: - ④ 刷新 token（refresh_token 可能轮换，必须回存）

    public func refresh(refreshToken: String) async throws -> TokenBundle {
        struct Body: Encodable {
            let grantType = "refresh_token"
            let refreshToken: String
            let clientID = GuangyaAuthClient.clientID

            enum CodingKeys: String, CodingKey {
                case grantType = "grant_type"
                case refreshToken = "refresh_token"
                case clientID = "client_id"
            }
        }

        var headers = accountHeaders
        headers["x-action"] = "401"
        headers["x-client-id"] = Self.clientID

        let request = try HTTPRequest.json(
            url: Self.accountBaseURL.appendingPathComponent("v1/auth/token"),
            headers: headers,
            body: Body(refreshToken: refreshToken)
        )
        // 刷新 token 不重试：refresh_token 可能轮换，响应丢失后重放旧 token 会把新 token 顶掉
        let response = try await http.send(request, retryPolicy: .none)
        guard response.isSuccess else {
            throw response.statusCode == 401
                ? GuangyaError.tokenExpired
                : GuangyaError.requestFailed(statusCode: response.statusCode, message: "HTTP \(response.statusCode)")
        }
        return try response.decode(TokenBundle.self)
    }

    // MARK: - ④ 用户信息（token 有效性探针）

    public func me(accessToken: String) async throws -> UserMe {
        var headers = accountHeaders
        headers["Authorization"] = "Bearer \(accessToken)"

        let request = HTTPRequest(
            url: Self.accountBaseURL.appendingPathComponent("v1/user/me"),
            method: "GET",
            headers: headers
        )
        let response = try await http.send(request)
        guard response.isSuccess else {
            // 429/5xx 不代表 token 失效，交给上层按网络问题处理
            throw response.statusCode == 401
                ? GuangyaError.tokenExpired
                : GuangyaError.requestFailed(statusCode: response.statusCode, message: "HTTP \(response.statusCode)")
        }
        return try response.decode(UserMe.self)
    }

    private static func message(from data: Data) -> String {
        struct Envelope: Decodable {
            let error: String?
            let errorDescription: String?
            enum CodingKeys: String, CodingKey {
                case error
                case errorDescription = "error_description"
            }
        }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            return "未知错误"
        }
        return envelope.errorDescription ?? envelope.error ?? "未知错误"
    }
}

public enum GuangyaError: Error, Equatable, Sendable {
    case requestFailed(statusCode: Int, message: String)
    case api(code: Int, message: String)
    case tokenExpired
    case unauthorized
    /// 登录需要验证码 / 安全验证（账号密码登录无法完成，应改用网页登录）。
    case verificationRequired

    public var localizedDescription: String {
        switch self {
        case .requestFailed(let statusCode, let message):
            return "请求失败（HTTP \(statusCode)）：\(message)"
        case .api(let code, let message):
            return "接口错误（\(code)）：\(message)"
        case .tokenExpired:
            return "登录已过期，请重新扫码"
        case .unauthorized:
            return "未授权"
        case .verificationRequired:
            return "需要安全验证，请改用网页登录"
        }
    }
}
