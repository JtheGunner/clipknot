import Testing

@testable import ClipKnotCore

@Suite struct AbbreviationDetectorTests {
    private func detector(_ abbreviations: String...) -> AbbreviationDetector {
        AbbreviationDetector(abbreviations: abbreviations)
    }

    /// Types the text one character at a time and returns every match.
    private func type(_ text: String, into detector: inout AbbreviationDetector) -> [String] {
        text.compactMap { detector.type(String($0)) }
    }

    @Test func matchesOnTheLastCharacter() {
        var detector = detector(";gk")

        #expect(detector.type(";") == nil)
        #expect(detector.type("g") == nil)
        #expect(detector.type("k") == ";gk")
    }

    @Test(arguments: [" ", ".", ",", "(", "\"", "-"])
    func whitespaceAndPunctuationAreBoundaries(boundary: String) {
        var detector = detector("sig")

        #expect(type("ab" + boundary + "sig", into: &detector) == ["sig"])
    }

    @Test func noMatchInsideAWord() {
        var detector = detector("sig")

        #expect(type("design", into: &detector).isEmpty)
    }

    @Test func matchingIsCaseSensitive() {
        var detector = detector(";Sig")

        #expect(type(";sig ", into: &detector).isEmpty)
        #expect(type(";Sig", into: &detector) == [";Sig"])
    }

    @Test func decomposedInputMatchesTheComposedAbbreviation() {
        var detector = detector(";gr\u{00FC}")

        #expect(type(";gr", into: &detector).isEmpty)
        #expect(detector.type("u\u{0308}") == ";gr\u{00FC}")
    }

    @Test func severalCharactersInOneEventMatchOnlyAtTheEnd() {
        var detector = detector(";gk")

        #expect(detector.type(";gkx") == nil)
        detector.reset()
        #expect(detector.type(";gk") == ";gk")
    }

    @Test func backspaceRemovesOneCharacter() {
        var detector = detector(";gk")
        _ = type(";gx", into: &detector)

        detector.deleteBackward()

        #expect(detector.type("k") == ";gk")
    }

    @Test func resetForgetsEverythingAndCountsAsABoundary() {
        var detector = detector("sig")
        _ = type("de", into: &detector)

        detector.reset()

        #expect(detector.buffer.isEmpty)
        #expect(type("sig", into: &detector) == ["sig"])
    }

    @Test func theBufferHoldsAtMostTheLongestAbbreviationAndOne() {
        var detector = detector(";gk", ";long")
        _ = type("a very long sentence", into: &detector)

        #expect(detector.buffer.count == 6)
    }

    @Test func aTruncatedBufferStartIsNoBoundary() {
        var detector = detector("sig")
        _ = type("abcdsi", into: &detector)
        // Two characters are left: the start of the buffer is not the start of what was typed.
        detector.deleteBackward()
        detector.deleteBackward()
        detector.deleteBackward()
        detector.deleteBackward()

        #expect(detector.buffer.isEmpty)
        #expect(type("sig", into: &detector).isEmpty)
    }

    @Test func anUnknownCharacterIsNoBoundaryButAFollowingSpaceIs() {
        var detector = detector("sig")

        detector.interrupt()

        #expect(type("sig", into: &detector).isEmpty)
        #expect(type(" sig", into: &detector) == ["sig"])
    }

    @Test func withoutAbbreviationsNothingIsKept() {
        var detector = detector()
        _ = type("secret", into: &detector)

        #expect(detector.buffer.isEmpty)
    }

    // MARK: - Key classification

    private func key(
        _ keyCode: Int, _ characters: String = "", command: Bool = false, control: Bool = false,
        option: Bool = false
    ) -> KeyInput {
        KeyInput.classify(
            KeyStroke(
                keyCode: keyCode, characters: characters, command: command, control: control,
                option: option))
    }

    @Test func charactersAreText() {
        #expect(key(0, "a") == .text("a"))
        #expect(key(49, " ") == .text(" "))
    }

    /// A Swiss layout types `@ [ {` with Option.
    @Test func optionCombinationsTypeText() {
        #expect(key(5, "@", option: true) == .text("@"))
    }

    @Test func backspaceDeletesAndOptionBackspaceResets() {
        #expect(key(51, "\u{7F}") == .deleteBackward)
        #expect(key(51, "\u{7F}", option: true) == .reset)
    }

    @Test func commandAndControlCombinationsReset() {
        #expect(key(9, "v", command: true) == .reset)
        #expect(key(0, "a", control: true) == .reset)
        #expect(key(51, "\u{7F}", command: true) == .reset)
    }

    /// Escape, Return, Enter, Tab, the arrows, Home, End, Page Up and Down, Forward Delete.
    @Test(arguments: [53, 36, 76, 48, 123, 124, 125, 126, 115, 119, 116, 121, 117])
    func navigationAndEditingKeysReset(keyCode: Int) {
        #expect(key(keyCode, "x") == .reset)
    }

    @Test func functionKeyCharactersAndControlCharactersReset() {
        #expect(key(122, "\u{F704}") == .reset)
        #expect(key(10, "\u{3}") == .reset)
    }

    @Test func aDeadKeyIsUnknown() {
        #expect(key(24, "") == .unknown)
    }
}
