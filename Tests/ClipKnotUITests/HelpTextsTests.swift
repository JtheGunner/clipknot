import Foundation
import Testing

@testable import ClipKnotUI

@Suite("Help texts")
struct HelpTextsTests {
    @Test func everyHelpTextHasContent() {
        for text in HelpTexts.all {
            #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @Test func pasteboardHelpExplainsCreatingAndUsing() {
        #expect(HelpTexts.pasteboards.contains("New pasteboard"))
        #expect(HelpTexts.pasteboards.contains("@Name"))
    }

    @Test func templateHelpExplainsCreatingUsingAndFields() {
        #expect(HelpTexts.templatesHelp.contains("New template"))
        #expect(HelpTexts.templatesHelp.contains("Tab"))
        #expect(HelpTexts.templatesHelp.contains("{{name}}"))
    }

    @Test func notesHelpPointsToTheRowButtonForDetaching() {
        #expect(HelpTexts.notes.contains("of the row"))
        #expect(!HelpTexts.notes.contains("gewählte Notiz"))
    }
}
