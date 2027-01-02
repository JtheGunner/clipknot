import Foundation

/// Where in a text the expressions of `SecretDetector` can match at all. An expression that is
/// searched for tries every position, which costs far more than the rest of the scan. Most rules
/// begin with something the bytes tell at once: the name of a credential, the scheme of a URL.
/// The expression then only has to be tried there, and on no more text than it can reach.
///
/// Everything here is a precondition, never a finding: what it lets through is still up to the
/// expression, and what it refuses the expression refuses as well.
struct SecretRuleStarts {
    typealias Bytes = UnsafeBufferPointer<UInt8>

    /// What a match of a rule begins with, and what has to follow for it to be one.
    enum Kind: Sendable {
        /// Something else: the whole text is searched.
        case anywhere
        /// `scheme://user:password@`.
        case address
        /// A name, `:` or `=`, and eight characters without a blank.
        case value
        /// The same with quotes escaped by `\`.
        case escapedValue
        /// The quote of a string that holds `name=value`.
        case string
        /// A line that begins with `name=` and holds a `;`.
        case line
        /// `name=` and a value that ends at a quote.
        case valueAtQuote
        /// A name, `:` or `=`, and a string.
        case phrase
    }

    /// Where an expression has to be tried, and up to where it may read.
    struct Candidate {
        let start: Int
        let end: Int
    }

    let bytes: Bytes
    /// The identifiers that hold the word of a credential.
    private var names: [Range<Int>] = []
    /// The positions of `://`.
    private var addresses: [Int] = []
    /// Whether a word occurs that a rule without a known start asks for.
    private(set) var holdsWord = false
    /// Whether the text holds what the bytes do not tell for certain: letters outside ASCII that
    /// stand for ASCII ones when case is ignored (`ſecret`), or a vertical tab or U+0085, which not
    /// every version of ICU counts as a blank. Then all rules search the whole text.
    private(set) var isUncertain = false

    var isEmpty: Bool { names.isEmpty && addresses.isEmpty && !holdsWord && !isUncertain }

    /// No rule but the one for lines reads further than this from its start, in bytes.
    private static let longestMatch = 6_144
    /// The most bytes a value of 512 characters takes.
    private static let longestValue = 2_048
    /// How far the expressions look back.
    static let lookbehind = 64
    /// The identifier around the word of a credential has up to 64 characters in front of the
    /// longest word and 32 behind it.
    private static let longestName = 112

    // MARK: - The pass

    /// - Parameter words: What `holdsWord` tells of, by first byte and in lower case. The words
    ///   consist of letters, digits, `.` and `-`; only the first character may be `—` instead.
    init(_ bytes: Bytes, words: WordTable) {
        self.bytes = bytes
        let count = bytes.count
        Self.classes.withUnsafeBufferPointer { classes in
            var index = 0
            while index < count {
                let kind = classes[Int(bytes[index])]
                if kind & Self.isName != 0 {
                    let start = index
                    var holdsCredential = false
                    repeat {
                        let byte = bytes[index]
                        if classes[Int(byte)] & Self.isStem != 0, !holdsCredential {
                            holdsCredential = isCredentialWord(at: index)
                        }
                        if !holdsWord, words.mayStart(with: byte) {
                            holdsWord = words.holdsWord(at: index, of: bytes)
                        }
                        index += 1
                    } while index < count && classes[Int(bytes[index])] & Self.isName != 0
                    if holdsCredential, index - start <= Self.longestName {
                        names.append(start..<index)
                    }
                    continue
                }
                if kind & Self.isOther != 0 { examine(at: index, words) }
                index += 1
            }
        }
    }

    /// The words the rules without a known start ask for.
    struct WordTable: Sendable {
        private var words = [[[UInt8]]](repeating: [], count: 256)
        private var first = ASCIISet("")

        init(_ literals: [String]) {
            var starts = ""
            for literal in literals {
                let word = Array(literal.utf8)
                for byte in Set([word[0], SecretRuleStarts.uppercased(word[0])]) {
                    words[Int(byte)].append(word)
                    starts.append(Character(Unicode.Scalar(byte)))
                }
            }
            first = ASCIISet(starts)
        }

        func mayStart(with byte: UInt8) -> Bool { first.contains(byte) }

        func holdsWord(at index: Int, of bytes: Bytes) -> Bool {
            words[Int(bytes[index])].contains { word in
                guard index + word.count <= bytes.count else { return false }
                for offset in 1..<word.count
                where ASCIISet.lowercased(bytes[index + offset]) != word[offset] {
                    return false
                }
                return true
            }
        }
    }

