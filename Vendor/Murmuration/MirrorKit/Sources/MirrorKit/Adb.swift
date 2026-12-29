import Foundation
import Security

/// Google's `adb`. It runs as a child of the app, and so with the app's right to record the screen: not every program of that name may.
struct Adb: Sendable {
    /// Google's Homebrew cask, the same on an Intel Mac, and Android Studio.
    static let usual = ["/opt/homebrew/bin/adb", "/usr/local/bin/adb", NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb"].map { URL(filePath: $0) }
    private static let google = #"anchor apple generic and certificate leaf[subject.OU] = "EQHXZ8M8AV""#

    private let places: [URL]
    private let isTrusted: @Sendable (URL) -> Bool
    private let isLink: Bool

    /// `chosen` by the app: taken as it is. `nil`: the first in the usual places that Google has signed.
    init(_ chosen: URL?) {
        if let chosen {
            self.init([chosen], isTrusted: { _ in true })
        } else {
            self.init(Self.usual, isTrusted: { Self.isGoogles($0) }, isLink: true)
        }
    }

    /// `isLink`: what is started is the file that was checked, not the link to it.
    init(_ places: [URL], isTrusted: @escaping @Sendable (URL) -> Bool, isLink: Bool = false) {
        (self.places, self.isTrusted, self.isLink) = (places, isTrusted, isLink)
    }

    /// Looked for each time: it can be installed, updated or removed while the app runs.
    func find() -> URL? {
        places.lazy.map { isLink ? $0.resolvingSymlinksInPath() : $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) && isTrusted($0) }
    }

    static func isGoogles(_ file: URL) -> Bool {
        var (code, wanted): (SecStaticCode?, SecRequirement?) = (nil, nil)
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(google as CFString, [], &wanted) == errSecSuccess, let wanted
        else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), wanted) == errSecSuccess
    }
}
