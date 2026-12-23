/// What a receiver (or a device behind it) says unasked.
enum ReceiverNotification: Equatable {
    /// `0x41`: a slot's link changed, or a new device joined. `established` is false before its radio link is up.
    case connection(slot: UInt8, established: Bool)
    /// `0x4a`: the pairing lock opened or closed.
    case lock(open: Bool, error: UInt8)

    private static let connectionID: UInt8 = 0x41
    private static let lockID: UInt8 = 0x4a

    init?(_ report: HIDPPReport) {
        switch report.subID {
        case Self.connectionID:
            // The address byte is the link protocol; bit 6 of the next one is "link not established".
            self = .connection(slot: report.device, established: report.params[0] & (1 << 6) == 0)
        case Self.lockID:
            self = .lock(open: report.address & 1 != 0, error: report.params[0])
        default:
            return nil
        }
    }
}
