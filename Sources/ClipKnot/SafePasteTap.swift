import AppKit
import ClipKnotCore
import CoreGraphics
import Foundation

/// An active tap on key presses: a paste key waits here until the pasteboard is ready for the app
/// in front. It needs the Accessibility permission. It looks only at whether a key pastes; nothing
/// typed is kept, except while a paste is being prepared.
///
/// It runs on a thread of its own, so that a busy main thread neither delays typing nor lets a
/// paste through. While secure input is on, macOS shows it no keys.
final class SafePasteTap: @unchecked Sendable {
    /// Only passed on, never changed after it was made.
    private struct Held: @unchecked Sendable {
        let event: CGEvent
    }

    /// How long the main thread waits for the thread of the tap.
    private static let startTimeout: TimeInterval = 1

    private let gate: SafePasteKeyGate<Held>
    /// Guards the two below.
    private let lock = NSLock()
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?

    init(
        prepare: @escaping @Sendable (@escaping @Sendable (SafePasteVerdict) -> Void) -> Void,
        onSilentDrop: @escaping @Sendable () -> Void = {}
    ) {
        gate = SafePasteKeyGate(
            prepare: prepare,
            post: { held in
                for event in held.map(\.event) {
                    SyntheticEvent.mark(event)
                    event.post(tap: .cgSessionEventTap)
                }
            },
            onSilentDrop: onSilentDrop)
    }

    var isRunning: Bool { lock.withLock { port != nil } }

    /// Returns false without the permission.
    @discardableResult
    func start() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard port == nil else { return true }
        let mask = [CGEventType.keyDown, .keyUp].reduce(CGEventMask(0)) {
            $0 | CGEventMask(1) << $1.rawValue
        }
        // In front of the others: a clipboard manager that pastes on its own comes later.
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: Self.callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        else { return false }
        self.port = port

        let started = DispatchSemaphore(value: 0)
        let work = RunLoopWork(source: source)
        let thread = Thread {
            work.runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), work.source, .commonModes)
            started.signal()
            // Ends when the source is gone.
            CFRunLoopRun()
        }
        thread.name = "li.wuermli.clipknot.safe-paste-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        guard started.wait(timeout: .now() + Self.startTimeout) == .success else {
            // The thread ends by itself once its source is invalid. The next check tries again.
            CFMachPortInvalidate(port)
            self.port = nil
            return false
        }
        runLoop = work.runLoop
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        CFMachPortInvalidate(port)
        if let runLoop { CFRunLoopStop(runLoop) }
        self.port = nil
        runLoop = nil
    }

    /// Switches the tap on again if the system switched it off.
    func revive() {
        lock.withLock {
            guard let port, !CGEvent.tapIsEnabled(tap: port) else { return }
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    private final class RunLoopWork: @unchecked Sendable {
        let source: CFRunLoopSource
        /// Set by the thread before it says that it started, read only after that.
        var runLoop: CFRunLoop?
        init(source: CFRunLoopSource) { self.source = source }
    }

    private static let callback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let tap = Unmanaged<SafePasteTap>.fromOpaque(userInfo).takeUnretainedValue()
        return tap.passes(type, event) ? Unmanaged.passUnretained(event) : nil
    }

    private func passes(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            revive()
            return true
        case .keyDown, .keyUp:
            // What ClipKnot posts itself has been prepared already.
            guard !SyntheticEvent.isMarked(event) else { return true }
            let isPaste = type == .keyDown && Self.isPaste(event)
            // The original belongs to the tap; a held one has to be a copy.
            guard let copy = event.copy() else { return !isPaste }
            return gate.handle(Held(event: copy), isPaste: isPaste)
        default:
            return true
        }
    }

    private static func isPaste(_ event: CGEvent) -> Bool {
        let flags = event.flags
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        guard !flags.isDisjoint(with: [.maskCommand, .maskControl, .maskShift]) else {
            return false
        }
        var length = 0
        var units = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(
            maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        return SafePasteKeys.isPaste(
            keyCode: keyCode,
            characters: String(decoding: units.prefix(length), as: UTF16.self),
            command: flags.contains(.maskCommand), control: flags.contains(.maskControl),
            shift: flags.contains(.maskShift))
    }
}

// Not at the class itself, which would tie the tap to the main thread.
extension SafePasteTap: SafePasteKeyTapping {}
