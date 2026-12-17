// swift-tools-version: 6.0
import PackageDescription

// Security 框架（Keychain）只在 Darwin 上存在；Linux 上只编译与测试其余存储
#if os(macOS) || os(iOS)
let keychainLinker: [LinkerSetting] = [.linkedFramework("Security")]
#else
let keychainLinker: [LinkerSetting] = []
#endif

let package = Package(
    name: "LemonPersistence",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "LemonPersistence", targets: ["LemonPersistence"])
    ],
    dependencies: [
        .package(path: "../LemonCore"),
        .package(path: "../LemonPlayback"),
        .package(path: "../LemonSubtitle")
    ],
    targets: [
        .target(
            name: "LemonPersistence",
            dependencies: ["LemonCore", "LemonPlayback", "LemonSubtitle"],
            linkerSettings: keychainLinker
        ),
        .testTarget(name: "LemonPersistenceTests", dependencies: ["LemonPersistence"])
    ]
)
