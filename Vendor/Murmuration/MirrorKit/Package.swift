// swift-tools-version:6.2
import PackageDescription

/// Everything of "this Mac's screen in the goggles" but the app around it: the standalone app and Brol's module are thin shells.
let package = Package(
    name: "MirrorKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "MirrorKit", targets: ["MirrorKit"])],
    targets: [
        .target(name: "MirrorKit"),
        .testTarget(name: "MirrorKitTests", dependencies: ["MirrorKit"]),
    ]
)
