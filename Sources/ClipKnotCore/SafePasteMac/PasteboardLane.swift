import Foundation

/// Gives the pasteboard one owner while safe paste is on: the main thread.
///
/// An `NSPasteboard` keeps a cache that two threads must not touch at once, or AppKit ends the
/// process. AppKit itself uses the pasteboard on the main thread, so no lock of ClipKnot's own
/// would be enough. While safe paste is off, whoever reads on a thread of its own still does.
///
/// The main thread must never wait without a limit for a thread that waits here without one: both
/// would wait for ever. It waits for safe paste only in `run`, which serves the pasteboard
/// meanwhile, and for the scriptable interface when the app quits, which therefore uses `access`
/// with a limit.
public final class PasteboardLane: @unchecked Sendable {
    public static let shared = PasteboardLane()

    /// One key for all lanes, never freed: the main queue keeps the value under the address of the
    /// key, and another key that gets the address later would find it.
    private static let mainQueue: DispatchSpecificKey<Bool> = {
        let key = DispatchSpecificKey<Bool>()
        DispatchQueue.main.setSpecific(key: key, value: true)
        return key
    }()

    /// Guards everything below, and wakes who waits for a change of it.
    private let condition = NSCondition()
    private var jobs: [Job] = []
    private var claims = 0
    private var directAccesses = 0

    private var isOnMain: Bool {
        Thread.isMainThread || DispatchQueue.getSpecific(key: Self.mainQueue) == true
    }

    // MARK: - Access

    /// Runs `body` on the main thread and waits for it.
    func onMain<T: Sendable>(_ body: @escaping @Sendable () -> T) -> T {
        if isOnMain { return body() }
        let result = Result<T>()
        post(Job { result.finish(body()) })
        result.done.wait()
        // Set before the signal.
        return result.value!
    }

    /// The same, but gives up after `limit`: `body` does not run then, and the result is nil. A
    /// `body` that has begun by then is waited for.
    private func onMain<T: Sendable>(
        limit: TimeInterval, _ body: @escaping @Sendable () -> T
    ) -> T? {
        if isOnMain { return body() }
        let result = Result<T>()
        let job = Job { result.finish(body()) }
        post(job)
        if result.done.wait(timeout: .now() + limit) == .success { return result.value }
        let isWithdrawn = condition.withLock { () -> Bool in
            guard let index = jobs.firstIndex(where: { $0 === job }) else { return false }
            jobs.remove(at: index)
            return true
        }
        if isWithdrawn { return nil }
        result.done.wait()
        return result.value
    }

    private func post(_ job: Job) {
        condition.lock()
        jobs.append(job)
        condition.broadcast()
        condition.unlock()
        DispatchQueue.main.async { self.runJobs() }
    }

    /// Runs `body` on the calling thread as long as safe paste is off, otherwise on the main one.
    func access<T: Sendable>(_ body: @escaping @Sendable () -> T) -> T {
        direct(body) ?? onMain(body)
    }

    /// The same, but nil when the main thread is not free within `limit`; nothing happened then.
    func access<T: Sendable>(
        limit: TimeInterval, _ body: @escaping @Sendable () -> T
    ) -> T? {
        direct(body) ?? onMain(limit: limit, body)
    }

    /// Nil when the main thread has to do it.
    private func direct<T>(_ body: () -> T) -> T? {
        if isOnMain { return body() }
        condition.lock()
        guard claims == 0 else {
            condition.unlock()
            return nil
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
        on queue: DispatchQueue, timeout: TimeInterval, _ work: @escaping @Sendable () -> Void = {}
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
                job.run()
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
            job.run()
        }
    }

    private final class Job: Sendable {
        let run: @Sendable () -> Void
        init(_ run: @escaping @Sendable () -> Void) { self.run = run }
    }

    /// Guarded by the condition of the lane.
    private final class Progress: @unchecked Sendable {
        var isDone = false
    }

    private final class Result<T: Sendable>: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        /// Read only after `done`.
        private(set) var value: T?

        func finish(_ value: T) {
            self.value = value
            done.signal()
        }
    }
}
