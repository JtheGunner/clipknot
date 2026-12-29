import AppKit
import ApplicationServices
import ClipKnotCore
import ClipKnotUI
import os

/// Wires safe paste to the system: the policy, the key tap, the app in front, the notices, the log
/// and the command that pastes the original.
@MainActor
final class SafePasteController {
    private nonisolated static let logger = Logger(
        subsystem: AppInfo.bundleIdentifier, category: "safe-paste")
    /// How often the policy file and the tap are looked at.
    private static let checkInterval: TimeInterval = 15
    /// How long the original waits for a paste ClipKnot cannot make itself.
    private static let manualPasteTime: TimeInterval = 10

    let runner: SafePasteRunner
    private let control: SafePasteControl
    private let rules: CurrentSafePasteRules
    private let tap: SafePasteTap
    private let log: SafePasteLog?
    /// Nil for a normal launch. A sandbox run reads no keys, no policy and no Keychain.
    private let sandbox: Sandbox?
    private let originalShortcut: @MainActor () -> String
    private let onSwitched: @MainActor () -> Void
    private let notice = NoticeHUD()
    private var policyStamp: String?
    private var timer: Timer?
    private var hasAskedForAccessibility = false
    private var isAskingForReason = false

    init(
        control: SafePasteControl, readAhead: @escaping @Sendable () -> Void,
        originalShortcut: @escaping @MainActor () -> String,
        onSwitched: @escaping @MainActor () -> Void
    ) {
        self.control = control
        self.originalShortcut = originalShortcut
        self.onSwitched = onSwitched
        let sandbox = (try? Sandbox(environment: ProcessInfo.processInfo.environment)) ?? nil
        self.sandbox = sandbox
        let rules = CurrentSafePasteRules()
        self.rules = rules
        let log =
            sandbox == nil ? SafePasteLog(defaultFolder: Self.logFolder, onError: Self.report) : nil
        self.log = log

        // The runner calls back from its own queue; the controller exists only after it.
        let relay = Relay()
        let runner = SafePasteRunner(
            board: SystemSafePasteBoard(), forms: Self.forms(for: rules.value),
            reader: SafePasteTargetReader(
                source: .system(), classify: { rules.value.rule(for: $0) }),
            store: sandbox == nil
                ? KeychainSafePasteVaultStore() : InMemorySafePasteVaultStore(),
            hooks: SafePasteRunner.Hooks(
                willReplace: readAhead,
                onNotice: { notice in Task { @MainActor in relay.controller?.show(notice) } },
                onEvent: { event in
                    guard let policy = rules.value.auditPolicy else { return }
                    log?.append(event.auditEvents, policy: policy)
                },
                onError: Self.report))
        self.runner = runner
        tap = SafePasteTap(prepare: { runner.preparePaste($0) })
        relay.controller = self
    }

    @MainActor private final class Relay {
        weak var controller: SafePasteController?
    }

    private nonisolated static func report(_ error: Error) {
        // Never log copied content, only the error.
        logger.error("Safe paste: \(String(describing: error), privacy: .public)")
    }

    private static var logFolder: URL {
        let support =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return support.appendingPathComponent(AppInfo.supportDirectoryName, isDirectory: true)
            .appendingPathComponent("safe-paste-log", isDirectory: true)
    }

    private static func forms(for rules: SafePasteRules) -> SafePasteForms {
        rules.forms(recognizer: VisionTextRecognizer())
    }

    // MARK: - Running

    var isEnabled: Bool { rules.value.isEnabled }
    var isLocked: Bool { rules.value.isLocked }

