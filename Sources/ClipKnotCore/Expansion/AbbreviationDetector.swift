import Foundation

/// Finds an abbreviation in what is being typed. It keeps at most the longest abbreviation plus
/// one character in memory, enough to see what precedes a match.
struct AbbreviationDetector {
    private var abbreviations: [(text: String, characters: [Character])] = []
    private(set) var buffer: [Character] = []
    /// Whether the start of the buffer counts as a word boundary: not once characters were
    /// dropped from its front or something unknown was typed before it.
    private var startIsBoundary = true

    init(abbreviations: [String] = []) {
        setAbbreviations(abbreviations)
    }

    private var capacity: Int {
        abbreviations.map(\.characters.count).max().map { $0 + 1 } ?? 0
    }

    mutating func setAbbreviations(_ texts: [String]) {
        abbreviations = texts.map { ($0, Array($0)) }
        trim()
    }

    /// Adds typed text and returns the abbreviation that ends with its last character, when it
    /// follows the start of the input, whitespace or punctuation.
    mutating func type(_ text: String) -> String? {
        buffer.append(contentsOf: text.precomposedStringWithCanonicalMapping)
        trim()
        let matches = abbreviations.filter { isAtWordEnd($0.characters) }
        return matches.max { $0.characters.count < $1.characters.count }?.text
    }

    mutating func deleteBackward() {
        if !buffer.isEmpty { buffer.removeLast() }
    }

    /// Forgets the typed text; what is typed next starts a new input.
    mutating func reset() {
        buffer = []
        startIsBoundary = true
    }

    /// Forgets the typed text when something unknown was typed: it does not count as a boundary.
    mutating func interrupt() {
        buffer = []
        startIsBoundary = false
    }

    private mutating func trim() {
        let excess = buffer.count - capacity
        guard excess > 0 else { return }
        buffer.removeFirst(excess)
        startIsBoundary = false
    }

    private func isAtWordEnd(_ abbreviation: [Character]) -> Bool {
        let start = buffer.count - abbreviation.count
        guard start >= 0, buffer[start...].elementsEqual(abbreviation) else { return false }
        guard start > 0 else { return startIsBoundary }
        let preceding = buffer[start - 1]
        return preceding.isWhitespace || preceding.isPunctuation
    }
}
