import Foundation

/// Finds the strings and whole numbers of code, for `CodeCredentialCheck`. It knows the quotes of
/// the language but no other syntax, so comments are read like code. Every step moves forward and
/// no quote is searched twice in vain, so the time grows in line with the length of the text.
struct CodeLiteralScanner {
    struct Text {
        /// With the quotes around it.
        let range: Range<Int>
        let content: Range<Int>
    }

    struct Found {
        var texts: [Text] = []
        /// Where a whole number of four or more digits starts.
        var numbers: [Int] = []
    }

    /// The label of a heredoc and its first line of content: `<<<EOT` in PHP, `<<~EOT` in Ruby.
    private static let heredoc = try! NSRegularExpression(
        pattern: #"<<(?:<[ \t]{0,8}|[~-]?)["'`]?([A-Za-z_][A-Za-z0-9_]*+)[^\r\n]*+\s*+"#
            + #"(?:(?!\1\b)([^\r\n]++))?"#)
    private static let minimumDigits = 4
    /// What may stand glued to the quote of a string: `b'…'`, `rf'…'`.
    static let stringPrefixes: Set<String> = ["b", "f", "r", "u", "br", "fr", "rb", "rf"]

    let units: [UInt16]
    private let syntax: CodeSyntax
    private let quotes: [CodeSyntax.Quote]
    private let openers: Set<UInt16>
    private let hasLifetimes: Bool
    private let hasHeredocs: Bool

    init(_ units: [UInt16], language: SnippetLanguage, syntax: CodeSyntax) {
        self.units = units
        self.syntax = syntax
        // Text in single quotes is read in every language: the code may be of a similar one.
        quotes = syntax.quotes + [CodeSyntax.Quote("'")]
        openers = Set(quotes.compactMap(\.open.first))
        hasLifetimes = language == .rust
        hasHeredocs = language == .php || language == .ruby
    }

    /// The literals of one line, read as if nothing were open in front of it.
    func literals(inLine line: Range<Int>) -> Found {
        scan(line, isWholeText: false)
    }

    /// The strings of the whole text, also those over several lines.
    func texts(in text: String) -> [Text] {
        let strings = scan(units.indices, isWholeText: true).texts
        guard hasHeredocs else { return strings }
        let whole = NSRange(text.startIndex..., in: text)
        return strings
            + Self.heredoc.matches(in: text, range: whole).compactMap { match in
                guard let range = Range(match.range), let content = Range(match.range(at: 2))
                else { return nil }
                return Text(range: range, content: content)
            }
    }

    private func scan(_ range: Range<Int>, isWholeText: Bool) -> Found {
        var found = Found()
        /// Up to where each quote is known to have no counterpart.
        var unclosedUntil = [Int](repeating: 0, count: quotes.count)
        var lineEnd = range.lowerBound
        var index = range.lowerBound
        scanning: while index < range.upperBound {
            if startsNumber(at: index) {
                let number = endOfNumber(from: index)
                if number.isWhole { found.numbers.append(index) }
                index = number.end
                continue
            }
            guard openers.contains(units[index]) else {
                index += 1
                continue
            }
            if index >= lineEnd { lineEnd = units.endOfLine(from: index) }
            for (kind, quote) in quotes.enumerated()
            where index >= unclosedUntil[kind] && opens(quote, at: index) {
                let limit = quote.spansLines ? range.upperBound : min(lineEnd, range.upperBound)
                let start = index + quote.open.count
                if let close = closing(quote, from: start, limit: limit) {
                    let end = close + quote.close.count
                    found.texts.append(Text(range: index..<end, content: start..<close))
                    index = end
                    continue scanning
                }
                unclosedUntil[kind] = limit
                if isWholeText, quote.spansLines, start <= limit {
                    found.texts.append(Text(range: index..<limit, content: start..<limit))
                }
            }
            index += 1
        }
        return found
    }

    /// The word that ends in front of `end`, if it is not longer than a keyword.
    func word(endingAt end: Int) -> (start: Int, text: String)? {
        var start = end
        while start > 0, end - start <= syntax.longestKeyword, Char.isWordUnit(units[start - 1]) {
            start -= 1
        }
        guard start < end, end - start <= syntax.longestKeyword else { return nil }
        return (start, String(decoding: units[start..<end], as: UTF16.self))
    }

    func isKeyword(_ word: String) -> Bool {
        syntax.keywords.contains(syntax.ignoresCase ? word.lowercased() : word)
    }

    // MARK: Strings

    private func opens(_ quote: CodeSyntax.Quote, at index: Int) -> Bool {
        guard units.matches(quote.open, at: index) else { return false }
        guard quote.open == [Char.singleQuote] else { return true }
        if hasLifetimes {
            // `'a'` and `'\n'` are characters, `&'static` is none.
            return index + 2 < units.count
                && (units[index + 1] == Char.backslash || units[index + 2] == Char.singleQuote)
        }
        return !isApostrophe(at: index)
    }

    private func closing(_ quote: CodeSyntax.Quote, from start: Int, limit: Int) -> Int? {
        var position = start
        while position + quote.close.count <= limit {
            if units[position] == quote.escape {
                position += 2
            } else if !units.matches(quote.close, at: position) {
                position += 1
            } else if quote.doubles,
                units.matches(quote.close, at: position + quote.close.count)
            {
                position += 2 * quote.close.count
            } else {
                return position
            }
        }
        return nil
    }

    /// Whether the quote belongs to a word of a comment or of markup: `don't`, `the users' names`,
    /// `l'heure`. Behind a keyword (`or'…'`) or between two longer words it opens a string.
    private func isApostrophe(at index: Int) -> Bool {
        if let word = word(endingAt: index)?.text,
            isKeyword(word) || Self.stringPrefixes.contains(word.lowercased())
        {
            return false
        }
        let longest = 3
        var start = index
        while start > 0, index - start < longest, Char.isWordUnit(units[start - 1]) { start -= 1 }
        guard start < index else { return false }
        var end = index + 1
        while end < units.count, end - index <= longest, Char.isWordUnit(units[end]) { end += 1 }
        return Char.isDigit(units[index - 1]) || index - start < longest
            || end - index <= longest
    }

    // MARK: Numbers

    private func startsNumber(at index: Int) -> Bool {
        guard Char.isDigit(units[index]) else { return false }
        guard index > 0 else { return true }
        let before = units[index - 1]
        return !Char.isWordUnit(before) && before != Char.dot && before != Char.dollar
    }

    /// Digits with separators (`12_345_678`, `12'345'678` in C++) and a suffix such as `UL`.
    private func endOfNumber(from start: Int) -> (end: Int, isWhole: Bool) {
        var end = start
        var digits = 0
        while end < units.count {
            if Char.isDigit(units[end]) {
                digits += 1
            } else if !(units[end] == Char.singleQuote || units[end] == UInt16(ascii: "_"))
                || end + 1 == units.count || !Char.isDigit(units[end + 1])
            {
                break
            }
            end += 1
        }
        var suffix = end
        while suffix < units.count, suffix - end < 2, "luLU".utf16.contains(units[suffix]) {
            suffix += 1
        }
        let isGlued = suffix < units.count && Char.isWordUnit(units[suffix])
        let isFraction =
            suffix + 1 < units.count && units[suffix] == Char.dot
            && Char.isDigit(units[suffix + 1])
        return (end, digits >= Self.minimumDigits && !isGlued && !isFraction)
    }
}

extension UInt16 {
    fileprivate init(ascii character: Unicode.Scalar) { self.init(UInt8(ascii: character)) }
}
