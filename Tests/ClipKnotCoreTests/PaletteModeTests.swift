import Testing

@testable import ClipKnotCore

@Suite struct PaletteModeTests {
    @Test func theOrderIsTheTabOrder() {
        #expect(
            PaletteMode.allCases == [.clipboard, .suggestions, .snippets, .templates, .queue])
    }

    @Test func onlyClipboardAndSuggestionsShowClipboardEntries() {
        #expect(PaletteMode.allCases.filter(\.showsClipboardEntries) == [.clipboard, .suggestions])
    }

    @Test func onlySnippetsAndTemplatesBelongToAModule() {
        #expect(PaletteMode.allCases.map(\.module) == [nil, nil, .snippets, .templates, nil])
    }

    @Test func aModeIsAvailableWhileItsModuleIsOn() {
        #expect(PaletteMode.allCases.allSatisfy { $0.isAvailable(isEnabled: { _ in true }) })
        #expect(available(without: .snippets) == [.clipboard, .suggestions, .templates, .queue])
        #expect(available(without: .templates) == [.clipboard, .suggestions, .snippets, .queue])
        #expect(available(without: .notes) == PaletteMode.allCases)
        #expect(available(without: .pasteboards) == PaletteMode.allCases)
    }

    @Test(arguments: [
        (PaletteMode.clipboard, PaletteMode.suggestions), (.suggestions, .snippets),
        (.snippets, .templates), (.templates, .queue), (.queue, .clipboard),
    ])
    func theNextModeFollowsTheOrderAndWrapsAround(mode: PaletteMode, next: PaletteMode) {
        #expect(mode.next(isAvailable: { _ in true }) == next)
    }

    @Test func theNextModeSkipsUnavailableOnes() {
        #expect(PaletteMode.suggestions.next(isAvailable: { $0 != .snippets }) == .templates)
        #expect(
            PaletteMode.suggestions.next(isAvailable: { $0 != .snippets && $0 != .templates })
                == .queue)
    }

    @Test func theNextModeAfterAnUnavailableOneIsStillTheFollowingOne() {
        #expect(PaletteMode.snippets.next(isAvailable: { $0 != .snippets }) == .templates)
    }

    @Test func theOnlyAvailableModeStays() {
        #expect(PaletteMode.queue.next(isAvailable: { $0 == .queue }) == .queue)
    }

    @Test func withoutAnyAvailableModeTheClipboardIsNext() {
        #expect(PaletteMode.templates.next(isAvailable: { _ in false }) == .clipboard)
    }

    @Test func titles() {
        #expect(
            PaletteMode.allCases.map(\.title) == [
                "Clipboard", "Suggestions", "Snippets", "Templates", "Queue",
            ])
    }

    @Test func placeholders() {
        #expect(
            PaletteMode.allCases.map(\.placeholder) == [
                "Search the clipboard … (@Pasteboard filters)",
                "Suggestions (typing searches the clipboard)",
                "Search snippets …",
                "Search templates …",
                "Queue (⌥↑ ⌥↓ reorder, ⌘⌫ remove)",
            ])
    }

    private func available(without module: AppModule) -> [PaletteMode] {
        PaletteMode.allCases.filter { $0.isAvailable(isEnabled: { $0 != module }) }
    }
}
