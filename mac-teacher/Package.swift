// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SEditorTeacher",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "SEditorTeacher", path: "Sources/SEditorTeacher")]
)
