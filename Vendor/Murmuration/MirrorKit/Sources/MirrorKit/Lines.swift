import Foundation

/// Cuts what comes from a program into its messages.
protocol Cuts: Sendable {
    mutating func add(_ data: Data) -> [String]
}

/// Into lines.
struct Lines: Cuts {
    private var rest = Data()

    mutating func add(_ data: Data) -> [String] {
        rest.append(data)
        var all: [String] = []
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
            all.append(String(decoding: rest[rest.startIndex..<end], as: UTF8.self))
            rest = Data(rest[(end + 1)...])
        }
        return all
    }
}
