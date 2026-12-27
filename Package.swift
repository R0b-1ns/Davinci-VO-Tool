// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VO",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "VOCore"),
        .executableTarget(name: "VO", dependencies: ["VOCore"]),
        .testTarget(name: "VOCoreTests", dependencies: ["VOCore"]),
    ],
    swiftLanguageModes: [.v5]
)
