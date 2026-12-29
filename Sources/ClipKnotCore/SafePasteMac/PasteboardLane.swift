import Foundation

/// Gives the pasteboard one owner while safe paste is on: the main thread.
///
/// An `NSPasteboard` keeps a cache that two threads must not touch at once, or AppKit ends the
/// process. AppKit itself uses the pasteboard on the main thread, so no lock of ClipKnot's own
/// would be enough. While safe paste is off, whoever reads on a thread of its own still does.
public final class PasteboardLane: @unchecked Sendable {
    public static let shared = PasteboardLane()

    private let mainQueue = DispatchSpecificKey<Bool>()

    /// Guards everything below, and wakes who waits for a change of it.
    private let condition = NSCondition()
    private var jobs: [@Sendable () -> Void] = []
    private var claims = 0
    private var directAccesses = 0

    init() {
        DispatchQueue.main.setSpecific(key: mainQueue, value: true)
    }

    private var isOnMain: Bool {
        Thread.isMainThread || DispatchQueue.getSpecific(key: mainQueue) == true
    }

    // MARK: - Access

    /// Runs `body` on the main thread and waits for it.
    func onMain<T: Sendable>(_ body: @escaping @Sendable () -> T) -> T {
        if isOnMain { return body() }
        let result = Result<T>()
        condition.lock()
        jobs.append { result.finish(body()) }
        condition.broadcast()
        condition.unlock()
        DispatchQueue.main.async { self.runJobs() }
        return result.wait()
    }

    /// Runs `body` on the calling thread as long as safe paste is off, otherwise on the main one.
    func access<T: Sendable>(_ body: @escaping @Sendable () -> T) -> T {
        if isOnMain { return body() }
        condition.lock()
        guard claims == 0 else {
            condition.unlock()
            return onMain(body)
        }
        directAccesses += 1
        condition.unlock()
        defer {
            condition.lock()
            directAccesses -= 1
            condition.broadcast()
            condition.unlock()
        }
        return body()
    }

    /// From here on every access goes to the main thread. Returns once those under way on other
    /// threads are done, so it must not be called on the main thread.
    func claim() {
        condition.lock()
        claims += 1
        while directAccesses > 0 { condition.wait() }
        condition.unlock()
    }

    func release() {
        condition.lock()
        claims -= 1
        condition.unlock()
    }

    // MARK: - Waiting

    /// Runs `work` on `queue` and waits for it. The main thread serves the pasteboard meanwhile:
    /// the work may need it, and would wait for ever otherwise.
    ///
    /// - Returns: false when it took longer than `timeout`; the work goes on then.
    @discardableResult
    func run(
        on queue: DispatchQueue, timeout: TimeInterval = 24 * 60 * 60,
        _ work: @escaping @Sendable () -> Void = {}
    ) -> Bool {
        let end = Date(timeIntervalSinceNow: timeout)
        let isOnMain = self.isOnMain
        let progress = Progress()
        queue.async { [condition] in
            work()
            condition.lock()
            progress.isDone = true
            condition.broadcast()
            condition.unlock()
        }
        condition.lock()
        defer { condition.unlock() }
        while !progress.isDone {
            if isOnMain, !jobs.isEmpty {
                let job = jobs.removeFirst()
                condition.unlock()
                job()
                condition.lock()
            } else if !condition.wait(until: end) {
                return progress.isDone
            }
        }
        return true
    }

    private func runJobs() {
        while true {
            condition.lock()
            guard !jobs.isEmpty else { return condition.unlock() }
            let job = jobs.removeFirst()
            condition.unlock()
            job()
        }
    }

    /// Guarded by the condition of the lane.
    private final class Progress: @unchecked Sendable {
        var isDone = false
    }

    private final class Result<T: Sendable>: @unchecked Sendable {
        private let done = DispatchSemaphore(value: 0)
        private var value: T?

        func finish(_ value: T) {
            self.value = value
            done.signal()
        }

        func wait() -> T {
            done.wait()
            // Set before the signal.
            return value!
        }
    }
}
