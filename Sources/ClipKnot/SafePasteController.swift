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
    /// How long the original waits for a paste ClipKnot cannot make itself.
    private static let manualPasteTime: TimeInterval = 10
    /// A sandbox run uses no Keychain, and reads no keys unless it is asked to.
    private static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment[Sandbox.environmentKey] != nil
    }

    private static var mayReadKeys: Bool {
        !isSandboxed || ProcessInfo.processInfo.environment[Sandbox.keyTapKey] == "1"
    }

    let runner: SafePasteRunner
    private let control: SafePasteControl
    private let tap: SafePasteTap
    private let notice = NoticeHUD()
    private let safePasteSwitch: SafePasteSwitch
    /// The shortcut the user set for an action; nil when it does not work.
    private let shortcut: @MainActor (ShortcutAction) -> KeyShortcut?
    private var hasAskedForAccessibility = false

    init(
        control: SafePasteControl, readAhead: @escaping @Sendable () -> Void,
        shortcut: @escaping @MainActor (ShortcutAction) -> KeyShortcut?,
        onSwitched: @escaping @MainActor () -> Void
    ) {
        self.control = control
        self.shortcut = shortcut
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
        tap = SafePasteTap(
            prepare: { runner.preparePaste($0) },
            onSilentDrop: { Task { @MainActor in relay.controller?.show(.notPasted) } })
        safePasteSwitch = SafePasteSwitch(
            control: control, runner: runner, tap: tap,
            center: NSWorkspace.shared.notificationCenter,
            activations: [
                NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
            ],
            mayTap: { Self.mayReadKeys && AXIsProcessTrusted() },
            onSwitched: { _ in onSwitched() },
            onNotAllowed: { relay.controller?.tellThatNothingIsReplaced() })
        relay.controller = self
    }

    @MainActor private final class Relay {
        weak var controller: SafePasteController?
    }

    /// Runs safe paste if it is switched on, and follows the switch in Settings.
    func start() { safePasteSwitch.start() }

    /// The user's clip comes back to the pasteboard. For the end of the app.
    func stop() { safePasteSwitch.quit() }

    // MARK: - Pastes on demand

    /// Pastes the user's clip as it was copied, or an answer with every value, into the app in
    /// front.
    func pasteOriginal() {
        runner.prepareOriginal(
            lasting: Self.pasteTime,
            paste(
                orTell: String(
                    localized: "The original is on the clipboard for 10 seconds. Paste it with ⌘V.")
            ))
    }

    /// Pastes the user's clip with placeholders into the app in front, whatever that is.
    func pastePlaceholders() {
        runner.preparePlaceholders(
            lasting: Self.pasteTime,
            paste(
                orTell: String(
                    localized:
                        "The text with placeholders is on the clipboard for 10 seconds. Paste it with ⌘V."
                )))
    }

    private static var pasteTime: TimeInterval {
        AXIsProcessTrusted() ? SafePasteClipboard.readingTime : manualPasteTime
    }

    /// Presses ⌘V once the clipboard is ready, or says that the user has to.
    private func paste(orTell message: String) -> @Sendable (Bool) -> Void {
        { [weak self] isReady in
            guard isReady else { return }
            Task { @MainActor in
                if AXIsProcessTrusted() { return SystemPaste().sendPaste() }
                self?.notice.show(message, for: .seconds(5))
            }
        }
    }

    // MARK: - What the user sees

    private func show(_ notice: SafePasteNotice) {
        self.notice.show(text(for: notice), for: .seconds(4))
    }

    /// Without the permission every place gets the original. That must not go unnoticed.
    private func tellThatNothingIsReplaced() {
        guard !AXIsProcessTrusted() else { return }
        notice.show(
            String(localized: "Safe paste needs Accessibility. Until then nothing is replaced."),
            for: .seconds(6))
    }

    private func text(for notice: SafePasteNotice) -> String {
        let shortcut = self.shortcut(.pasteOriginal)?.display ?? "–"
        switch notice {
        case .replaced(let count):
            return String(localized: "\(count) secrets replaced – \(shortcut) pastes the original")
        case .keptOut:
            return String(localized: "Not pasted: the clipboard holds a secret.")
        case .unreadable:
            return String(localized: "Not pasted: the clipboard could not be checked for secrets.")
        case .notPasted:
            return String(localized: "Not pasted: another app came to the front.")
        case .answer(let restored, let unresolved, let withheld):
            var parts: [String] = []
            if restored > 0 {
                parts.append(String(localized: "\(restored) real values put back into the answer"))
            }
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
            control: control, isKeyTapSupported: Self.mayReadKeys,
            isKeyTapRunning: { [tap] in tap.isRunning },
            shortcut: { [shortcut] in shortcut($0)?.display },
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
