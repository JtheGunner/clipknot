import ClipKnotCore
import CoreGraphics
import Foundation

/// A listen-only tap on key presses and mouse buttons: it cannot change or hold back an event.
/// It needs the Input Monitoring permission. ClipKnot's own synthetic events are not reported.
@MainActor
final class KeyEventTap: KeyTap {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var handler: (@MainActor (TapEvent) -> Void)?

    var isRunning: Bool { port != nil }

    @discardableResult
    func start(_ handler: @escaping @MainActor (TapEvent) -> Void) -> Bool {
        guard port == nil else { return true }
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                eventsOfInterest: mask, callback: Self.callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        self.source = source
        self.handler = handler
        return true
    }

    func stop() {
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(port)
        self.port = nil
        source = nil
        handler = nil
    }

    private func receive(_ event: TapEvent) {
        // The system disables a tap that was too slow; it has to be switched on again.
        if event == .interrupted, let port { CGEvent.tapEnable(tap: port, enable: true) }
        handler?(event)
    }

    /// The tap lives on the main run loop, so the callback runs on the main thread.
    private nonisolated static let callback: CGEventTapCallBack = { _, type, event, userInfo in
        if let userInfo, let tapEvent = KeyEventTap.tapEvent(type: type, event: event) {
            let tap = Unmanaged<KeyEventTap>.fromOpaque(userInfo).takeUnretainedValue()
            MainActor.assumeIsolated { tap.receive(tapEvent) }
        }
        return Unmanaged.passUnretained(event)
    }

    private nonisolated static func tapEvent(type: CGEventType, event: CGEvent) -> TapEvent? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            return .interrupted
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return SyntheticEvent.isMarked(event) ? nil : .mouseDown(at: event.location)
        case .keyDown:
            return SyntheticEvent.isMarked(event) ? nil : .key(stroke(of: event))
        default:
            return nil
        }
    }

    private nonisolated static func stroke(of event: CGEvent) -> KeyStroke {
        var length = 0
        var units = [UniChar](repeating: 0, count: 16)
        event.keyboardGetUnicodeString(
            maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        return KeyStroke(
            keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)),
            characters: String(decoding: units.prefix(length), as: UTF16.self),
            command: event.flags.contains(.maskCommand),
            control: event.flags.contains(.maskControl),
            option: event.flags.contains(.maskAlternate))
    }
}
