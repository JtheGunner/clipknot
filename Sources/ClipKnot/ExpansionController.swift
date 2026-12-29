import AppKit
import ClipKnotCore
import ClipKnotUI
import os

/// Wires the abbreviation expansion to the system: the key tap, the template form and what makes
/// the typed text stale (another app, sleep, a locked screen).
@MainActor
final class ExpansionController {
    private nonisolated static let logger = Logger(
        subsystem: AppInfo.bundleIdentifier, category: "expansion")

    /// A sandbox run must never read keys or ask for permissions.
    private static var isSupported: Bool {
        ProcessInfo.processInfo.environment[Sandbox.environmentKey] == nil
    }

    private let expander: TextExpander
    private let coordinator: PasteCoordinator
    private var observers: [NSObjectProtocol] = []

    init(control: ExpansionControl, store: TextExpansionStore, modules: ModuleSwitches) {
        let notice = NoticeHUD()
        let coordinator = PasteCoordinator(writer: OwnCopyWriter(), system: SystemPaste())
        self.coordinator = coordinator
        expander = TextExpander(
            system: SystemExpansion(), tap: KeyEventTap(), control: control, store: store,
            modules: modules,
            coordinator: coordinator,
            isSupported: Self.isSupported,
            askFields: {
                TemplateFormController.ask(templateName: $0, fields: $1, onKeyboardTaken: $2)
            },
            onFailure: { notice.show(String(localized: "The abbreviation was not replaced.")) },
            onError: { error in
                // Never log typed or stored text, only the error.
                Self.logger.error(
                    "Abbreviation expansion failed: \(String(describing: error), privacy: .public)"
                )
            })
        control.observe { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Starts watching the system and starts the tap when everything needed is there.
    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.didActivateApplicationNotification, on: workspace) {
            $0.applicationDidChange()
        }
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            observe(name, on: workspace) { $0.clear() }
        }
        observe(
            Notification.Name("com.apple.screenIsLocked"),
            on: DistributedNotificationCenter.default()
        ) { $0.clear() }
        refresh()
    }

    /// Lets safe paste write what replaces an abbreviation.
    func attach(protection: any PasteProtecting) {
        coordinator.protection = protection
    }

    func refresh() {
        expander.refresh()
    }

    /// What the settings area needs to show and ask for the two permissions.
    static var settingsAccess: SettingsServices.ExpansionAccess {
        SettingsServices.ExpansionAccess(
            isSupported: isSupported,
            isInputMonitoringGranted: { CGPreflightListenEventAccess() },
            isAccessibilityGranted: { SystemExpansion().isAccessibilityGranted },
            requestInputMonitoring: { _ = CGRequestListenEventAccess() },
            requestAccessibility: { _ = SystemContext.requestAccessibility() },
            openPrivacyPane: { pane in
                let address = "x-apple.systempreferences:com.apple.preference.security?\(pane)"
                if let url = URL(string: address) { NSWorkspace.shared.open(url) }
            })
    }

    private func observe(
        _ name: Notification.Name, on center: NotificationCenter,
        action: @escaping @MainActor @Sendable (TextExpander) -> Void
    ) {
        let expander = self.expander
        observers.append(
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { action(expander) }
            })
    }
}
