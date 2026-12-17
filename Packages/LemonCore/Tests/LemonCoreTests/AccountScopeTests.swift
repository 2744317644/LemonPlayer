import XCTest
@testable import LemonCore

final class AccountScopeTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let name = "account-scope-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testSanitizeKeepsOnlySafeCharacters() {
        XCTAssertEqual(AccountScope.sanitize("user-123_abc"), "user-123_abc")
        XCTAssertEqual(AccountScope.sanitize("  "), nil)
        XCTAssertEqual(AccountScope.sanitize(""), nil)
        // 非法字符逐个替换成下划线，不会拼出路径分隔符
        XCTAssertEqual(AccountScope.sanitize("../a b"), "___a_b")
        XCTAssertFalse(AccountScope.sanitize("a/b\\c")!.contains("/"))
    }

    func testCurrentSubjectFallsBackToLegacy() {
        let defaults = makeDefaults()
        XCTAssertEqual(AccountScope.currentSubject(defaults: defaults), AccountScope.legacy)
        AccountScope.setCurrentSubject("user-1", defaults: defaults)
        XCTAssertEqual(AccountScope.currentSubject(defaults: defaults), "user-1")
        // 无法识别的账号标识：回到未隔离命名空间
        AccountScope.setCurrentSubject(nil, defaults: defaults)
        XCTAssertEqual(AccountScope.currentSubject(defaults: defaults), AccountScope.legacy)
    }

    func testScopedDirectory() {
        let base = URL(fileURLWithPath: "/tmp/LemonPlayer")
        XCTAssertEqual(
            AccountScope.directory(under: base, subject: "u1").path,
            "/tmp/LemonPlayer/Accounts/u1"
        )
        XCTAssertEqual(AccountScope.directory(under: base, subject: AccountScope.legacy), base)
    }

    func testAccountDefaultsFallsBackToLegacyThenWritesScoped() {
        let defaults = makeDefaults()
        let legacy = AccountDefaults(defaults: defaults, subject: AccountScope.legacy)
        legacy.set(Data("old".utf8), forKey: "lemon.progress")
        legacy.set(["a", "b"], forKey: "lemon.hidden")

        let scoped = AccountDefaults(defaults: defaults, subject: "u1")
        // 账号 key 还没有值：读旧数据
        XCTAssertEqual(scoped.data(forKey: "lemon.progress"), Data("old".utf8))
        XCTAssertEqual(scoped.stringArray(forKey: "lemon.hidden"), ["a", "b"])
        // 写只落到账号 key，旧 key 不动
        scoped.set(Data("new".utf8), forKey: "lemon.progress")
        XCTAssertEqual(scoped.data(forKey: "lemon.progress"), Data("new".utf8))
        XCTAssertEqual(legacy.data(forKey: "lemon.progress"), Data("old".utf8))
        // 另一个账号读不到别人的数据
        let other = AccountDefaults(defaults: defaults, subject: "u2")
        XCTAssertNotEqual(other.data(forKey: "lemon.progress"), Data("new".utf8))
        // 删除时两个 key 一起清
        scoped.removeObject(forKey: "lemon.hidden")
        XCTAssertNil(scoped.stringArray(forKey: "lemon.hidden"))
    }

    func testAdoptLegacyFileCopiesOnce() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("account-adopt-\(UUID().uuidString)", isDirectory: true)
        let legacyDirectory = root.appendingPathComponent("legacy", isDirectory: true)
        let accountDirectory = root.appendingPathComponent("account", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDirectory, withIntermediateDirectories: true)
        try Data("cache".utf8).write(to: legacyDirectory.appendingPathComponent("library.json"))

        XCTAssertTrue(AccountScope.adoptLegacyFile("library.json", from: legacyDirectory, to: accountDirectory))
        XCTAssertEqual(try Data(contentsOf: accountDirectory.appendingPathComponent("library.json")), Data("cache".utf8))
        // 已有账号数据时不再覆盖
        try Data("mine".utf8).write(to: accountDirectory.appendingPathComponent("library.json"))
        XCTAssertFalse(AccountScope.adoptLegacyFile("library.json", from: legacyDirectory, to: accountDirectory))
        XCTAssertEqual(try Data(contentsOf: accountDirectory.appendingPathComponent("library.json")), Data("mine".utf8))
        // 旧文件不存在时什么都不做
        XCTAssertFalse(AccountScope.adoptLegacyFile("missing.json", from: legacyDirectory, to: accountDirectory))
        try? FileManager.default.removeItem(at: root)
    }
}
