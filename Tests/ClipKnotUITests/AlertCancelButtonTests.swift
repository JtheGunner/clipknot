import AppKit
import Testing

@testable import ClipKnotUI

@MainActor
@Suite struct AlertCancelButtonTests {
    private nonisolated static let escapeKeyCode: UInt16 = 53
    private nonisolated static let returnKeyCode: UInt16 = 36

    @Test(arguments: ["Abbrechen", "Cancel"])
    func aCancelButtonInSecondPlaceAnswersEscape(title: String) {
        let alert = NSAlert()
        alert.addButton(withTitle: "Apply")

        let cancel = alert.addCancelButton(withTitle: title)

        #expect(cancel.keyEquivalent == "\u{1b}")
        #expect(alert.buttons.last === cancel)
    }

    @Test(arguments: ["Abbrechen", "Cancel"])
    func theFirstButtonKeepsReturn(cancelTitle: String) {
        let alert = NSAlert()
        alert.addButton(withTitle: "Apply")

        alert.addCancelButton(withTitle: cancelTitle)

        #expect(alert.buttons.first?.keyEquivalent == "\r")
    }

    @Test(arguments: ["Abbrechen", "Cancel"])
    func aDefaultCancelButtonKeepsReturn(title: String) {
        let alert = NSAlert()

        let cancel = alert.addDefaultCancelButton(withTitle: title)

        #expect(cancel.keyEquivalent == "\r")
        #expect(alert.buttons.first === cancel)
    }

    @Test(arguments: ["Abbrechen", "Cancel"])
    func theDestructiveButtonBehindADefaultCancelButtonHasNoKey(cancelTitle: String) {
        let alert = NSAlert()
        alert.addDefaultCancelButton(withTitle: cancelTitle)

        let discard = alert.addButton(withTitle: "Discard")
        discard.hasDestructiveAction = true

        #expect(discard.keyEquivalent.isEmpty)
    }

    @Test func aPlainEscapeInTheKeyAlertCancels() {
        #expect(
            NSAlert.cancelsOnEscape(
                keyCode: Self.escapeKeyCode, modifierFlags: [], isAlertWindowKey: true))
    }

    @Test func capsLockDoesNotKeepEscapeFromCancelling() {
        #expect(
            NSAlert.cancelsOnEscape(
                keyCode: Self.escapeKeyCode, modifierFlags: .capsLock, isAlertWindowKey: true))
    }

    @Test(arguments: [
        NSEvent.ModifierFlags.shift, .control, .option, .command, [.command, .shift],
    ])
    func escapeWithAModifierDoesNotCancel(modifiers: NSEvent.ModifierFlags) {
        #expect(
            !NSAlert.cancelsOnEscape(
                keyCode: Self.escapeKeyCode, modifierFlags: modifiers, isAlertWindowKey: true))
    }

    @Test(arguments: [returnKeyCode, 48, 0])
    func otherKeysDoNotCancel(keyCode: UInt16) {
        #expect(
            !NSAlert.cancelsOnEscape(keyCode: keyCode, modifierFlags: [], isAlertWindowKey: true))
    }

    @Test func escapeDoesNotCancelWhenTheAlertIsNotTheKeyWindow() {
        #expect(
            !NSAlert.cancelsOnEscape(
                keyCode: Self.escapeKeyCode, modifierFlags: [], isAlertWindowKey: false))
    }
}
