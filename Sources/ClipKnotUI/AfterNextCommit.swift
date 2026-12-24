import Foundation

/// Runs work once the current update has reached the screen.
///
/// A fixed delay is not enough: a short one still lands in the same frame as the change that
/// scheduled it. The main run loop is about to wait only after it has committed the current
/// update, so the action follows from there.
@MainActor enum AfterNextCommit {
    static func run(_ action: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max
        ) { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}
