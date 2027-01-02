import Foundation
import Testing

@testable import ClipKnotCore

/// The switch in Settings, from the saved choice to the clipboard.
@MainActor
@Suite(.timeLimit(SafePasteTests.timeLimit)) struct SafePasteSwitchTests {
    private final class FakeTap: SafePasteKeyTapping {
        private(set) var isRunning = false
        private(set) var starts = 0
        func start() -> Bool {
            isRunning = true
            starts += 1
            return true
        }
        func stop() { isRunning = false }
        func revive() {}
    }

    private static let activated = Notification.Name("activated")
    private let rig = RunnerRig()
    private let tap = FakeTap()
    private let center = NotificationCenter()

    private func makeSwitch(_ control: SafePasteControl, rig: RunnerRig? = nil) -> SafePasteSwitch {
        SafePasteSwitch(
            control: control, runner: (rig ?? self.rig).runner, tap: tap, center: center,
            activations: [Self.activated], mayTap: { true })
    }

    @Test func aMissingPermissionIsToldOnce() async throws {
        var isAllowed = false
        var told = 0
        let control = SafePasteControl()
        let safePaste = SafePasteSwitch(
            control: control, runner: rig.runner, tap: tap, center: center,
            activations: [Self.activated], mayTap: { isAllowed }, onNotAllowed: { told += 1 })
        safePaste.start()
        #expect(told == 0)
        try control.setEnabled(true)
        #expect(told == 1)
        await activate()
        #expect(told == 1 && !tap.isRunning)
        isAllowed = true
        await activate()
        #expect(told == 1 && tap.isRunning)
        isAllowed = false
        await activate()
        #expect(told == 2 && !tap.isRunning)
    }

    private func activate() async {
        center.post(name: Self.activated, object: nil)
        // The observer has its turn, also if the center does not call it right away.
        try? await Task.sleep(for: .milliseconds(50))
        rig.runner.waitUntilIdle()
    }

    @Test func offByDefaultNothingRunsAndNothingIsReplaced() async {
        let control = SafePasteControl()
        let safePaste = makeSwitch(control)
        safePaste.start()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        await activate()
        #expect(!control.isEnabled)
        #expect(!safePaste.isFollowing && !rig.runner.isActive)
        #expect(tap.starts == 0)
        #expect(rig.test.text == SafePasteFixture.config)
    }

    @Test func switchingOnWorksAtOnce() throws {
        let control = SafePasteControl()
        let safePaste = makeSwitch(control)
        safePaste.start()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        try control.setEnabled(true)
        rig.runner.waitUntilIdle()
        #expect(tap.isRunning && safePaste.isFollowing)
        #expect(!rig.test.holds(SafePasteFixture.password))
    }

    @Test func switchingOffReturnsTheClipAndStopsTapObserversAndTimers() async throws {
        let control = SafePasteControl(isEnabled: true)
        let safePaste = makeSwitch(control)
        safePaste.start()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        await activate()
        #expect(!rig.test.holds(SafePasteFixture.password))

        try control.setEnabled(false)
        // Without waiting: the clip is back when the switch has moved.
        #expect(rig.test.text == SafePasteFixture.config)
        #expect(!tap.isRunning && !safePaste.isFollowing && !rig.runner.isActive)
        await activate()
        #expect(rig.test.text == SafePasteFixture.config)
        #expect(!tap.isRunning)
        #expect(tap.starts == 1)
    }

    /// With the timer of the runner, which looks at the pasteboard four times a second.
    @Test func afterSwitchingOffTheClipboardIsNotWatchedAnyMore() async throws {
        let watching = RunnerRig(watches: true)
        let control = SafePasteControl(isEnabled: true)
        let safePaste = makeSwitch(control, rig: watching)
        safePaste.start()
        watching.front.showChat()
        watching.test.copy(SafePasteFixture.config)
        for _ in 0..<100 where watching.test.holds(SafePasteFixture.password) {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!watching.test.holds(SafePasteFixture.password))
        try control.setEnabled(false)
        watching.test.copy("token: " + SafePasteFixture.token)
        try await Task.sleep(for: .milliseconds(800))
        #expect(watching.test.text == "token: " + SafePasteFixture.token)
        #expect(!safePaste.isFollowing)
    }

    @Test func itCanBeSwitchedOnAgain() async throws {
        let control = SafePasteControl(isEnabled: true)
        let safePaste = makeSwitch(control)
        safePaste.start()
        try control.setEnabled(false)
        try control.setEnabled(true)
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        await activate()
        #expect(tap.starts == 2)
        #expect(!rig.test.holds(SafePasteFixture.password))
        try control.setEnabled(false)
        #expect(!safePaste.isFollowing)
        #expect(rig.test.text == SafePasteFixture.config)
    }

    @Test func quittingReturnsTheClipAndKeepsTheChoice() async {
        let control = SafePasteControl(isEnabled: true)
        let safePaste = makeSwitch(control)
        safePaste.start()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        await activate()
        safePaste.quit()
        #expect(rig.test.text == SafePasteFixture.config)
        #expect(!safePaste.isFollowing)
        #expect(control.isEnabled)
    }
}
