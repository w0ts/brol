import AppKit
// Rectangle's bridging header, for every file of this module.
@_exported import CRectangleShim

/// Rectangle's own preferences, read and written in place so that Brol and the standalone
/// app share one configuration.
public enum RectangleStore {
    public static let appDomain = "com.knollsoft.Rectangle"

    static let testSuitePrefix = "io.github.w0ts.brol.tests."
    private(set) static var suiteName = appDomain
    private static var isOpen = false

    /// Traps unless `name` is a test domain and nothing has opened the store yet, so that a test
    /// can never go on to write or clear Rectangle's real preferences.
    static func useTestSuite(_ name: String) {
        precondition(name.hasPrefix(testSuitePrefix), "Not a test domain: \(name)")
        precondition(!isOpen, "The preferences were already open on \(suiteName)")
        suiteName = name
    }

    public static let defaults: Foundation.UserDefaults = {
        isOpen = true
        guard let suite = Foundation.UserDefaults(suiteName: suiteName) else {
            fatalError("Cannot open the preferences domain \(suiteName)")
        }
        return suite
    }()

    static let controller = NSUserDefaultsController(defaults: defaults, initialValues: nil)
}

/// Shadows Foundation's `standard` inside this module only: every upstream use, including ones
/// a future update adds, goes to Rectangle's domain instead of Brol's.
extension UserDefaults {
    static var standard: UserDefaults { RectangleStore.defaults }
}
