import Testing

@testable import ClipKnotCore

@Suite struct PasteNoticeTests {
    @Test func aSuccessfulPasteSaysNothing() {
        #expect(PasteOutcome.pasted.notice == nil)
    }

    /// Safe paste shows its own notice for this one.
    @Test func aPasteThatSafePasteHeldBackSaysNothing() {
        #expect(PasteOutcome.copiedOnly(.notPrepared).notice == nil)
    }

    @Test(arguments: [
        (
            PasteOutcome.copiedOnly(.accessibilityMissing),
            "Copied only – allow Accessibility in Settings to paste."
        ),
        (.copiedOnly(.noTargetApp), "Copied only – no other app in the foreground."),
        (
            .copiedOnly(.focusNotReturned),
            "Copied only – the previous app could not be activated."
        ),
        (.copyFailed, "Copying failed."),
    ])
    func everyOtherOutcomeIsExplained(outcome: PasteOutcome, notice: String) {
        #expect(outcome.notice == notice)
    }
}
