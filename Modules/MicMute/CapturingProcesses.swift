import CoreAudio

/// Bundle IDs of the processes that are recording right now.
enum CapturingProcesses {
    static func bundleIDs() throws -> [String] {
        try CoreAudioProperty(CoreAudioProperty.system, kAudioHardwarePropertyProcessObjectList)
            .objects()
            .compactMap { process in
                // Processes come and go; one that cannot be read is not holding the mic.
                let running = try? CoreAudioProperty(process, kAudioProcessPropertyIsRunningInput).value(UInt32(0))
                guard running == 1 else { return nil }
                return try? CoreAudioProperty(process, kAudioProcessPropertyBundleID).string()
            }
    }
}
