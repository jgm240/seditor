// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SEditor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SEditor",
            path: "Sources/SEditor"
        )
    ]
)
