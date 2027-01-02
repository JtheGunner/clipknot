import Foundation

/// Which keys paste.
public enum SafePasteKeys {
    private static let v = 9
    /// "Help" on a Mac keyboard is "Insert" on any other.
    private static let insert = 114

    /// Whether this key press may paste. A press too many only costs a look at the pasteboard, so
    /// every combination of V with Command counts (`⇧⌘V`, `⌥⇧⌘V`), also Control+V, with which
    /// command line tools take an image. The character decides on keyboards with another layout.
    public static func isPaste(
        keyCode: Int, characters: String, command: Bool, control: Bool, shift: Bool
    ) -> Bool {
        if keyCode == insert { return shift }
        guard command || control else { return false }
        return keyCode == v || characters.lowercased() == "v" || characters == "\u{16}"
    }
}

/// Whether a paste may go ahead.
public enum SafePasteVerdict: Sendable, Equatable {
    case ready
    /// The paste must not happen, or its target is no longer in front.
    case refused
}

/// Holds a paste key back until the pasteboard is ready for the app in front.
///
/// The key passes when the answer comes within `limit`. Otherwise it is swallowed, and so is
/// everything typed after it; all of it is posted again, in order, once the answer is there. A key
/// never passes because of a timeout: after `patience` it is dropped.
///
/// A second paste key typed while one waits is dropped too, with all that follows it. The
/// pasteboard is prepared for what is in front at the first one, and where the keys in between lead
/// is not known before the app has had them.
public final class SafePasteKeyGate<Event: Sendable>: @unchecked Sendable {
    private final class Ticket: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        /// Guarded by the lock of the gate.
        var verdict: SafePasteVerdict?
        var isLate = false
    }

    private let limit: TimeInterval
    private let patience: TimeInterval
    /// Prepares the pasteboard on another thread and then calls back, once.
    private let prepare: @Sendable (@escaping @Sendable (SafePasteVerdict) -> Void) -> Void
    private let post: @Sendable ([Event]) -> Void
    private let onDropped: @Sendable () -> Void
    /// Called when a paste was dropped that nobody else knows about: no answer came for it, or it
    /// was typed while another paste waited.
    private let onSilentDrop: @Sendable () -> Void
    private let runLater: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void

    private let lock = NSLock()
    private var waiting: Ticket?
    private var held: [Event] = []
    /// A second paste key was dropped from the queue; nothing is held behind it.
    private var isCut = false

    public init(
        limit: TimeInterval = 0.15, patience: TimeInterval = 4,
        prepare: @escaping @Sendable (@escaping @Sendable (SafePasteVerdict) -> Void) -> Void,
        post: @escaping @Sendable ([Event]) -> Void,
        onDropped: @escaping @Sendable () -> Void = {},
        onSilentDrop: @escaping @Sendable () -> Void = {},
        runLater: @escaping @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void = {
            DispatchQueue.global(qos: .userInteractive).asyncAfter(
                deadline: .now() + $0, execute: $1)
        }
    ) {
        self.limit = limit
        self.patience = patience
        self.prepare = prepare
        self.post = post
        self.onDropped = onDropped
        self.onSilentDrop = onSilentDrop
        self.runLater = runLater
    }

    /// Whether the event may pass. Events posted by the gate itself must not come back here.
    public func handle(_ event: Event, isPaste: Bool) -> Bool {
        let isQueued = lock.withLock { () -> Bool in
            guard waiting != nil else { return false }
            isCut = isCut || isPaste
            if !isCut { held.append(event) }
            return true
        }
        if isQueued { return false }
        guard isPaste else { return true }

        let ticket = Ticket()
        prepare { [weak self] verdict in self?.finish(ticket, verdict) }
        _ = ticket.done.wait(timeout: .now() + limit)
        let verdict = lock.withLock { () -> SafePasteVerdict? in
            if let verdict = ticket.verdict { return verdict }
            ticket.isLate = true
            waiting = ticket
            held = [event]
            return nil
        }
        if let verdict {
            if verdict == .refused { onDropped() }
            return verdict == .ready
        }
        runLater(patience) { [weak self] in
            guard let self else { return }
            let wasCut = lock.withLock { isCut }
            // Once is enough: a queue that was cut reports itself.
            if finish(ticket, .refused), !wasCut { onSilentDrop() }
        }
        return false
    }

    /// False when the ticket had its verdict already.
    @discardableResult
    private func finish(_ ticket: Ticket, _ verdict: SafePasteVerdict) -> Bool {
        lock.lock()
        guard ticket.verdict == nil else {
            lock.unlock()
            return false
        }
        ticket.verdict = verdict
        guard ticket.isLate else {
            lock.unlock()
            ticket.done.signal()
            return true
        }
        // Posted before the lock opens, so that no key typed now overtakes the held ones.
        post(verdict == .ready ? held : Array(held.dropFirst()))
        held = []
        waiting = nil
        let wasCut = isCut
        isCut = false
        lock.unlock()
        if verdict == .refused { onDropped() }
        if wasCut { onSilentDrop() }
        return true
    }
}
