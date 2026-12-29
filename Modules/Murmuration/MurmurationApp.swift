import AppKit
import Security

/// The Goggles Mirror app on this Mac. The module has no picture code of its own: it runs that app's program.
struct MurmurationApp {
    // These three change when the app gets its Murmuration name.
    static let name = "Goggles Mirror"
    static let bundleID = "io.github.w0ts.goggles-mirror"
    private static let helper = "Contents/Helpers/tg-mirror"

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    let url: URL

    /// nil: it is not on this Mac.
    @MainActor
    static func find() -> MurmurationApp? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map(MurmurationApp.init)
    }

    /// Shows the Mac in the goggles.
    var program: URL { url.appending(path: Self.helper) }

    /// The program gets Brol's right to record the screen, so it has to come from whoever signed Brol.
    func verify() throws {
        guard let team = Self.ownTeam() else {
            throw Failure(errorDescription: "Brol not signed: \(Self.name) app cannot be verified")
        }
        let text = "identifier \"\(Self.bundleID)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        else { throw Failure(errorDescription: "\(Self.name) app damaged or not from the same developer") }
    }

    private static func ownTeam() -> String? {
        var me: SecCode?
        var file: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