    private static let isName: UInt8 = 1
    private static let isStem: UInt8 = 2
    private static let isOther: UInt8 = 4

    private static let classes: [UInt8] = (0..<256).map { value in
        let byte = UInt8(value)
        var kind: UInt8 = 0
        if ASCIISet.dotted.contains(byte) { kind |= isName }
        if "stpkacSTPKAC".utf8.contains(byte) { kind |= isStem }
        if byte == UInt8(ascii: ":") || byte >= 0x80 || byte == 0x0B { kind |= isOther }
        return kind
    }

    private static func uppercased(_ byte: UInt8) -> UInt8 {
        byte >= 0x61 && byte <= 0x7A ? byte & 0xDF : byte
    }

    /// `word` is in lower case.
    private func holds(_ word: StaticString, at index: Int) -> Bool {
        guard index + word.utf8CodeUnitCount <= bytes.count else { return false }
        let start = word.utf8Start
        for offset in 0..<word.utf8CodeUnitCount
        where ASCIISet.lowercased(bytes[index + offset]) != start[offset] { return false }
        return true
    }

    /// The words of `SecretDetector.credentialNamePattern`, or what they start with.
    private func isCredentialWord(at index: Int) -> Bool {
        switch bytes[index] | 0x20 {
        case UInt8(ascii: "s"): holds("secret", at: index)
        case UInt8(ascii: "t"): holds("token", at: index)
        case UInt8(ascii: "p"): holds("passw", at: index)
        case UInt8(ascii: "k"): holds("kennwort", at: index)
        case UInt8(ascii: "c"): holds("credential", at: index)
        default:
            holds("api", at: index)
                && (holds("key", at: index + 3)
                    || index + 3 < bytes.count && "_-".utf8.contains(bytes[index + 3])
                        && holds("key", at: index + 4))
                || holds("authorization", at: index)
        }
    }

    private mutating func examine(at index: Int, _ words: WordTable) {
        func next(_ offset: Int) -> UInt8 {
            index + offset < bytes.count ? bytes[index + offset] : 0
        }
        switch bytes[index] {
        case UInt8(ascii: ":"):
            if next(1) == UInt8(ascii: "/"), next(2) == UInt8(ascii: "/") {
                addresses.append(index)
            }
        case 0x0B: isUncertain = true
        case 0xC2: if next(1) == 0x85 { isUncertain = true }
        // `ſ` for `s`.
        case 0xC5: if next(1) == 0xBF { isUncertain = true }
        case 0xE2:
            // The sign of the unit Kelvin for `k`.
            if next(1) == 0x84, next(2) == 0xAA { isUncertain = true }
            // `—` in front of an option.
            if !holdsWord, next(1) == 0x80, next(2) == 0x94 {
                holdsWord = words.holdsWord(at: index, of: bytes)
            }
        // `ß` and `ẞ` for `ss`, which only `passw` holds.
        case 0xC3: if next(1) == 0x9F, isBehindPA(index) { isUncertain = true }
        case 0xE1:
            if next(1) == 0xBA, next(2) == 0x9E, isBehindPA(index) { isUncertain = true }
        default: break
        }
    }

    private func isBehindPA(_ index: Int) -> Bool {
        index >= 2 && bytes[index - 2] | 0x20 == UInt8(ascii: "p")
            && bytes[index - 1] | 0x20 == UInt8(ascii: "a")
    }

    // MARK: - Candidates

    /// Calls `body` with every place where a rule of this kind may match, in ascending order.
    /// `body` returns where the search goes on: behind its match, if there is one.
    func forEachCandidate(_ kind: Kind, _ body: (Candidate) -> Int) {
        var searchedUpTo = 0
        func examine(_ candidate: Candidate?) {
            if let candidate, candidate.start >= searchedUpTo { searchedUpTo = body(candidate) }
        }
        func examineNames(_ candidate: (Range<Int>) -> Candidate?) {
            // A long run of names in one value is passed over without a look at each.
            for name in names where name.lowerBound >= searchedUpTo { examine(candidate(name)) }
        }
        switch kind {
        case .anywhere: break
        case .address: for index in addresses { examine(address(at: index)) }
        case .value:
            var valueEnds = StopSearch(Self.valueStops, orBlanks: true, in: bytes)
            examineNames { value(behind: $0, &valueEnds) }
        case .escapedValue: examineNames(escapedValue)
        case .line: examineNames(line)
        case .valueAtQuote:
            var wordEnds = StopSearch(Self.wordStops, orBlanks: true, in: bytes)
            examineNames { valueAtQuote(behind: $0, &wordEnds) }
        case .phrase: examineNames(phrase)
        case .string: forEachString(examine)
        }
    }

