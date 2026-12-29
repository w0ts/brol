// swift-tools-version:6.2
import Foundation
import PackageDescription

/// Modules that are one plain target each, in `Modules/<Name>/`. Windows and Clipboard are declared below.
let modules = ["MicMute", "Launcher", "ClaudeVoice", "Widgets", "MiddleClick", "Logitech", "Gestures", "Backups", "Cleanup", "Monitor", "DarkMode", "Murmuration"]

/// What a module needs besides BrolKit: the logic it takes from a submodule in Vendor/.
let extraDependencies: [String: [Target.Dependency]] = [
    "Launcher": ["CapsCanaveralCore"],
    "Murmuration": [.product(name: "MirrorKit", package: "MirrorKit")],
]

/// Folders of a module that belong to an app extension or a helper, built by the Xcode project instead.
let excludedSources: [String: [String]] = ["ClaudeVoice": ["Marker"], "Logitech": ["Logitech-NOTICE.txt"], "Monitor": ["Monitor-NOTICE.txt"]]

/// Modules built from sources written for Swift 5 mode.
let swift5Modules: Set<String> = ["ClaudeVoice", "Widgets"]

// MARK: - Windows (Rectangle)

/// Rectangle's sources from the submodule (`Modules/Windows/Core/Rectangle` links to them), without
/// what only an app target can take; the resources go into Brol.app itself (project.yml), where
/// upstream looks for them.
let rectangleResources = [
    "AppIcon.icon", "Assets.xcassets", "Base.lproj", "mul.lproj", "Localizable.xcstrings", "Info.plist",
    "InternetAccessPolicy.plist", "Rectangle.entitlements", "RectangleRelease.entitlements",
    "Rectangle-Bridging-Header.h", "Logging/LogViewer.storyboard", "Popover/MessageView.xib",
]

let windowsTargets: [Target] = [
    .target(name: "CRectangleShim", path: "Modules/Windows/CShim"),
    .target(name: "RectangleUpstream", dependencies: ["MASShortcut"], path: "Modules/Windows/Upstream",
            swiftSettings: [.swiftLanguageMode(.v5)]),
    .target(
        name: "Rectangle",
        dependencies: ["MASShortcut", "CRectangleShim", "RectangleUpstream"],
        path: "Modules/Windows/Core",
        exclude: rectangleResources.map { "Rectangle/\($0)" },
        swiftSettings: [.swiftLanguageMode(.v5), .define("RECTANGLE_EMBEDDED")]
    ),
    .target(name: "Windows", dependencies: ["BrolKit", "Rectangle"], path: "Modules/Windows/Module"),
    .testTarget(name: "WindowsTests", dependencies: ["Windows", "Rectangle", "MASShortcut"]),
]

// MARK: - Clipboard (Maccy)

/// Every `*.lproj` below Maccy's sources, relative to the Clipboard target.
let maccyLocalizations: [String] = {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Vendor/Maccy/Maccy").path
    let found = FileManager.default.enumerator(atPath: root)?.compactMap { $0 as? String } ?? []
    return found.filter { $0.hasSuffix(".lproj") }.map { "Upstream/\($0)" }
}()

/// Clipboard compiles Maccy's sources in place (Modules/Clipboard/Upstream links to the submodule), with the
/// versions and the concurrency settings of Maccy's own project. See docs/maccy.md.
let maccyPackages: [(url: String, version: Version, product: String, package: String)] = [
    ("https://github.com/sindresorhus/Defaults", "9.0.9", "Defaults", "Defaults"),
    ("https://github.com/krisk/fuse-swift", "1.4.0", "Fuse", "fuse-swift"),
    ("https://github.com/sindresorhus/KeyboardShortcuts", "3.1.0", "KeyboardShortcuts", "KeyboardShortcuts"),
    ("https://github.com/apple/swift-log", "1.15.1", "Logging", "swift-log"),
    ("https://github.com/Clipy/Sauce", "2.5.2", "Sauce", "Sauce"),
    ("https://github.com/sindresorhus/Settings", "3.1.2", "Settings", "Settings"),
    ("https://github.com/thii/SwiftHEXColors", "1.4.1", "SwiftHEXColors", "SwiftHEXColors"),
]

/// Upstream files Brol replaces or does not ship; its resources go into the app bundle (project.yml).
let maccyExcluded = [
    "MaccyApp.swift", "AppDelegate.swift", "SoftwareUpdater.swift", "AppStoreReview.swift", "GlobalHotKey.swift", "Notifier.swift", "Intents",
    "Info.plist", "Maccy.entitlements", "AppIcon.icon", "Assets.xcassets", "Sounds",
    "History.xcdatamodeld", "Storage.xcdatamodeld",
]

let clipboardTargets: [Target] = [
    .target(
        name: "Clipboard",
        dependencies: ["BrolKit"] + maccyPackages.map { .product(name: $0.product, package: $0.package) },
        path: "Modules/Clipboard",
        exclude: ["Maccy-LICENSE.txt"] + maccyExcluded.map { "Upstream/\($0)" } + maccyLocalizations,
        swiftSettings: [
            .defaultIsolation(MainActor.self),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
        ]
    ),
    .testTarget(name: "ClipboardTests", dependencies: ["Clipboard"]),
]

// MARK: - Package

/// Updates, installing and the release's packaging, shared by the w0ts apps.
let macAppKit = Package.Dependency.package(url: "https://github.com/w0ts/mac-app-kit", exact: "1.1.1")

/// Rectangle's pinned MASShortcut, with a patch so that it leaves other modules' hot keys alone.
let masShortcut = Package.Dependency.package(path: "Vendor/MASShortcut")

/// The goggles' screen mirroring, copied from the Murmuration project (Vendor/Murmuration/README.md).
let mirrorKit = Package.Dependency.package(path: "Vendor/Murmuration/MirrorKit")

let testedModules = ["MicMute", "MiddleClick", "ClaudeVoice", "Widgets", "Logitech", "Gestures", "Backups", "Cleanup", "Monitor", "DarkMode", "Murmuration"]

let package = Package(
    name: "BrolKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [.library(name: "BrolModules", targets: ["BrolKit", "Windows", "Clipboard"] + modules)],
    dependencies: [masShortcut, macAppKit, mirrorKit] + maccyPackages.map { .package(url: $0.url, exact: $0.version) },
    targets: windowsTargets + clipboardTargets + [
        .target(name: "BrolKit", dependencies: [.product(name: "AppUpdater", package: "mac-app-kit")]),
        .testTarget(name: "BrolKitTests", dependencies: ["BrolKit"]),
        .target(name: "CapsCanaveralCore", path: "Vendor/caps-canaveral/Sources/CapsCanaveralCore"),
        .testTarget(name: "LauncherTests", dependencies: ["Launcher", "CapsCanaveralCore"]),
    ] + testedModules.map { .testTarget(name: "\($0)Tests", dependencies: [.byName(name: $0)]) } + modules.map {
        .target(
            name: $0, dependencies: ["BrolKit"] + (extraDependencies[$0] ?? []), path: "Modules/\($0)",
            exclude: excludedSources[$0] ?? [],
            swiftSettings: swift5Modules.contains($0) ? [.swiftLanguageMode(.v5)] : []
        )
    }
)
