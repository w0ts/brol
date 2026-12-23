// swift-tools-version:6.2
import Foundation
import PackageDescription

/// Every `*.lproj` below Maccy's sources, relative to the Clipboard target.
let maccyLocalizations: [String] = {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Vendor/Maccy/Maccy").path
    let found = FileManager.default.enumerator(atPath: root)?.compactMap { $0 as? String } ?? []
    return found.filter { $0.hasSuffix(".lproj") }.map { "Upstream/\($0)" }
}()

/// One library per module, each in its own folder, so that work on one module never touches another.
let modules = ["MicMute", "Launcher", "ClaudeVoice", "Widgets", "Windows", "MiddleClick"]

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
    "MaccyApp.swift", "AppDelegate.swift", "SoftwareUpdater.swift", "AppStoreReview.swift", "GlobalHotKey.swift", "Intents",
    "Info.plist", "Maccy.entitlements", "AppIcon.icon", "Assets.xcassets", "Sounds",
    "History.xcdatamodeld", "Storage.xcdatamodeld",
]

let clipboardTarget = Target.target(
    name: "Clipboard",
    dependencies: ["BrolKit"] + maccyPackages.map { .product(name: $0.product, package: $0.package) },
    path: "Modules/Clipboard",
    exclude: ["Maccy-LICENSE.txt"] + maccyExcluded.map { "Upstream/\($0)" } + maccyLocalizations,
    swiftSettings: [
        .defaultIsolation(MainActor.self),
        .enableUpcomingFeature("InferIsolatedConformances"),
        .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    ]
)

let package = Package(
    name: "BrolKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "BrolModules", targets: ["BrolKit", "Clipboard"] + modules)],
    dependencies: maccyPackages.map { .package(url: $0.url, exact: $0.version) },
    targets: [
        clipboardTarget,
        .testTarget(name: "ClipboardTests", dependencies: ["Clipboard"]),
        .target(name: "BrolKit"),
        .testTarget(name: "BrolKitTests", dependencies: ["BrolKit"]),
    ] + modules.map { .target(name: $0, dependencies: ["BrolKit"], path: "Modules/\($0)") }
)
