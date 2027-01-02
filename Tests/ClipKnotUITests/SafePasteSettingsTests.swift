import AppKit
import ClipKnotCore
import Testing

@testable import ClipKnotUI

@MainActor
@Suite struct SafePasteSettingsTests {
    @MainActor private final class System {
        let control = SafePasteControl()
        var isTapRunning = false
        var requests = 0
        var isAccessibilityGranted = false
        var isInputMonitoringGranted = false
        var inputMonitoringRequests = 0

        func model() -> SettingsModel {
            SettingsModel(
                services: SettingsServices(
                    expansionAccess: .init(
                        isInputMonitoringGranted: { [self] in isInputMonitoringGranted },
                        isAccessibilityGranted: { [self] in isAccessibilityGranted },
                        requestInputMonitoring: { [self] in inputMonitoringRequests += 1 }),
                    safePaste: .init(
                        control: control, isKeyTapSupported: true,
                        isKeyTapRunning: { [self] in isTapRunning },
                        requestAccessibility: { [self] in requests += 1 })))
        }
    }

    @Test func itIsOffAndOnlySwitchingItOnAsksForThePermission() {
        let system = System()
        let model = system.model()
        #expect(!model.isSafePasteEnabled)
        #expect(system.requests == 0)
        model.setSafePaste(true)
        #expect(model.isSafePasteEnabled && system.control.isEnabled)
        #expect(system.requests == 1)
        model.setSafePaste(false)
        #expect(!model.isSafePasteEnabled && !system.control.isEnabled)
        #expect(system.requests == 1)
        system.isTapRunning = true
        model.setSafePaste(true)
        #expect(system.requests == 1)
    }

    /// Tap running, Accessibility, Input Monitoring: what Settings says then.
    @Test(arguments: [
        (true, true, true, SafePasteReadiness.held),
        // Older systems hold the key back with Accessibility alone.
        (true, true, false, .held),
        (false, false, false, .nothingReplaced),
        (false, false, true, .nothingReplaced),
        (false, true, false, .needsInputMonitoring),
        (false, true, true, .needsRestart),
    ])
    func settingsTellWhatSafePasteStillNeeds(
        isTapRunning: Bool, accessibility: Bool, inputMonitoring: Bool,
        readiness: SafePasteReadiness
    ) {
        let system = System()
        system.isTapRunning = isTapRunning
        system.isAccessibilityGranted = accessibility
        system.isInputMonitoringGranted = inputMonitoring
        #expect(system.model().safePasteReadiness == readiness)
    }

    /// Settings can be visible next to System Settings, where a grant changes at any time.
    @Test func aGrantThatChangesWhileSettingsShowIsReadAtTheNextPoll() {
        let system = System()
        system.isAccessibilityGranted = true
        system.isInputMonitoringGranted = true
        let model = system.model()
        system.isAccessibilityGranted = false
        model.refresh()
        #expect(model.safePasteReadiness == .nothingReplaced)
        system.isAccessibilityGranted = true
        system.isInputMonitoringGranted = false
        model.refresh()
        #expect(model.safePasteReadiness == .needsInputMonitoring)
    }

    @Test func inputMonitoringIsListedOnlyWhereItCanMatter() {
        let system = System()
        system.isAccessibilityGranted = true
        #expect(system.model().showsSafePasteInputMonitoring)
        system.isTapRunning = true
        #expect(!system.model().showsSafePasteInputMonitoring)
        system.isInputMonitoringGranted = true
        #expect(system.model().showsSafePasteInputMonitoring)
    }

    @Test func switchingItOnAsksForWhatIsMissingNext() {
        let system = System()
        system.isAccessibilityGranted = true
        let model = system.model()
        model.setSafePaste(true)
        #expect(system.inputMonitoringRequests == 1)
        #expect(system.requests == 0)
        model.setSafePaste(false)
        system.isInputMonitoringGranted = true
        model.refreshPermissions()
        model.setSafePaste(true)
        #expect(system.inputMonitoringRequests == 1)
        #expect(system.requests == 0)
    }

    @Test func theShortcutsShownAreThoseTheUserSet() {
        let model = SettingsModel(
            services: SettingsServices(
                safePaste: .init(shortcut: { $0 == .pasteOriginal ? "⌃⌥B" : nil })))
        model.refresh()
        #expect(model.safePasteShortcuts == [.pasteOriginal: "⌃⌥B"])
    }

    private final class NoTap: SafePasteKeyTapping {
        let isRunning = false
        func start() -> Bool { false }
        func stop() {}
        func revive() {}
    }

    /// From the toggle in Settings to a real pasteboard with a chat in front.
    @Test func theToggleTakesEffectAtOnceAndGivesTheClipBack() async {
        let secret = "GITHUB_TOKEN=ghp" + "_" + "Zx81kQpL0vRt6YwBn3MsHd7JcFa5Ue2TgXo9"
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let control = SafePasteControl()
        let chat = SafePasteTargetSource.App(bundleID: "com.openai.chat", processID: 2)
        let runner = SafePasteRunner(
            board: SystemSafePasteBoard(pasteboard: pasteboard), forms: .standard(),
            reader: SafePasteTargetReader(
                source: SafePasteTargetSource(frontmostApp: { chat }),
                classify: SafePasteTargetRule.init),
            store: InMemorySafePasteVaultStore(), watches: false)
        let safePaste = SafePasteSwitch(
            control: control, runner: runner, tap: NoTap(), center: NotificationCenter(),
            activations: [], mayTap: { false })
        safePaste.start()
        let model = SettingsModel(services: SettingsServices(safePaste: .init(control: control)))
        pasteboard.clearContents()
        pasteboard.setString(secret, forType: .string)

        model.setSafePaste(true)
        let verdict = await withCheckedContinuation { continuation in
            runner.preparePaste { continuation.resume(returning: $0) }
        }
        #expect(verdict == .ready)
        #expect(pasteboard.string(forType: .string)?.contains("CK_GITHUB_TOKEN_1_") == true)

        model.setSafePaste(false)
        #expect(pasteboard.string(forType: .string) == secret)
        #expect(!runner.isActive)
    }
}
