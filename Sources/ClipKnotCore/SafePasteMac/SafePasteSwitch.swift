import Foundation

/// The tap that holds paste keys back, replaceable in tests.
@MainActor
public protocol SafePasteKeyTapping: AnyObject {
    var isRunning: Bool { get }
    /// Returns false without the permission.
    @discardableResult func start() -> Bool
    func stop()
    /// Switches the tap on again if the system switched it off.
    func revive()
}

/// Turns safe paste on and off as the switch in Settings says, at once. While it is off there is
/// no tap, no observer and no timer.
@MainActor
public final class SafePasteSwitch {
    /// How often the permission and the tap are looked at.
    private static let checkInterval: TimeInterval = 5

    private let control: SafePasteControl
    private let runner: SafePasteRunner
    private let tap: any SafePasteKeyTapping
    private let center: NotificationCenter
    private let activations: [Notification.Name]
    private let mayTap: @MainActor () -> Bool
    private let onSwitched: @MainActor (Bool) -> Void
    private let onNotAllowed: @MainActor () -> Void
    /// Whether the tap was allowed at the last look; nil before the first.
    private var wasAllowed: Bool?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?

    /// - Parameters:
    ///   - activations: told by `center` when another app may be in front.
    ///   - mayTap: whether the tap is allowed right now.
    ///   - onSwitched: runs after safe paste went on or off.
    ///   - onNotAllowed: runs once when the tap is not allowed although safe paste is on.
    public init(
        control: SafePasteControl, runner: SafePasteRunner, tap: any SafePasteKeyTapping,
        center: NotificationCenter, activations: [Notification.Name],
        mayTap: @escaping @MainActor () -> Bool,
        onSwitched: @escaping @MainActor (Bool) -> Void = { _ in },
        onNotAllowed: @escaping @MainActor () -> Void = {}
    ) {
        self.control = control
        self.runner = runner
        self.tap = tap
        self.center = center
        self.activations = activations
        self.mayTap = mayTap
        self.onSwitched = onSwitched
        self.onNotAllowed = onNotAllowed
    }

    /// Whether anything watches the system.
    var isFollowing: Bool { !observers.isEmpty || timer != nil || tap.isRunning }

    /// Applies the saved choice, and from now on every change of it.
    public func start() {
        control.observe { [weak self] in self?.apply() }
        if control.isEnabled { apply() }
    }

    /// The user's clip comes back to the pasteboard. For the end of the app: the choice and the
    /// secrets behind the placeholders stay.
    public func quit() {
        stopFollowing()
        runner.stop()
    }

    private func apply() {
        guard control.isEnabled != runner.isActive else { return }
        if control.isEnabled {
            runner.start()
            follow()
        } else {
            stopFollowing()
            runner.stop(forgets: true)
        }
        onSwitched(control.isEnabled)
    }

    private func follow() {
        for name in activations {
            observers.append(
                // Not with the main queue, for which the sender would wait.
                center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.applicationDidChange() }
                })
        }
        // The permission can come and go at any time, and nothing tells.
        let timer = Timer(timeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTap() }
        }
        timer.tolerance = Self.checkInterval / 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refreshTap()
    }

    private func applicationDidChange() {
        // It may have been switched off since.
        guard runner.isActive else { return }
        runner.applicationDidChange()
        refreshTap()
    }

    private func stopFollowing() {
        for observer in observers { center.removeObserver(observer) }
        observers = []
        timer?.invalidate()
        timer = nil
        wasAllowed = nil
        tap.stop()
    }

    private func refreshTap() {
        let isAllowed = mayTap()
        if !isAllowed, wasAllowed != false { onNotAllowed() }
        wasAllowed = isAllowed
        if isAllowed {
            if tap.isRunning { tap.revive() } else { tap.start() }
        } else {
            tap.stop()
        }
        runner.setAnnouncesSwaps(!tap.isRunning)
    }
}
