import AVFoundation
import AppKit
import ApplicationServices
import IOKit.hid
import Speech

/// What macOS currently allows. Reading never prompts.
public extension ModulePermission {
    var title: String {
        switch self {
        case .accessibility: Self.accessibilityPaneName
        case .inputMonitoring: "Input Monitoring"
        case .microphone: "Microphone"
        case .speechRecognition: "Speech Recognition"
        }
    }

    /// macOS 27.3 moved apps like Brol out of "Accessibility", which now takes assistive tools only.
    static var accessibilityPaneName: String {
        if #available(macOS 27.3, *) { "System & App Protection Override" } else { "Accessibility" }
    }

    var isGranted: Bool {
        switch self {
        case .accessibility: AXIsProcessTrusted()
        case .inputMonitoring: IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speechRecognition: SFSpeechRecognizer.authorizationStatus() == .authorized
        }
    }

    /// macOS has not asked the user yet. Until it has, the app is not in the list in System Settings,
    /// and those two lists have no button to add it.
    var canRequest: Bool {
        switch self {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        case .speechRecognition: SFSpeechRecognizer.authorizationStatus() == .notDetermined
        case .accessibility, .inputMonitoring: false
        }
    }

    /// Shows the system's question, and returns once it is answered.
    nonisolated func request() async {
        switch self {
        case .microphone:
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .speechRecognition:
            // Answered on a background queue, so nothing here may belong to the main actor.
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { @Sendable _ in continuation.resume() }
            }
        case .accessibility, .inputMonitoring:
            break
        }
    }

    /// The pane of System Settings where it is granted.
    var settingsURL: URL? {
        let anchor = switch self {
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        case .microphone: "Privacy_Microphone"
        case .speechRecognition: "Privacy_SpeechRecognition"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    }
}
