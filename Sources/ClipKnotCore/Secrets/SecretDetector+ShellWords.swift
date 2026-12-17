import Foundation

/// A shell glues quoted and unquoted parts into one word (`abc'def'`, `'ab'\''cd'`, `$'…'`), so a
/// value may reach beyond what a rule's expression captured. It may also be longer than the
/// expression's length limit.
extension SecretDetector {
    /// Which characters carry a value on behind what was captured.
    enum WordRest: Sendable {
        /// Up to a blank or a shell operator.
        case shell
        /// Up to a blank, a quote, `,` or `;`, like the key/value rule.
        case assigned
    }

    /// The kinds of closing quote a rule searched for in vain, each with the end of the line it
    /// reached. A search further along that line cannot succeed either, so a line full of unclosed
    /// quotes is read only once. Calls have to come with ascending positions.
    struct FailedQuoteSearches {
        fileprivate struct Kind: Hashable {
            let quote: UInt8
            let takesEscapes: Bool
        }

        fileprivate var lineEnds: [Kind: String.Index] = [:]
    }

    /// How many of the unquoted parentheses close one that was opened in front of the word.
    private struct OpenParentheses {
        var unopened = 0

        mutating func read(_ byte: UInt8) {
            if byte == UInt8(ascii: "(") { unopened -= 1 }
            if byte == UInt8(ascii: ")") { unopened += 1 }
        }
    }

    /// How far back on its line the quotes in front of a value are followed.
    private static let quoteContextReach = 1024
    /// What may follow a closing quote within the same word, besides letters, digits, another
    /// quote and an escaped quote. Anything else is read as the code around a string.
    private static let gluedCharacters = Array("$_@".utf8)
    /// These carry a word on in a shell only. Behind a key, the string may as well end in front of
    /// code, as in `password="…"?a:b`.
    private static let codeCharacters = Array("!#%^*?~-".utf8)
    private static let pathAndOperatorCharacters = Array("./=:".utf8)

    /// The value of the whole word that starts with `fragment`; nil when the word ends there.
    static func shellWord(
        startingWith fragment: Range<String.Index>, rest: WordRest, in text: String,
        failedSearches: inout FailedQuoteSearches
    ) -> Range<String.Index>? {
        let bytes = text.utf8
        var index = fragment.upperBound
        guard index < bytes.endIndex else { return nil }
        let isAtQuote = isQuote(bytes[index])
        // Only a value at the length limit goes on with plain characters.
        let isCut =
            !isAtQuote && bytes[fragment].count >= maximumValueLength
            && !isWordEnd(bytes[index], rest: rest)
        // Code between two strings only looks like a quoted word.
        guard isAtQuote || isCut, !isConcatenation(text[fragment]), !isPlaceholder(text[fragment])
        else { return nil }

        var enclosing = openQuote(at: fragment.lowerBound, in: text)
        // Where the quotes in front are out of reach, the one right around the value counts.
        if enclosing == nil, isAtQuote, fragment.lowerBound > bytes.startIndex,
            bytes[bytes.index(before: fragment.lowerBound)] == bytes[index]
        {
            enclosing = bytes[index]
        }
        let surrounding = enclosing
        var segments = 0
        var end = index
        var isClosedAtEnd = false
        var parentheses = OpenParentheses()
        if surrounding == nil {
            for byte in bytes[fragment] { parentheses.read(byte) }
        }
        // Up to here the word is quoted: a parenthesis in there is part of the value.
        var quotedEnd = fragment.lowerBound
        while index < bytes.endIndex {
            let byte = bytes[index]
            let next = bytes.index(after: index)
            if let quote = enclosing {
                if byte != quote {
                    // Another quote is literal in here, and the expression stopped for it.
                    guard isCut, !isQuote(byte), !isWordEnd(byte, rest: rest) else { break }
                    index = next
                    end = index
                    quotedEnd = end
                    continue
                }
                enclosing = nil
                quotedEnd = index
                index = next
                guard index < bytes.endIndex,
                    isGlued(at: index, takesCode: rest == .shell, in: bytes)
                else {
                    isClosedAtEnd = true
                    break
                }
            } else if isQuote(byte) {
                // In front of a blank or an operator the quote belongs to the code around.
                guard next < bytes.endIndex, !Array(" \t\r\n,;)]}+.:=<>".utf8).contains(bytes[next])
                else { break }
                let isANSI =
                    byte == UInt8(ascii: "'") && index > bytes.startIndex
                    && bytes[bytes.index(before: index)] == UInt8(ascii: "$")
                guard
                    let close = closingQuote(
                        behind: index, isANSI: isANSI, in: bytes, failed: &failedSearches)
                else { break }
                segments += 1
                index = bytes.index(after: close)
                end = index
                quotedEnd = end
            } else if isWordEnd(byte, rest: rest) {
                break
            } else if byte == UInt8(ascii: "\\"), next < bytes.endIndex {
                if bytes[next] == UInt8(ascii: "\n") || bytes[next] == UInt8(ascii: "\r") { break }
                index = bytes.index(after: next)
                end = index
            } else {
                parentheses.read(byte)
                index = next
                end = index
            }
        }
        // A parenthesis the word never opened closes a substitution around the command.
        while parentheses.unopened > 0, end > quotedEnd,
            bytes[bytes.index(before: end)] == UInt8(ascii: ")")
        {
            bytes.formIndex(before: &end)
            parentheses.unopened -= 1
        }
        guard end > fragment.upperBound else { return nil }
        // A quote that closes the one around the value stays outside, as in `'ab'\''cd'`.
        if !isClosedAtEnd, segments > 0, let surrounding,
            bytes[bytes.index(before: end)] == surrounding
        {
            return fragment.lowerBound..<bytes.index(before: end)
        }
        return value(
            from: fragment, to: end, segments: segments, isClosedAtEnd: isClosedAtEnd,
            keepsOpening: rest == .shell, in: text)
    }

