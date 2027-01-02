import ClipKnotCore
import Foundation

/// Polls the pasteboard four times a second. The timer, the capture pipeline and the database work
/// run on a private queue, so the main thread stays free for the interface. Only the pasteboard
/// itself is read on the main thread (by SystemPasteboard): AppKit may crash when two threads use
/// one pasteboard at the same time.
final class ClipboardWatcher: @unchecked Sendable {
    private static let interval: DispatchTimeInterval = .milliseconds(250)

    private let queue = DispatchQueue(label: "li.wuermli.clipknot.watcher", qos: .utility)
    private let poller: ClipboardPoller
    private var timer: DispatchSourceTimer?

    init(poller: ClipboardPoller) {
        self.poller = poller
    }

    /// Reads the pasteboard now and records it soon. For whoever is about to replace a copy that
    /// the next poll would have come too late for.
    func readAhead() {
        guard let snapshot = SystemPasteboard().snapshot() else { return }
        let readAt = Date()
        queue.async { [poller] in poller.record(ahead: snapshot, readAt: readAt) }
    }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(
                deadline: .now() + Self.interval, repeating: Self.interval,
                leeway: .milliseconds(50))
            timer.setEventHandler { [poller] in poller.poll() }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
        }
    }
}
