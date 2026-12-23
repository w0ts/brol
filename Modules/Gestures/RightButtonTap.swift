import AppKit

/// The event tap on the right button. `RightButtonMachine` decides; this carries it out.
@MainActor
final class RightButtonTap {
    struct Handlers {
        /// Asked at each press: true leaves it to the app.
        let isNative: @MainActor (GesturePoint) -> Bool
        let trail: @MainActor (RightButtonMachine.Effect) -> Void
    }

    private static let modifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]

    private let handlers: Handlers
    private var machine = RightButtonMachine()
    private var held: CGEvent?
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    init(handlers: Handlers) {
        self.handlers = handlers
    }

    /// False when macOS refuses the tap (no Accessibility permission).
    func start() -> Bool {
        let types: [CGEventType] = [.rightMouseDown, .rightMouseDragged, .rightMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { proxy, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<RightButtonTap>.fromOpaque(context).takeUnretainedValue()
                // The source is on the main run loop, so this is the main thread.
                nonisolated(unsafe) let input = (proxy: proxy, event: event)
                let keep = MainActor.assumeIsolated { tap.handle(type, input.event, input.proxy) }
                return keep ? Unmanaged.passUnretained(event) : nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.port = port
        self.source = source
        return true
    }

    func stop() {
        interrupt()
        if let port { CFMachPortInvalidate(port) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        port = nil
        source = nil
    }

    /// Forgets a gesture under way: its release may never come.
    func interrupt() {
        apply(machine.interrupted())
        held = nil
    }

    /// False swallows the event.
    private func handle(_ type: CGEventType, _ event: CGEvent, _ proxy: CGEventTapProxy) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            interrupt()
            // Without the permission, a tap switched on again could hang every right click.
            if !AXIsProcessTrusted() {
                stop()
            } else if let port {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return true
        }
        let location = event.location
        let point = GesturePoint(x: location.x, y: location.y)
        let step: RightButtonMachine.Step
        switch type {
        case .rightMouseDown:
            let native = !event.flags.isDisjoint(with: Self.modifiers) || handlers.isNative(point)
            held = nil
            step = machine.down(at: point, native: native)
        case .rightMouseDragged: step = machine.drag(to: point)
        case .rightMouseUp: step = machine.up(at: point)
        default: return true
        }
        apply(step)
        return carryOut(step.verdict, event, proxy)
    }

    private func carryOut(_ verdict: RightButtonMachine.Verdict, _ event: CGEvent, _ proxy: CGEventTapProxy) -> Bool {
        switch verdict {
        case .pass:
            return true
        case .swallow:
            held = nil
            return false
        case .hold:
            held = event.copy()
            // Without a copy there is nothing to give back: leave the press to the app.
            if held != nil { return false }
            machine = RightButtonMachine(phase: .native)
            return true
        case .moveOnly:
            event.type = .mouseMoved
            return true
        case .replayClick:
            guard let press = held else { return true }
            held = nil
            // Both posted from here, so that the press is sure to arrive first.
            press.tapPostEvent(proxy)
            event.tapPostEvent(proxy)
            return false
        }
    }

    private func apply(_ step: RightButtonMachine.Step) {
        machine = step.machine
        if step.effect != .none { handlers.trail(step.effect) }
    }
}
