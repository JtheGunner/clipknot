import AppKit
import Foundation

/// Remembers which app was frontmost when, so a copy is attributed to the app that made it even
/// when the user switches away before the next poll. Needs to be created on the main thread.
///
/// macOS reports an app switch through the main run loop, so a busy main thread learns of it late
/// and the switch gets a late date. `sources` therefore also asks which app is in front right now.
/// An app that came to the front and left it again while the main thread was busy can still be
/// missed for a copy it made in that time.
public final class FrontmostApplicationTracker: SourceAppProviding, @unchecked Sendable {
    private static let capacity = 64

    private let lock = NSLock()
    private var activations: [(date: Date, context: CopyContext)]
    private var observer: NSObjectProtocol?
    private let frontmost: @Sendable () -> CopyContext?

    public convenience init(now: Date = Date()) {
        self.init(now: now) { NSWorkspace.shared.frontmostApplication.map(Self.context(of:)) }
    }

    init(now: Date, frontmost: @escaping @Sendable () -> CopyContext?) {
        self.frontmost = frontmost
        activations = [(now, frontmost() ?? CopyContext())]
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil
        ) { [weak self] notification in
            let app =
                notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication
            self?.record(app.map(Self.context(of:)) ?? CopyContext(), at: Date())
        }
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    func record(_ context: CopyContext, at date: Date) {
        lock.withLock {
            activations.append((date, context))
            if activations.count > Self.capacity { activations.removeFirst() }
        }
    }

    /// Meant to be called right after the read that ended the window: the app in front now is
    /// always among the results.
    public func sources(from start: Date, to end: Date) -> [CopyContext] {
        let current = frontmost()
        return lock.withLock {
            let atStart = activations.last { $0.date <= start } ?? activations.first
            let during = activations.filter { $0.date > start && $0.date <= end }
            var result: [CopyContext] = []
            for context in [atStart?.context] + during.map(\.context) + [current] {
                guard let context, result.last != context else { continue }
                result.append(context)
            }
            return result
        }
    }

    private static func context(of app: NSRunningApplication) -> CopyContext {
        CopyContext(appBundleID: app.bundleIdentifier, appName: app.localizedName)
    }
}
