/// Which call apps are capturing the mic, by the bundle ID of the capturing process. Helpers count: a Teams call
/// runs in `com.microsoft.teams2.modulehost`. List taken from Claude Voice's CallDetector.
enum CallApps {
    private static let prefixes: [(String, String)] = [
        ("com.microsoft.teams", "Teams"), ("com.tinyspeck.slackmacgap", "Slack"), ("us.zoom", "Zoom"),
        ("com.apple.facetime", "FaceTime"), ("com.apple.avconferenced", "FaceTime"),
        ("com.cisco.webex", "Webex"), ("com.webex", "Webex"), ("cisco-systems.spark", "Webex"),
        ("com.hnc.discord", "Discord"), ("net.whatsapp.whatsapp", "WhatsApp"),
        ("desktop.whatsapp", "WhatsApp"), ("org.whispersystems.signal-desktop", "Signal"),
        ("com.google.chrome", "Chrome"), ("com.apple.safari", "Safari"), ("com.apple.webkit.gpu", "Safari"),
        ("company.thebrowser.browser", "Arc"), ("org.mozilla.firefox", "Firefox"),
        ("com.microsoft.edgemac", "Edge"), ("com.brave.browser", "Brave")
    ]

    static func names(capturing bundleIDs: [String]) -> [String] {
        let found = bundleIDs.compactMap { bundle in
            prefixes.first { bundle.lowercased().hasPrefix($0.0) }?.1
        }
        return Set(found).sorted()
    }
}
