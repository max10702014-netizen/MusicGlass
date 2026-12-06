// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "MusicGlass",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "MusicGlass",
            path: "Sources/MusicGlass",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
