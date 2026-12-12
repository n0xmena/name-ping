// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NamePing",
    platforms: [.macOS("14.2")],
    targets: [
        .target(name: "NamePingCore"),
        .target(name: "NamePingAudio"),
        .target(name: "NamePingSpeech", dependencies: ["NamePingCore", "whisper"]),
        .executableTarget(name: "NamePing", dependencies: ["NamePingAudio", "NamePingCore", "NamePingSpeech"]),
        // Prebuilt whisper.cpp release (dynamic framework); SwiftPM downloads and verifies it.
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/v1.9.2/whisper-v1.9.2-xcframework.zip",
            checksum: "af74fed13ea7f2d5ca2a39d9f58ec177713fafd7cab63aef4e27b79f3ceca80b"
        ),
        .testTarget(name: "NamePingTests", dependencies: ["NamePingAudio", "NamePing", "NamePingCore", "NamePingSpeech"]),
        .testTarget(name: "NamePingCoreTests", dependencies: ["NamePingCore"]),
        .testTarget(name: "NamePingSpeechTests", dependencies: ["NamePingCore", "NamePingSpeech"]),
    ]
)
