import Dispatch
import Foundation

/// The one way to an `NSPasteboard` from code that may run in the background: the work runs on
/// the main thread, and the caller waits for it. AppKit keeps a cache per pasteboard that breaks,
/// and can end the app, when two threads use the pasteboard at the same time.
///
/// The work is handed to the main run loop, not to the main queue. An alert opened from a main
/// queue block or a task keeps that queue standing still until it is closed, while its own run
/// loop still takes this work.
///
/// The work is `@MainActor`, so the compiler lets it use `OwnCopyWriter`, which no background code
/// can reach directly.
///
/// Needs a running main run loop, as in the app. The main thread must never wait without a limit
/// for a thread that calls `onMain(_:)`.
enum PasteboardLane {
    /// Runs the work on the main thread and returns its result, however long the main thread is
    /// busy. Called on the main thread, it runs the work directly.
    static func onMain<Value: Sendable>(
        _ work: @escaping @MainActor @Sendable () -> Value
    ) -> Value {
        if Thread.isMainThread { return MainActor.assumeIsolated(work) }
        let job = Job(work)
        job.enqueue()
        return job.result()
    }

    /// Like `onMain(_:)`, but nil when the main thread has not begun the work within the limit.
    /// The work is then withdrawn and never runs. Work that has begun is waited for.
    static func onMain<Value: Sendable>(
        limit: DispatchTimeInterval, _ work: @escaping @MainActor @Sendable () -> Value
    ) -> Value? {
        if Thread.isMainThread { return MainActor.assumeIsolated(work) }
        let job = Job(work)
        job.enqueue()
        return job.result(beginningWithin: limit)
    }

    private final class Job<Value: Sendable>: @unchecked Sendable {
        private enum State {
            case waiting, begun, withdrawn
            case finished(Value)
        }

        private let work: @MainActor @Sendable () -> Value
        private let lock = NSLock()
        private var state = State.waiting
        private let finished = DispatchSemaphore(value: 0)

        init(_ work: @escaping @MainActor @Sendable () -> Value) {
            self.work = work
        }

        func enqueue() {
            let mainLoop = CFRunLoopGetMain()
            CFRunLoopPerformBlock(mainLoop, CFRunLoopMode.commonModes.rawValue) { self.run() }
            CFRunLoopWakeUp(mainLoop)
        }

        func result() -> Value {
            finished.wait()
            guard case .finished(let value) = lock.withLock({ state }) else {
                preconditionFailure("Only finished work signals")
            }
            return value
        }

        func result(beginningWithin limit: DispatchTimeInterval) -> Value? {
            if finished.wait(timeout: .now() + limit) == .success {
                finished.signal()
            } else if withdraw() {
                return nil
            }
            return result()
        }

        /// False when the work has already begun.
        private func withdraw() -> Bool {
            lock.withLock {
                guard case .waiting = state else { return false }
                state = .withdrawn
                return true
            }
        }

        private func run() {
            let mayBegin = lock.withLock {
                guard case .waiting = state else { return false }
                state = .begun
                return true
            }
            guard mayBegin else { return }
            let value = MainActor.assumeIsolated(work)
            lock.withLock { state = .finished(value) }
            finished.signal()
        }
    }
}
