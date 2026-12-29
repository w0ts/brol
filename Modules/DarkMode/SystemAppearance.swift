import Foundation

/// macOS's own switch for the appearance, the one System Settings uses. Apple does not document it, so its functions
/// are looked up: a macOS without them leaves the module off instead of stopping Brol. Needs no permission.
@MainActor
struct SystemAppearance {
    private typealias Read = @convention(c) () -> Bool
    private typealias Write = @convention(c) (Bool) -> Void
    private typealias WriteAndTell = @convention(c) (Bool, Bool) -> Void
    private static let framework = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

    private let isDark: Read
    private let isAutomatic: Read
    private let setDark: WriteAndTell
    private let setAutomatic: Write

    init?() {
        guard let library = dlopen(Self.framework, RTLD_LAZY),
              let isDark = dlsym(library, "SLSGetAppearanceThemeLegacy"),
              let isAutomatic = dlsym(library, "SLSGetAppearanceThemeSwitchesAutomatically"),
              let setDark = dlsym(library, "SLSSetAppearanceThemeNotifying"),
              let setAutomatic = dlsym(library, "SLSSetAppearanceThemeSwitchesAutomatically") else { return nil }
        self.isDark = unsafeBitCast(isDark, to: Read.self)
        self.isAutomatic = unsafeBitCast(isAutomatic, to: Read.self)
        self.setDark = unsafeBitCast(setDark, to: WriteAndTell.self)
        self.setAutomatic = unsafeBitCast(setAutomatic, to: Write.self)
    }

    var mode: AppearanceMode { AppearanceMode(isDark: isDark(), isAutomatic: isAutomatic()) }

    func set(_ mode: AppearanceMode) {
        setAutomatic(mode == .auto)
        // true tells the running apps.
        if mode != .auto { setDark(mode == .dark, true) }
    }
}