    /// Finds the next of some characters. It remembers the last one it found, so that many
    /// searches with the same end read the text once.
    private struct StopSearch {
        private let stops: ASCIISet
        /// Whether a blank outside ASCII is a stop as well.
        private let stopsAtBlanks: Bool
        private let bytes: Bytes
        private var from = 0
        private var stop = -1

        init(_ stops: ASCIISet, orBlanks: Bool = false, in bytes: Bytes) {
            self.stops = stops
            stopsAtBlanks = orBlanks
            self.bytes = bytes
        }

        /// The first stop at `index` or behind it, or the end of the text.
        mutating func next(from index: Int) -> Int {
            if index >= from, index <= stop { return stop }
            from = index
            stop = index
            while stop < bytes.count, !stops.contains(bytes[stop]),
                bytes[stop] < 0x80 || !stopsAtBlanks
                    || SecretRuleStarts.blankLength(at: stop, in: bytes) == 0
            {
                stop += 1
            }
            return stop
        }
    }

    private static let blanks = "\t\n\u{0B}\u{0C}\r "
    private static let valueStops = ASCIISet(blanks + "\"',;")
    private static let wordStops = ASCIISet(blanks + "\"'`;,&|<>\\")
    private static let stringStops = ASCIISet("\r\n\"';\\")
    private static let stringEnds = ASCIISet("\r\n\"'")

    private func address(at index: Int) -> Candidate? {
        var start = index
        while start > 0, index - start <= 32, Self.isSchemeByte(bytes[start - 1]) { start -= 1 }
        guard (1...32).contains(index - start), bytes[start] | 0x20 >= 0x61, bytes[start] >= 0x41
        else { return nil }
        // Only a `:` and an `@` in front of the path make it one with a password.
        var end = index + 3
        let limit = min(bytes.count, start + Self.longestMatch)
        var hasColon = false
        var hasPassword = false
        while end < limit, bytes[end] != UInt8(ascii: "/"), !Self.isBlank(bytes[end]) {
            if bytes[end] == UInt8(ascii: ":") { hasColon = true }
            if bytes[end] == UInt8(ascii: "@"), hasColon { hasPassword = true }
            end += 1
        }
        return hasPassword ? Candidate(start: start, end: end + 1) : nil
    }

    private func value(behind name: Range<Int>, _ ends: inout StopSearch) -> Candidate? {
        var index = name.upperBound
        if index < bytes.count, Self.isQuote(bytes[index]) { index += 1 }
        guard let assignment = assignment(from: index) else { return nil }
        let (operatorStart, behind) = assignment

        // A value may begin with a part of the operator.
        var end = min(ends.next(from: operatorStart + 1), operatorStart + Self.longestValue)
        var isLongEnough = end - operatorStart > SecretDetector.minimumValueLength
        var start = behind
        if start + 1 < bytes.count, bytes[start] == UInt8(ascii: "$"),
            Self.isQuote(bytes[start + 1])
        {
            start += 1
        }
        if start < bytes.count, Self.isQuote(bytes[start]) { start += 1 }
        for _ in 0..<2 {
            let next = min(ends.next(from: start), start + Self.longestValue)
            end = max(end, next)
            if next - start >= SecretDetector.minimumValueLength { isLongEnough = true }
            // `Bearer abc…`: the value comes behind the scheme.
            guard next - start == 5 || next - start == 6, Self.blankLength(at: next, in: bytes) > 0
            else { break }
            start = skippingBlanks(from: next)
        }
        return isLongEnough ? Candidate(start: name.lowerBound, end: end + 1) : nil
    }

