// swift-tools-version:6.2
import PackageDescription

/// One library per module, each in its own folder, so that work on one module never touches another.
let modules = ["MicMute", "Launcher", "ClaudeVoice", "Widgets", "Clipboard", "MiddleClick"]

/// Rectangle's sources from the submodule (`Modules/Windows/Core/Rectangle` links to them), without
/// what only an app target can take; the resources go into Brol.app itself (project.yml), where
/// upstream looks for them.
let rectangleResources = [
    "AppIcon.icon", "Assets.xcassets", "Base.lproj", "mul.lproj", "Localizable.xcstrings", "Info.plist",
    "InternetAccessPolicy.plist", "Rectangle.entitlements", "RectangleRelease.entitlements",
    "Rectangle-Bridging-Header.h", "Logging/LogViewer.storyboard", "Popover/MessageView.xib",
]

let package = Package(
    name: "BrolKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [.library(name: "BrolModules", targets: ["BrolKit", "Windows"] + modules)],
    dependencies: [
        // The revision Rectangle's own project pins.
        .package(url: "https://github.com/rxhanson/MASShortcut", revision: "30e95b68937745394bebcdf4f72fa4ce2d90cdb5"),
    ],
    targets: [
        .target(name: "BrolKit"),
        .testTarget(name: "BrolKitTests", dependencies: ["BrolKit"]),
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
        .testTarget(name: "WindowsTests", dependencies: ["Windows", "Rectangle"]),
    ] + modules.map { .target(name: $0, dependencies: ["BrolKit"], path: "Modules/\($0)") }
)