    /// The word without the quotes that only surround it.
    private static func value(
        from fragment: Range<String.Index>, to end: String.Index, segments: Int,
        isClosedAtEnd: Bool, keepsOpening: Bool, in text: String
    ) -> Range<String.Index> {
        let bytes = text.utf8
        var start = fragment.lowerBound
        let last = bytes.index(before: end)
        // `$'ab cd'` is one quoted word: its content is the value.
        var opening = start
        if opening < end, bytes[opening] == UInt8(ascii: "$") { bytes.formIndex(after: &opening) }
        var failedSearches = FailedQuoteSearches()
        if segments == 1, !isClosedAtEnd, opening < last, isQuote(bytes[opening]),
            bytes[last] == bytes[opening],
            closingQuote(
                behind: opening, isANSI: opening != start, in: bytes, failed: &failedSearches)
                == last
        {
            return bytes.index(after: opening)..<last
        }
        // The word goes on behind a quote that opened it, as in `"ab"cd`: keep that quote. Behind
        // a key, the anonymiser finds the quotes itself.
        if keepsOpening, !isClosedAtEnd, start > bytes.startIndex {
            let before = bytes.index(before: start)
            if isQuote(bytes[before]), fragment.upperBound < end,
                bytes[fragment.upperBound] == bytes[before], bytes[last] != bytes[before]
            {
                start = before
            }
        }
        return start..<end
    }