    private func escapedValue(behind name: Range<Int>) -> Candidate? {
        var index = name.upperBound
        if index < bytes.count, bytes[index] == UInt8(ascii: "\\") {
            index = skipping(UInt8(ascii: "\\"), from: index)
            guard index < bytes.count, Self.isQuote(bytes[index]) else { return nil }
            index += 1
        }
        guard let assignment = assignment(from: index) else { return nil }
        let start = skipping(UInt8(ascii: "\\"), from: assignment.behind)
        guard start > assignment.behind, start < bytes.count, bytes[start] == UInt8(ascii: "\"")
        else {
            return nil
        }
        // The value holds no `"`, so the next one ends it.
        var end = start + 1
        let limit = min(bytes.count, name.lowerBound + Self.longestMatch)
        while end < limit, bytes[end] != UInt8(ascii: "\"") {
            if Self.isLineBreak(bytes[end]) { return nil }
            end += 1
        }
        guard end < limit, bytes[end - 1] == UInt8(ascii: "\\"),
            end - start > SecretDetector.minimumValueLength
        else { return nil }
        return Candidate(start: name.lowerBound, end: end + 1)
    }

    private func line(with name: Range<Int>) -> Candidate? {
        guard name.upperBound < bytes.count, bytes[name.upperBound] == UInt8(ascii: "="),
            let start = lineStart(inFrontOf: name.lowerBound)
        else { return nil }
        var index = name.upperBound
        var hasSemicolon = false
        while index < bytes.count, !Self.isQuote(bytes[index]), bytes[index] != UInt8(ascii: "`"),
            Self.blankLength(at: index, in: bytes) == 0
        {
            if bytes[index] == UInt8(ascii: ";") { hasSemicolon = true }
            index += 1
        }
        guard hasSemicolon else { return nil }
        while index < bytes.count, bytes[index] == 0x20 || bytes[index] == 0x09 { index += 1 }
        let length = Self.blankLength(at: index, in: bytes)
        guard index == bytes.count || length > 0 else { return nil }
        return Candidate(start: start, end: index + length)
    }

    /// Where the line begins if only blanks and `export` stand in front of `index`.
    private func lineStart(inFrontOf index: Int) -> Int? {
        func skippingBlanks(from index: Int) -> Int {
            var index = index
            while index > 0, bytes[index - 1] == 0x20 || bytes[index - 1] == 0x09 { index -= 1 }
            return index
        }
        var start = skippingBlanks(from: index)
        if start < index, start >= 6, holds("export", at: start - 6) {
            start = skippingBlanks(from: start - 6)
        }
        guard start > 0 else { return start }
        // Behind U+2028 and U+2029 a line begins, too.
        let isBreak =
            Self.isBlank(bytes[start - 1])
            || start >= 3 && bytes[start - 3] == 0xE2 && bytes[start - 2] == 0x80
                && bytes[start - 1] | 1 == 0xA9
        return isBreak ? start : nil
    }

    private func valueAtQuote(
        behind name: Range<Int>, _ ends: inout StopSearch
    ) -> Candidate? {
        guard let start = behindEquals(name) else { return nil }
        var end = start
        let limit = min(bytes.count, start + Self.longestValue + 2)
        let first = bytes[start]
        if Self.isQuote(first) {
            end += 1
            while end < limit, bytes[end] != first {
                if Self.isLineBreak(bytes[end]) { return nil }
                if first == UInt8(ascii: "\""), bytes[end] == UInt8(ascii: "\\") { return nil }
                end += 1
            }
            guard end > start + 1 else { return nil }
        } else {
            end = min(limit, ends.next(from: start))
            guard end > start else { return nil }
        }
        guard end < limit, Self.isQuote(bytes[end]) else { return nil }
        return Candidate(start: name.lowerBound, end: end + 1)
    }

    /// The position behind the one to three `=` that follow a name.
    private func behindEquals(_ name: Range<Int>) -> Int? {
        var index = name.upperBound
        while index < bytes.count, index - name.upperBound < 3, bytes[index] == UInt8(ascii: "=") {
            index += 1
        }
        return index > name.upperBound && index < bytes.count ? index : nil
    }

    private func phrase(behind name: Range<Int>) -> Candidate? {
        var index = name.upperBound
        if index < bytes.count, Self.isQuote(bytes[index]) { index += 1 }
        guard let assignment = assignment(from: index) else { return nil }
        var start = assignment.behind
        if start + 1 < bytes.count, bytes[start] == UInt8(ascii: "$"),
            bytes[start + 1] == UInt8(ascii: "'")
        {
            start += 1
        }
        guard start < bytes.count, Self.isQuote(bytes[start]) else { return nil }
        let quote = bytes[start]
        var end = start + 1
        let limit = min(bytes.count, name.lowerBound + Self.longestMatch)
        while end < limit, bytes[end] != quote {
            if Self.isLineBreak(bytes[end]) { return nil }
            if quote == UInt8(ascii: "\""), bytes[end] == UInt8(ascii: "\\") { end += 1 }
            end += 1
        }
        guard end < limit, end - start > SecretDetector.minimumValueLength else { return nil }
        if end + 1 < bytes.count {
            let next = bytes[end + 1]
            if ASCIISet.word.contains(next) || next == UInt8(ascii: "$") { return nil }
        }
        return Candidate(start: name.lowerBound, end: end + 2)
    }

