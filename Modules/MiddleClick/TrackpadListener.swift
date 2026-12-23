import Foundation

private let contactCallback: ContactCallback = { device, records, count, timestamp, _ in
    FrameRouter.shared.receive(
        device: UInt(bitPattern: device),
        fingers: TouchFrame.fingers(from: records, count: Int(count)),
        at: timestamp
    )
}

/// The trackpads currently being listened to.
@MainActor
final class TrackpadListener {
    private let framework: MultitouchFramework
    /// Kept so that the device references stay alive while registered.
    private var list: CFArray?
    private var devices: [UnsafeMutableRawPointer] = []

    init(framework: MultitouchFramework) {
        self.framework = framework
    }

    var count: Int { devices.count }

    /// Drops the current devices and listens to the trackpads present now.
    func attach(settings: TapSettings, onTap: @escaping @Sendable (Tap) -> Void) {
        detach()
        FrameRouter.shared.listen(onTap, settings: settings)
        guard let list = framework.createList()?.takeRetainedValue() else { return }
        self.list = list
        devices = (0..<CFArrayGetCount(list))
            .compactMap { CFArrayGetValueAtIndex(list, $0).map { UnsafeMutableRawPointer(mutating: $0) } }
            .filter(isTrackpad)
            .filter(begin)
    }

    func detach() {
        FrameRouter.shared.listen(nil)
        for device in devices {
            framework.unregister(device, contactCallback)
            let status = framework.stop(device)
            if status != 0 { NSLog("Brol MiddleClick: stopping a trackpad failed (%d)", status) }
        }
        devices = []
        list = nil
    }

    private func isTrackpad(_ device: UnsafeMutableRawPointer) -> Bool {
        var width: Int32 = 0
        var height: Int32 = 0
        guard framework.surfaceDimensions(device, &width, &height) == 0 else { return true }
        return TrackpadFilter.isTrackpad(width: width, height: height)
    }

    private func begin(_ device: UnsafeMutableRawPointer) -> Bool {
        framework.register(device, contactCallback)
        let status = framework.start(device, 0)
        guard status == 0 else {
            framework.unregister(device, contactCallback)
            NSLog("Brol MiddleClick: starting a trackpad failed (%d)", status)
            return false
        }
        return true
    }
}
