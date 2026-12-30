import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct PasteContentChoiceTests {
    private struct ReadError: Error {}

    @Test func storedFormattingIsPastedWithTheText() {
        let flavours = ["public.rtf": Data("rich".utf8)]
        let content = PasteContent.withFormatting(
            "entry", loadFlavours: { flavours }, onError: { _ in Issue.record("no error") })
        #expect(content == .richText("entry", flavours))
    }

    @Test func withoutFormattingThePlainTextIsPasted() {
        let content = PasteContent.withFormatting(
            "entry", loadFlavours: { [:] }, onError: { _ in Issue.record("no error") })
        #expect(content == .text("entry"))
    }

    @Test func unreadableFormattingIsReportedAndThePlainTextIsPasted() {
        var errors: [any Error] = []
        let content = PasteContent.withFormatting(
            "entry", loadFlavours: { throw ReadError() }, onError: { errors.append($0) })
        #expect(content == .text("entry"))
        #expect(errors.count == 1)
        #expect(errors.first is ReadError)
    }

    @Test func onlyUnfilteredClipboardEntriesKeepTheirFormatting() {
        #expect(
            PaletteMode.allCases.filter { $0.keepsFormatting(isFiltered: false) }
                == [.clipboard, .suggestions])
        #expect(!PaletteMode.allCases.contains { $0.keepsFormatting(isFiltered: true) })
    }
}
