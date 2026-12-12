// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NamePing",
    platforms: [.macOS("14.2")],
    targets: [
        .target(name: "NamePingCore"),
        .executableTarget(name: "NamePing", dependencies: ["NamePingCore"]),
        .testTarget(name: "NamePingCoreTests", dependencies: ["NamePingCore"]),
    ]
)