    /// Whether the word goes on at `index`, right behind a closing quote.
    private static func isGlued(
        at index: String.Index, takesCode: Bool, in bytes: String.UTF8View
    ) -> Bool {
        let byte = bytes[index]
        let next = bytes.index(after: index)
        if byte == UInt8(ascii: "\\") { return next < bytes.endIndex && isQuote(bytes[next]) }
        if isQuote(byte) {
            // In front of a blank or a bracket it is the quote of the code around.
            return next < bytes.endIndex && !Array(" \t\r\n,;)]}".utf8).contains(bytes[next])
        }
        let scalar = Unicode.Scalar(byte)
        return byte >= 0x80 || scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)
            || gluedCharacters.contains(byte) || takesCode && codeCharacters.contains(byte)
            || takesCode && isPathOrOperatorBetweenWords(byte, at: next, in: bytes)
    }

    /// `.`, `/`, `=` and `:` carry a shell word on only when a letter or digit follows:
    /// `-p'ab'.cd`, but not the full stop that ends a sentence.
    private static func isPathOrOperatorBetweenWords(
        _ byte: UInt8, at next: String.Index, in bytes: String.UTF8View
    ) -> Bool {
        guard pathAndOperatorCharacters.contains(byte), next < bytes.endIndex else { return false }
        let following = Unicode.Scalar(bytes[next])
        return following.properties.isAlphabetic || ("0"..."9").contains(following)
    }

    private static func isQuote(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'")
    }

    private static func isWordEnd(_ byte: UInt8, rest: WordRest) -> Bool {
        switch byte {
        case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\r"), UInt8(ascii: "\n"): true
        case UInt8(ascii: ";"): true
        case UInt8(ascii: ","): rest == .assigned
        case UInt8(ascii: "&"), UInt8(ascii: "|"), UInt8(ascii: "<"), UInt8(ascii: ">"),
            UInt8(ascii: "`"):
            rest == .shell
        default: false
        }
    }

    /// The quote that closes the one at `index`, on the same line.
    private static func closingQuote(
        behind index: String.Index, isANSI: Bool, in bytes: String.UTF8View,
        failed: inout FailedQuoteSearches
    ) -> String.Index? {
        let quote = bytes[index]
        let takesEscapes = isANSI || quote == UInt8(ascii: "\"")
        let kind = FailedQuoteSearches.Kind(quote: quote, takesEscapes: takesEscapes)
        if let lineEnd = failed.lineEnds[kind], index < lineEnd { return nil }
        var cursor = bytes.index(after: index)
        while cursor < bytes.endIndex {
            let byte = bytes[cursor]
            if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") { break }
            if byte == quote { return cursor }
            bytes.formIndex(after: &cursor)
            if takesEscapes, byte == UInt8(ascii: "\\"), cursor < bytes.endIndex {
                bytes.formIndex(after: &cursor)
            }
        }
        failed.lineEnds[kind] = cursor
        return nil
    }

    /// The quote of the shell string that is open at `index`; nil outside quotes and in a command
    /// substitution, and when the start of the line is out of reach.
    static func openQuote(at index: String.Index, in text: String) -> UInt8? {
        let bytes = text.utf8
        var before = bytes[..<index].suffix(quoteContextReach)
        var isLineStartSeen = before.startIndex == bytes.startIndex
        if let lineBreak = before.lastIndex(where: {
            $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r")
        }) {
            before = before[before.index(after: lineBreak)...]
            isLineStartSeen = true
        }
        guard isLineStartSeen else { return nil }

        // The innermost context last: a quote, `)` for `$(`, or a backtick.
        var contexts: [UInt8] = []
        var isEscaped = false
        var previous: UInt8 = 0
        for byte in before {
            defer { previous = byte }
            if isEscaped {
                isEscaped = false
                continue
            }
            let context = contexts.last
            if context == UInt8(ascii: "'") {
                if byte == context { contexts.removeLast() }
                continue
            }
            switch byte {
            case UInt8(ascii: "\\"): isEscaped = true
            case UInt8(ascii: "\""):
                if context == byte { contexts.removeLast() } else { contexts.append(byte) }
            case UInt8(ascii: "`"):
                if context == byte { contexts.removeLast() } else { contexts.append(byte) }
            case UInt8(ascii: "'"):
                if context != UInt8(ascii: "\"") { contexts.append(byte) }
            case UInt8(ascii: "(") where previous == UInt8(ascii: "$"):
                contexts.append(UInt8(ascii: ")"))
            case UInt8(ascii: ")"):
                if context == byte { contexts.removeLast() }
            default: break
            }
        }
        return contexts.last.flatMap { isQuote($0) ? $0 : nil }
    }
}
