import Testing
@testable import MiddleClick

/// Looks the private symbols up on this macOS; touches no device.
struct FrameworkTests {
    @Test func everyFunctionNeededExists() throws {
        _ = try MultitouchFramework.load()
    }
}