    func start() {
        control.observe { [weak self] in
            Task { @MainActor in self?.apply() }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
        ] {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isEnabled else { return }
                    self.runner.applicationDidChange()
                    self.refreshTap()
                }
            }
        }
        let timer = Timer(timeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = Self.checkInterval / 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        apply(isLaunch: true)
    }

    /// The user's clip comes back to the pasteboard. For the end of the app.
    func stop() {
        timer?.invalidate()
        tap.stop()
        runner.stop()
        log?.flush()
    }

    /// Another policy can arrive and the permission can come or go at any time.
    private func check() {
        if sandbox == nil, ManagedSafePastePolicy.stamp() != policyStamp { apply() }
        refreshTap()
    }

    /// Brings everything in line with the policy and the settings.
    private func apply(isLaunch: Bool = false) {
        let before = rules.value
        var managed = before.managed
        if sandbox == nil {
            // Before the reading: a file that changes in between is read again at the next check.
            let stamp = ManagedSafePastePolicy.stamp()
            if isLaunch || stamp != policyStamp { managed = .load() }
            policyStamp = stamp
        }
        let new = SafePasteRules(
            managed: managed, isSwitchedOn: control.isSwitchedOn, choices: control.choices)
        rules.value = new
        if managed != before.managed || isLaunch {
            runner.configure(forms: Self.forms(for: new), vaultLifetime: new.vaultLifetime)
        }
        if new.isEnabled, !runner.isActive { runner.start() }
        if !new.isEnabled, runner.isActive { runner.stop() }
        runner.rulesDidChange()
        refreshTap()
        if !isLaunch { logChange(from: before, to: new) }
        onSwitched()
    }

    private func logChange(from old: SafePasteRules, to new: SafePasteRules) {
        guard let policy = new.auditPolicy ?? old.auditPolicy else { return }
        var events: [SafePasteAudit.Event] = []
        if old.managed != new.managed { events.append(.init(kind: .policyChanged)) }
        if old.isEnabled != new.isEnabled {
            events.append(.init(kind: new.isEnabled ? .enabled : .disabled))
        }
        log?.append(events, policy: policy)
    }

    private func refreshTap() {
        if isEnabled, sandbox == nil, AXIsProcessTrusted() {
            if tap.isRunning { tap.revive() } else { tap.start() }
        } else {
            tap.stop()
        }
        runner.setAnnouncesSwaps(!tap.isRunning)
    }

    /// Returns false when the choice could not be saved.
    func setEnabled(_ value: Bool) -> Bool {
        do {
            try control.setEnabled(value)
            return true
        } catch {
            Self.report(error)
            return false
        }
    }

    // MARK: - Paste original

    /// Pastes the user's clip as it was copied, or an answer with every value, into the app in
    /// front.
    func pasteOriginal() {
        guard !isAskingForReason else { return }
        pasteOriginal(reason: nil)
    }

    private func pasteOriginal(reason: SafePasteAudit.Reason?) {
        let target = NSWorkspace.shared.frontmostApplication.map {
            PasteTarget(processID: $0.processIdentifier, bundleID: $0.bundleIdentifier)
        }
        let canPaste = AXIsProcessTrusted()
        runner.prepareOriginal(
            permission: rules.value.original, reason: reason,
            lasting: canPaste ? SafePasteClipboard.readingTime : Self.manualPasteTime
        ) { [weak self] outcome in
            Task { @MainActor in
                guard let self else { return }
                switch outcome {
                case .refused: break
                case .needsReason: self.askForReason(then: target)
                case .ready where canPaste: SystemPaste().sendPaste()
                case .ready:
                    self.notice.show(
                        String(
                            localized:
                                "The original is on the clipboard for 10 seconds. Paste it with ⌘V."
                        ), for: .seconds(5))
                }
            }
        }
    }

    private func askForReason(then target: PasteTarget?) {
        isAskingForReason = true
        defer { isAskingForReason = false }
        let alert = NSAlert()
        alert.messageText = String(localized: "Paste the original?")
        alert.informativeText = String(
            localized:
                "Your organisation asks for a reason. The log holds the reason, never the content.")
        let choice = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26))
        choice.addItems(withTitles: SafePasteAudit.Reason.allCases.map(\.title))
        alert.accessoryView = choice
        let cancel = alert.addDefaultCancelButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Paste original"))
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal(cancellingOnEscapeWith: cancel)
        let reason = SafePasteAudit.Reason.allCases[max(choice.indexOfSelectedItem, 0)]
        Task {
            // Back to where the user was, also when they changed their mind.
            guard let target, await SystemPaste().activate(target),
                answer == .alertSecondButtonReturn
            else { return }
            pasteOriginal(reason: reason)
        }
    }

    // MARK: - What the user sees

    private func show(_ notice: SafePasteNotice) {
        self.notice.show(text(for: notice), for: .seconds(4))
    }

    private func text(for notice: SafePasteNotice) -> String {
        let shortcut = originalShortcut()
        switch notice {
        case .replaced(let count):
            guard rules.value.original != .forbidden else {
                return String(localized: "\(count) secrets replaced")
            }
            return String(localized: "\(count) secrets replaced – \(shortcut) pastes the original")
        case .keptOut:
            return String(localized: "Not pasted: the clipboard holds a secret.")
        case .unreadable:
            return String(localized: "Not pasted: the clipboard could not be checked for secrets.")
        case .notPasted:
            return String(localized: "Not pasted: another app came to the front.")
        case .originalForbidden:
            return String(localized: "Your organisation does not allow pasting the original here.")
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

    /// The menu bar item: what holds and what is on the clipboard now.
    var menuTitle: String {
        if isEnabled, runner.state.isProtecting {
            return String(localized: "Safe paste: placeholders on the clipboard")
        }
        guard isLocked else { return String(localized: "Safe paste") }
        return String(localized: "Safe paste (managed)")
    }

    // MARK: - Settings

    var settingsAccess: SettingsServices.SafePasteAccess {
        SettingsServices.SafePasteAccess(
            control: control, rules: { [rules] in rules.value },
            state: { [runner] in runner.state },
            isKeyTapSupported: sandbox == nil, isKeyTapRunning: { [tap] in tap.isRunning },
            originalShortcut: { [weak self] in self?.originalShortcut() ?? "" },
            requestAccessibility: { [weak self] in self?.requestAccessibility() },
            forgetAll: { [runner] in runner.forgetAll() })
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

extension SafePasteAudit.Reason {
    fileprivate var title: String {
        switch self {
        case .notASecret: String(localized: "It is no secret")
        case .testValue: String(localized: "It is a test value")
        case .signIn: String(localized: "I am signing in")
        case .toolNeedsIt: String(localized: "The tool needs it")
        case .other: String(localized: "Another reason")
        }
    }
}
