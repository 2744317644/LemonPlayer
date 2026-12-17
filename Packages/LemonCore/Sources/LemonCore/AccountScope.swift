import Foundation

/// 本地数据按账号隔离：登录后由 `SessionStore` 记录账号标识（OAuth 的 `sub`），
/// 各存储用 `AccountDefaults` / `directory` 生成本账号的命名空间；
/// 拿不到账号标识（旧登录态、接口未返回 sub）时沿用旧版未隔离的位置，保证升级后数据不丢。
public enum AccountScope {
    /// 旧版本（未按账号隔离）数据的命名空间标记。
    public static let legacy = "_legacy"
    public static let subjectDefaultsKey = "lemonplayer.account.subject"

    public static func currentSubject(defaults: UserDefaults = .standard) -> String {
        if let subject = defaults.string(forKey: subjectDefaultsKey), !subject.isEmpty {
            return subject
        }
        return legacy
    }

    /// 记录当前账号；传 nil 表示退出登录或无法识别，回到未隔离的命名空间。
    public static func setCurrentSubject(_ subject: String?, defaults: UserDefaults = .standard) {
        if let subject, let valid = sanitize(subject) {
            defaults.set(valid, forKey: subjectDefaultsKey)
        } else {
            defaults.removeObject(forKey: subjectDefaultsKey)
        }
    }

    /// 账号标识只保留 ASCII 字母、数字、`-`、`_`；为空时返回 nil。
    public static func sanitize(_ subject: String) -> String? {
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var result = ""
        for scalar in trimmed.unicodeScalars {
            let safe = scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_")
            result.append(safe ? Character(scalar) : "_")
        }
        return result
    }

    /// 账号级 UserDefaults key（base 是旧版本的 key，保持不变）。
    public static func userDefaultsKey(_ base: String, subject: String) -> String {
        "\(base).account.\(subject)"
    }

    /// 账号级文件目录：`<base>/Accounts/<subject>`；未隔离时就是 `base`。
    public static func directory(under base: URL, subject: String) -> URL {
        guard subject != legacy else { return base }
        return base
            .appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(subject, isDirectory: true)
    }

    /// 旧版本的数据文件在未隔离的位置：首次按账号访问时复制一份到账号目录（旧文件保留，便于回退）。
    /// 返回是否执行了复制。
    @discardableResult
    public static func adoptLegacyFile(
        _ fileName: String,
        from legacyDirectory: URL,
        to accountDirectory: URL
    ) -> Bool {
        guard legacyDirectory != accountDirectory else { return false }
        let fileManager = FileManager.default
        let target = accountDirectory.appendingPathComponent(fileName)
        guard !fileManager.fileExists(atPath: target.path) else { return false }
        let source = legacyDirectory.appendingPathComponent(fileName)
        guard fileManager.fileExists(atPath: source.path) else { return false }
        try? fileManager.createDirectory(at: accountDirectory, withIntermediateDirectories: true)
        do {
            try fileManager.copyItem(at: source, to: target)
            return true
        } catch {
            return false
        }
    }
}

/// 账号级 UserDefaults 读写：读的时候账号 key 没有值就回退到旧版未隔离的 key，
/// 写只写账号 key，删除时两个 key 一起清掉。
/// UserDefaults 本身线程安全；标记 Sendable 让各存储的 actor 初始化不需要跨执行域传递它。
public struct AccountDefaults: @unchecked Sendable {
    public let defaults: UserDefaults
    public let subject: String

    public init(defaults: UserDefaults = .standard, subject: String = AccountScope.currentSubject()) {
        self.defaults = defaults
        self.subject = subject
    }

    public var isScoped: Bool { subject != AccountScope.legacy }

    private func scopedKey(_ base: String) -> String {
        isScoped ? AccountScope.userDefaultsKey(base, subject: subject) : base
    }

    public func data(forKey base: String) -> Data? {
        if let data = defaults.data(forKey: scopedKey(base)) { return data }
        return isScoped ? defaults.data(forKey: base) : nil
    }

    public func string(forKey base: String) -> String? {
        if let string = defaults.string(forKey: scopedKey(base)) { return string }
        return isScoped ? defaults.string(forKey: base) : nil
    }

    public func stringArray(forKey base: String) -> [String]? {
        if let array = defaults.stringArray(forKey: scopedKey(base)) { return array }
        return isScoped ? defaults.stringArray(forKey: base) : nil
    }

    public func object(forKey base: String) -> Any? {
        if let object = defaults.object(forKey: scopedKey(base)) { return object }
        return isScoped ? defaults.object(forKey: base) : nil
    }

    public func set(_ value: Any?, forKey base: String) {
        guard let value else {
            removeObject(forKey: base)
            return
        }
        defaults.set(value, forKey: scopedKey(base))
    }

    public func removeObject(forKey base: String) {
        defaults.removeObject(forKey: scopedKey(base))
        if isScoped {
            defaults.removeObject(forKey: base)
        }
    }
}
