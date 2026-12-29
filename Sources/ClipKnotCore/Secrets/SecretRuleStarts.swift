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
    /// stand for ASCII ones when case is ignored (`ſecret`), or a vertical tab, which not every
    /// version of ICU counts as a blank. Then all rules search the whole text.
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
    ///   consist of letters, digits, `.` and `-`.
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
                if kind & Self.isOther != 0 { examine(at: index) }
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
                where SecretRuleStarts.lowercased(bytes[index + offset]) != word[offset] {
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

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }

    private static func uppercased(_ byte: UInt8) -> UInt8 {
        byte >= 0x61 && byte <= 0x7A ? byte & 0xDF : byte
    }

    /// `word` is in lower case.
    private func holds(_ word: StaticString, at index: Int) -> Bool {
        guard index + word.utf8CodeUnitCount <= bytes.count else { return false }
        let start = word.utf8Start
        for offset in 0..<word.utf8CodeUnitCount
        where Self.lowercased(bytes[index + offset]) != start[offset] { return false }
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

    private mutating func examine(at index: Int) {
        func next(_ offset: Int) -> UInt8 {
            index + offset < bytes.count ? bytes[index + offset] : 0
        }
        switch bytes[index] {
        case UInt8(ascii: ":"):
            if next(1) == UInt8(ascii: "/"), next(2) == UInt8(ascii: "/") {
                addresses.append(index)
            }
        case 0x0B: isUncertain = true
        // `ſ` for `s`.
        case 0xC5: if next(1) == 0xBF { isUncertain = true }
        // The sign of the unit Kelvin for `k`.
        case 0xE2: if next(1) == 0x84, next(2) == 0xAA { isUncertain = true }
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
    func forEachCandidate(_ kind: Kind, _ body: (Candidate) -> Void) {
        switch kind {
        case .anywhere: break
        case .address: for index in addresses { address(at: index).map(body) }
        case .value: for name in names { value(behind: name).map(body) }
        case .escapedValue: for name in names { escapedValue(behind: name).map(body) }
        case .line: for name in names { line(with: name).map(body) }
        case .valueAtQuote: for name in names { valueAtQuote(behind: name).map(body) }
        case .phrase: for name in names { phrase(behind: name).map(body) }
        case .string: forEachString(body)
        }
    }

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

    private func value(behind name: Range<Int>) -> Candidate? {
        var index = name.upperBound
        if index < bytes.count, Self.isQuote(bytes[index]) { index += 1 }
        guard let assignment = assignment(from: index) else { return nil }
        let everything = Candidate(
            start: name.lowerBound, end: name.lowerBound + Self.longestMatch)
        guard case .at(let operatorStart, let behind) = assignment else { return everything }

        // A value may begin with a part of the operator.
        var end = endOfValue(from: operatorStart + 1)
        var isLongEnough = end - operatorStart > SecretDetector.minimumValueLength
        var start = behind
        if start + 1 < bytes.count, bytes[start] == UInt8(ascii: "$"),
            Self.isQuote(bytes[start + 1])
        {
            start += 1
        }
        if start < bytes.count, Self.isQuote(bytes[start]) { start += 1 }
        for _ in 0..<2 {
            let next = endOfValue(from: start)
            end = max(end, next)
            if next - start >= SecretDetector.minimumValueLength { isLongEnough = true }
            // `Bearer abc…`: the value comes behind the scheme.
            guard next - start == 5 || next - start == 6, next < bytes.count,
                Self.isBlank(bytes[next])
            else { break }
            start = skippingBlanks(from: next)
            if start < bytes.count, bytes[start] >= 0x80 { return everything }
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
        guard case .at(_, let behind) = assignment else {
            return Candidate(start: name.lowerBound, end: name.lowerBound + Self.longestMatch)
        }
        let start = skipping(UInt8(ascii: "\\"), from: behind)
        guard start > behind, start < bytes.count, bytes[start] == UInt8(ascii: "\"") else {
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
        while index < bytes.count, !Self.isBlank(bytes[index]), !Self.isQuote(bytes[index]),
            bytes[index] != UInt8(ascii: "`"), bytes[index] < 0x80
        {
            if bytes[index] == UInt8(ascii: ";") { hasSemicolon = true }
            index += 1
        }
        // What is not ASCII may be a blank or end the line.
        if index == bytes.count || bytes[index] < 0x80 {
            guard hasSemicolon else { return nil }
            while index < bytes.count, bytes[index] == 0x20 || bytes[index] == 0x09 { index += 1 }
            guard index == bytes.count || bytes[index] >= 0x80 || Self.isBlank(bytes[index]) else {
                return nil
            }
        }
        while index < bytes.count, bytes[index] != 0x0A { index += 1 }
        return Candidate(start: start, end: index + 1)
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
        return bytes[start - 1] >= 0x80 || Self.isBlank(bytes[start - 1]) ? start : nil
    }

    private func valueAtQuote(behind name: Range<Int>) -> Candidate? {
        guard let start = behindEquals(name) else { return nil }
        var end = start
        let limit = min(bytes.count, start + Self.longestValue + 1)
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
            while end < limit, !Self.isBlank(bytes[end]),
                !"\"'`;,&|<>\\".utf8.contains(bytes[end])
            {
                end += 1
            }
            guard end > start else { return nil }
        }
        // At the limit the value may be too long only because of this rough measure.
        guard end < bytes.count, end == limit || Self.isQuote(bytes[end]) else { return nil }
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
        guard case .at(_, var start) = assignment else {
            return Candidate(start: name.lowerBound, end: name.lowerBound + Self.longestMatch)
        }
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
            var end = start
            let limit = min(bytes.count, start + Self.longestValue + 1)
            while end < limit, !Self.isQuote(bytes[end]), !Self.isLineBreak(bytes[end]),
                bytes[end] != UInt8(ascii: ";"), bytes[end] != UInt8(ascii: "\\")
            {
                end += 1
            }
            guard end < limit, Self.isQuote(bytes[end]) || bytes[end] == UInt8(ascii: ";"),
                end - start >= SecretDetector.minimumValueLength
            else { continue }
            // The expression may as well take a later name of the string.
            let farthest = min(bytes.count, quote + Self.longestMatch)
            while end < farthest, !Self.isQuote(bytes[end]), !Self.isLineBreak(bytes[end]) {
                end += 1
            }
            lastTried = quote
            body(Candidate(start: quote, end: end + 1))
        }
    }

    private func isBehindSemicolon(_ index: Int) -> Bool {
        var index = index
        while index > 0, bytes[index - 1] == 0x20 || bytes[index - 1] == 0x09 { index -= 1 }
        return index > 0 && bytes[index - 1] == UInt8(ascii: ";")
    }

    // MARK: - Parts of an assignment

    private enum Assignment {
        case at(operatorStart: Int, behind: Int)
        /// Something outside ASCII stands around the operator, which may be a blank.
        case unclear
    }

    /// The `:` or `=` that follows at `index`, perhaps behind blanks, and what comes behind it and
    /// further blanks.
    private func assignment(from index: Int) -> Assignment? {
        let start = skippingBlanks(from: index)
        guard start < bytes.count else { return nil }
        if bytes[start] >= 0x80 { return .unclear }
        guard Self.isOperator(bytes[start]) else { return nil }
        var behind = start
        while behind < bytes.count, Self.isOperator(bytes[behind]) { behind += 1 }
        behind = skippingBlanks(from: behind)
        if behind < bytes.count, bytes[behind] >= 0x80 { return .unclear }
        return .at(operatorStart: start, behind: behind)
    }

    private func skippingBlanks(from index: Int) -> Int {
        var index = index
        while index < bytes.count, Self.isBlank(bytes[index]) { index += 1 }
        return index
    }

    private func skipping(_ byte: UInt8, from index: Int) -> Int {
        var index = index
        while index < bytes.count, bytes[index] == byte { index += 1 }
        return index
    }

    private func endOfValue(from start: Int) -> Int {
        var end = start
        let limit = min(bytes.count, start + Self.longestValue)
        while end < limit, !Self.isBlank(bytes[end]), !Self.isQuote(bytes[end]),
            bytes[end] != UInt8(ascii: ","), bytes[end] != UInt8(ascii: ";")
        {
            end += 1
        }
        return end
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
