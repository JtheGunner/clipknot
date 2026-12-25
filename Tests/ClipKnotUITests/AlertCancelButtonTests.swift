import AppKit
import Testing

@testable import ClipKnotUI

@MainActor
@Suite struct AlertCancelButtonTests {
    @Test func aTranslatedCancelButtonAnswersEscape() {
        let alert = NSAlert()
        alert.addButton(withTitle: "Einfügen")

        let cancel = alert.addCancelButton(withTitle: "Abbrechen")

        #expect(cancel.keyEquivalent == "\u{1b}")
        #expect(alert.buttons.last === cancel)
    }

    @Test func theFirstButtonKeepsReturn() {
        let alert = NSAlert()
        alert.addButton(withTitle: "Einfügen")

        alert.addCancelButton(withTitle: "Abbrechen")

        #expect(alert.buttons.first?.keyEquivalent == "\r")
    }
}
