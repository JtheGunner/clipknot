import AppKit
import ApplicationServices
import ClipKnotCore
import ClipKnotUI
import os

/// Wires safe paste to the system: the key tap, the app in front, the notices and the command that
/// pastes the original. While it is switched off nothing of it runs.
@MainActor
final class SafePasteController {
    private nonisolated static let logger = Logger(
        subsystem: AppInfo.bundleIdentifier, category: "safe-paste")
    /// How often the permission and the tap are looked at.
    private static let checkInterval: TimeInterval = 5
    /// How long the original waits for a paste ClipKnot cannot make itself.
    private static let manualPasteTime: TimeInterval = 10
    /// A sandbox run reads no keys and uses no Keychain.
    private static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment[Sandbox.environmentKey] != nil
    }

    let runner: SafePasteRunner
    private let control: SafePasteControl
    private let tap: SafePasteTap
    private let notice = NoticeHUD()
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    /// Held only while safe paste is on, so that nobody loses a combination to it.
    private var originalHotKey: GlobalHotKey?
    private var originalShortcut: KeyShortcut?
    private var hasAskedForAccessibility = false

    init(
        control: SafePasteControl, readAhead: @escaping @Sendable () -> Void
    ) {
        self.control = control
        // The runner calls back from its own queue; the controller exists only after it.
        let relay = Relay()
        let runner = SafePasteRunner(
            board: SystemSafePasteBoard(), forms: .standard(recognizer: VisionTextRecognizer()),
            reader: SafePasteTargetReader(source: .system(), classify: SafePasteTargetRule.init),
            store: Self.isSandboxed
                ? InMemorySafePasteVaultStore() : KeychainSafePasteVaultStore(),
            hooks: SafePasteRunner.Hooks(
                willReplace: readAhead,
                onNotice: { notice in Task { @MainActor in relay.controller?.show(notice) } },
                onError: { error in
                    // Never log copied content, only the error.
                    Self.logger.error(
                        "Safe paste: \(String(describing: error), privacy: .public)")
                }))
        self.runner = runner
        tap = SafePasteTap(prepare: { runner.preparePaste($0) })
        relay.controller = self
    }

    @MainActor private final class Relay {
        weak var controller: SafePasteController?
    }

    // MARK: - Running

    var isEnabled: Bool { control.isEnabled }

    func start() {
        control.observe { [weak self] in
            // Settings switches on the main thread and shows the result right away.
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.apply() }
            } else {
                Task { @MainActor in self?.apply() }
            }
        }
        if isEnabled { apply() }
    }

    /// The user's clip comes back to the pasteboard. For the end of the app.
    func stop() {
        stopFollowing()
        runner.stop()
    }

    private func apply() {
        if isEnabled {
            guard !runner.isActive else { return }
            runner.start()
            follow()
            holdShortcut()
        } else {
            guard runner.isActive else { return }
            stopFollowing()
            originalHotKey = nil
            originalShortcut = nil
            runner.stop(forgets: true)
        }
    }

    private func follow() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
        ] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.runner.applicationDidChange()
                        self?.refreshTap()
                    }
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

    private func stopFollowing() {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        timer?.invalidate()
        timer = nil
        tap.stop()
    }

    private func refreshTap() {
        if !Self.isSandboxed, AXIsProcessTrusted() {
            if tap.isRunning { tap.revive() } else { tap.start() }
        } else {
            tap.stop()
        }
        runner.setAnnouncesSwaps(!tap.isRunning)
    }

    // MARK: - Paste original

    /// ⌃⌥O, or with a further modifier when that belongs to another action or app.
    private func holdShortcut() {
        for extra in [ShortcutModifiers(), .shift, .command, [.shift, .command]] {
            let shortcut = KeyShortcut(
                keyCode: 31, modifiers: ShortcutModifiers([.control, .option]).union(extra))
            originalHotKey = GlobalHotKey(
                identifier: 80, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers.rawValue,
                action: { [weak self] in self?.pasteOriginal() })
            if originalHotKey != nil {
                originalShortcut = shortcut
                return
            }
        }
        Self.logger.error("The shortcut for the original could not be registered")
    }

    /// Pastes the user's clip as it was copied, or an answer with every value, into the app in
    /// front.
    private func pasteOriginal() {
        let canPaste = AXIsProcessTrusted()
        runner.prepareOriginal(
            lasting: canPaste ? SafePasteClipboard.readingTime : Self.manualPasteTime
        ) { [weak self] isReady in
            guard isReady else { return }
            Task { @MainActor in
                if canPaste { return SystemPaste().sendPaste() }
                self?.notice.show(
                    String(
                        localized:
                            "The original is on the clipboard for 10 seconds. Paste it with ⌘V."),
                    for: .seconds(5))
            }
        }
    }

    // MARK: - What the user sees

    private func show(_ notice: SafePasteNotice) {
        self.notice.show(text(for: notice), for: .seconds(4))
    }

    private func text(for notice: SafePasteNotice) -> String {
        let shortcut = originalShortcut?.display ?? "–"
        switch notice {
        case .replaced(let count):
            return String(localized: "\(count) secrets replaced – \(shortcut) pastes the original")
        case .keptOut:
            return String(localized: "Not pasted: the clipboard holds a secret.")
        case .unreadable:
            return String(localized: "Not pasted: the clipboard could not be checked for secrets.")
        case .notPasted:
            return String(localized: "Not pasted: another app came to the front.")
        case .answer(let unresolved, let withheld):
            var parts: [String] = []
            if withheld > 0 {
                parts.append(
                    String(
                        localized:
                            "\(withheld) secrets kept out of a link – \(shortcut) pastes them anyway"
                    ))
            }
            if unresolved > 0 {
                parts.append(
                    String(localized: "\(unresolved) unknown placeholders left as they are"))
            }
            return parts.joined(separator: " · ")
        }
    }

    // MARK: - Settings

    var settingsAccess: SettingsServices.SafePasteAccess {
        SettingsServices.SafePasteAccess(
            control: control, isKeyTapSupported: !Self.isSandboxed,
            isKeyTapRunning: { [tap] in tap.isRunning },
            originalShortcut: { [weak self] in self?.originalShortcut?.display ?? "–" },
            requestAccessibility: { [weak self] in self?.requestAccessibility() })
    }

    private func requestAccessibility() {
        _ = SystemContext.requestAccessibility()
        // The system asks only once; after that only its settings help.
        if hasAskedForAccessibility {
            let address =
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            if let url = URL(string: address) { NSWorkspace.shared.open(url) }
        }
        hasAskedForAccessibility = true
    }
}
