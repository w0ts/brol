// swift-tools-version:6.2
import PackageDescription

/// One library per module, each in its own folder, so that work on one module never touches another.
let modules = ["MicMute", "Launcher", "ClaudeVoice", "Widgets", "Windows", "Clipboard", "MiddleClick"]

let package = Package(
    name: "BrolKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "BrolModules", targets: ["BrolKit"] + modules)],
    targets: [
        .target(name: "BrolKit"),
        .testTarget(name: "BrolKitTests", dependencies: ["BrolKit"]),
        .testTarget(name: "MiddleClickTests", dependencies: ["MiddleClick"]),
        .testTarget(name: "MicMuteTests", dependencies: ["MicMute"]),
    ] + modules.map { .target(name: $0, dependencies: ["BrolKit"], path: "Modules/\($0)") }
)
