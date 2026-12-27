// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VO",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "VO"),
    ],
    swiftLanguageModes: [.v5]
)
