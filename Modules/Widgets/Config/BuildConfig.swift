import Foundation

/// What MyWidgets' `scripts/configure.sh` generates for its own build; Brol takes it from the Info.plist of the
/// app and of the widget extension instead (see `WIDGETS_APP_GROUP` in Signing.xcconfig).
enum BuildConfig {
    static let appGroup = infoValue("BrolWidgetsAppGroup")
    /// MyWidgets' own config file type, so exports open in either app.
    static let configUTI = infoValue("BrolWidgetsConfigUTI")
    static let configFileExtension = "mywidgets"

    private static func infoValue(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }
}
