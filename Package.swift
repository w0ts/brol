// swift-tools-version:6.2
import PackageDescription

/// One library per module, each in its own folder, so that work on one module never touches another.
let modules = ["MicMute", "Launcher", "ClaudeVoice", "Widgets", "Windows", "Clipboard", "MiddleClick"]

/// What a module needs besides BrolKit: the logic it takes from a submodule in Vendor/.
let extraDependencies: [String: [Target.Dependency]] = ["Launcher": ["CapsCanaveralCore"]]

/// Folders of a module that belong to an app extension or a helper, built by the Xcode project instead.
let excludedSources: [String: [String]] = ["ClaudeVoice": ["Marker"]]

/// Modules built from sources written for Swift 5 mode.
let swift5Modules: Set<String> = ["ClaudeVoice", "Widgets"]

let package = Package(
    name: "BrolKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "BrolModules", targets: ["BrolKit"] + modules)],
    targets: [
        .target(name: "BrolKit"),
        .testTarget(name: "BrolKitTests", dependencies: ["BrolKit"]),
        .target(name: "CapsCanaveralCore", path: "Vendor/caps-canaveral/Sources/CapsCanaveralCore"),
        .testTarget(name: "LauncherTests", dependencies: ["Launcher", "CapsCanaveralCore"]),
        .testTarget(name: "ClaudeVoiceTests", dependencies: ["ClaudeVoice"]),
        .testTarget(name: "WidgetsTests", dependencies: ["Widgets"]),
    ] + modules.map {
        .target(
            name: $0, dependencies: ["BrolKit"] + (extraDependencies[$0] ?? []), path: "Modules/\($0)",
            exclude: excludedSources[$0] ?? [],
            swiftSettings: swift5Modules.contains($0) ? [.swiftLanguageMode(.v5)] : []
        )
    }
)
