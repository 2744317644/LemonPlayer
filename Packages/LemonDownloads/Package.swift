// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LemonDownloads",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "LemonDownloads", targets: ["LemonDownloads"])
    ],
    dependencies: [
        .package(path: "../LemonCore")
    ],
    targets: [
        .target(name: "LemonDownloads", dependencies: ["LemonCore"]),
        .testTarget(name: "LemonDownloadsTests", dependencies: ["LemonDownloads"])
    ]
)