    private func forEachString(_ body: (Candidate) -> Void) {
        var valueEnds = StopSearch(Self.stringStops, in: bytes)
        var stringEnds = StopSearch(Self.stringEnds, in: bytes)
        var cursor = 0
        var lastQuote: Int?
        var lastTried = -1
        for name in names {
            // The quote in front of the name, on its line.
            while cursor < name.lowerBound {
                let byte = bytes[cursor]
                if Self.isQuote(byte) { lastQuote = cursor }
                if Self.isLineBreak(byte) { lastQuote = nil }
                cursor += 1
            }
            guard let quote = lastQuote, quote != lastTried,
                name.lowerBound - quote <= Self.longestValue,
                quote == 0 || !ASCIISet.word.contains(bytes[quote - 1]),
                quote == name.lowerBound - 1 || isBehindSemicolon(name.lowerBound),
                let start = behindEquals(name)
            else { continue }
            let end = valueEnds.next(from: start)
            guard end < bytes.count, end - start <= Self.longestValue,
                Self.isQuote(bytes[end]) || bytes[end] == UInt8(ascii: ";"),
                end - start >= SecretDetector.minimumValueLength
            else { continue }
            // The expression may as well take a later name of the string.
            let farthest = min(stringEnds.next(from: end), quote + Self.longestMatch)
            lastTried = quote
            body(Candidate(start: quote, end: farthest + 1))
        }
    }

    private func isBehindSemicolon(_ index: Int) -> Bool {
        var index = index
        while index > 0, bytes[index - 1] == 0x20 || bytes[index - 1] == 0x09 { index -= 1 }
        return index > 0 && bytes[index - 1] == UInt8(ascii: ";")
    }

    // MARK: - Parts of an assignment

    /// The `:` or `=` that follows at `index`, perhaps behind blanks, and what comes behind it and
    /// further blanks.
    private func assignment(from index: Int) -> (operatorStart: Int, behind: Int)? {
        let start = skippingBlanks(from: index)
        guard start < bytes.count, Self.isOperator(bytes[start]) else { return nil }
        var behind = start
        while behind < bytes.count, Self.isOperator(bytes[behind]) { behind += 1 }
        return (start, skippingBlanks(from: behind))
    }

    private func skippingBlanks(from index: Int) -> Int {
        var index = index
        while true {
            let length = Self.blankLength(at: index, in: bytes)
            if length == 0 { return index }
            index += length
        }
    }

    /// How many bytes the blank at `index` takes, 0 for another character. What `\s` matches.
    private static func blankLength(at index: Int, in bytes: Bytes) -> Int {
        guard index < bytes.count else { return 0 }
        let first = bytes[index]
        if first < 0x80 { return isBlank(first) ? 1 : 0 }
        guard index + 2 < bytes.count || first == 0xC2 && index + 1 < bytes.count else { return 0 }
        let second = bytes[index + 1]
        if first == 0xC2 { return second == 0xA0 ? 2 : 0 }
        let third = bytes[index + 2]
        let isBlank =
            switch (first, second) {
            case (0xE1, 0x9A), (0xE3, 0x80): third == 0x80
            case (0xE2, 0x80): third <= 0x8A || third == 0xA8 || third == 0xA9 || third == 0xAF
            case (0xE2, 0x81): third == 0x9F
            default: false
            }
        return isBlank ? 3 : 0
    }

    private func skipping(_ byte: UInt8, from index: Int) -> Int {
        var index = index
        while index < bytes.count, bytes[index] == byte { index += 1 }
        return index
    }

    private static func isOperator(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: ":") || byte == UInt8(ascii: "=")
    }

    private static func isQuote(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'")
    }

    private static func isBlank(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte >= 0x09 && byte <= 0x0D
    }

    private static func isLineBreak(_ byte: UInt8) -> Bool { byte == 0x0A || byte == 0x0D }

    private static func isSchemeByte(_ byte: UInt8) -> Bool {
        ASCIISet.alphanumeric.contains(byte) || "+.-".utf8.contains(byte)
    }
}
