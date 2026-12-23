/// Decodes the contact records MultitouchSupport hands to its callback.
///
/// The framework is private and undocumented, so the layout is read by offset and checked: a record that
/// makes no sense (the layout changed in a macOS update) refuses the whole frame instead of clicking at random.
enum TouchFrame {
    /// Bytes per record.
    static let recordSize = 96
    private static let identifierOffset = 16
    private static let stateOffset = 20
    private static let xOffset = 32
    private static let yOffset = 36
    private static let knownStates: ClosedRange<Int32> = 0...7
    /// "Make touch" and "touching"; the other states are hovering or lifting.
    private static let onSurface: ClosedRange<Int32> = 3...4
    private static let plausiblePosition: ClosedRange<Float> = -0.5...1.5
    private static let mostRecords = 32

    /// The fingers on the surface, or nil if the data does not look like contact records.
    static func fingers(from records: UnsafeRawPointer?, count: Int) -> [Finger]? {
        guard count >= 0, count <= mostRecords else { return nil }
        guard count > 0 else { return [] }
        guard let records else { return nil }
        var found: [Finger] = []
        for index in 0..<count {
            let record = records + index * recordSize
            let state = record.load(fromByteOffset: stateOffset, as: Int32.self)
            let x = record.load(fromByteOffset: xOffset, as: Float.self)
            let y = record.load(fromByteOffset: yOffset, as: Float.self)
            guard knownStates.contains(state), plausiblePosition.contains(x), plausiblePosition.contains(y)
            else { return nil }
            guard onSurface.contains(state) else { continue }
            let id = record.load(fromByteOffset: identifierOffset, as: Int32.self)
            found.append(Finger(id: Int(id), x: Double(x), y: Double(y)))
        }
        return found
    }
}
