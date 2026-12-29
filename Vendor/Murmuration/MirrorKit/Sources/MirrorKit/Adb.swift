import Foundation
import LightweightCodeRequirements
import Security

/// Google's `adb`. It runs as a child of the app, and so with the app's right to record the screen: not every program of that name may.
struct Adb: Sendable {
    /// Google's Homebrew cask, the same on an Intel Mac, and Android Studio.
    static let usual = ["/opt/homebrew/bin/adb", "/usr/local/bin/adb", NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb"].map { URL(filePath: $0) }
    private static let team = "EQHXZ8M8AV"
    /// Google signs many programs. This is the name that `adb` has in its signature.
    private static let name = "adb"
    private static let google = #"identifier "\#(name)" and anchor apple generic and certificate leaf[subject.OU] = "\#(team)""#
    /// The same for macOS, which looks at the program that it really starts: the file can be another one a moment after `isGoogles`.
    static let onlyGoogles = try? LaunchCodeRequirement.allOf {
        TeamIdentifier(team)
        SigningIdentifier(name)
    }

    private let places: [URL]
    private let isTrusted: @Sendable (URL) -> Bool
    private let isLink: Bool
    private let only: LaunchCodeRequirement?

    /// `chosen` by the app: taken as it is. `nil`: the first in the usual places that Google has signed.
    init(_ chosen: URL?) {
        if let chosen {
            self.init([chosen], isTrusted: { _ in true })
        } else {
            self.init(Self.usual, isTrusted: { Self.onlyGoogles != nil && Self.isGoogles($0) }, isLink: true, only: Self.onlyGoogles)
        }
    }

    /// `isLink`: what is started is the file that was checked, not the link to it. `only`: checked once more by macOS at each start.
    init(_ places: [URL], isTrusted: @escaping @Sendable (URL) -> Bool, isLink: Bool = false, only: LaunchCodeRequirement? = nil) {
        (self.places, self.isTrusted, self.isLink, self.only) = (places, isTrusted, isLink, only)
    }

    /// Looked for each time: it can be installed, updated or removed while the app runs.
    func find() -> URL? {
        places.lazy.map { isLink ? $0.resolvingSymlinksInPath() : $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) && isTrusted($0) }
    }

    /// To start it from here. `tg-mirror` starts it by its path, without the check by macOS.
    var tool: Tool? { find().map { Tool([$0.path], only: only) } }

    static func isGoogles(_ file: URL) -> Bool {
        var (code, wanted): (SecStaticCode?, SecRequirement?) = (nil, nil)
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(google as CFString, [], &wanted) == errSecSuccess, let wanted
        else { return false }
        // it has a part for each kind of Mac, and any of them can be the one that runs
        let how = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        return SecStaticCodeCheckValidity(code, how, wanted) == errSecSuccess
    }
}
