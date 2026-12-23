import Testing
@testable import MiddleClick

struct TouchFrameTests {
    /// Builds raw records with the layout the decoder expects.
    private func decode(_ records: [(id: Int32, state: Int32, x: Float, y: Float)]) -> [Finger]? {
        let size = TouchFrame.recordSize * max(records.count, 1)
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        for (index, record) in records.enumerated() {
            let base = buffer + index * TouchFrame.recordSize
            base.storeBytes(of: record.id, toByteOffset: 16, as: Int32.self)
            base.storeBytes(of: record.state, toByteOffset: 20, as: Int32.self)
            base.storeBytes(of: record.x, toByteOffset: 32, as: Float.self)
            base.storeBytes(of: record.y, toByteOffset: 36, as: Float.self)
        }
        return TouchFrame.fingers(from: buffer, count: records.count)
    }

    @Test func onlyFingersOnTheSurfaceCount() {
        let found = decode([(1, 2, 0.1, 0.1), (2, 3, 0.25, 0.5), (3, 4, 0.5, 0.75), (4, 5, 0.1, 0.1)])
        #expect(found == [Finger(id: 2, x: 0.25, y: 0.5), Finger(id: 3, x: 0.5, y: 0.75)])
    }

    @Test func noRecordsMeansNoFingers() {
        #expect(decode([]) == [])
        #expect(TouchFrame.fingers(from: nil, count: 0) == [])
    }

    @Test func nonsenseIsRefused() {
        #expect(decode([(1, 99, 0.5, 0.5)]) == nil)
        #expect(decode([(1, 4, 4000, 0.5)]) == nil)
        #expect(decode([(1, 4, .nan, 0.5)]) == nil)
        #expect(TouchFrame.fingers(from: nil, count: 3) == nil)
        #expect(TouchFrame.fingers(from: nil, count: -1) == nil)
    }
}
