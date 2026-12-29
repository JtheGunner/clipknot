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
        /// The strings inside the interpolations of these texts.
        var nested: [Text] = []
        /// The quotes without a counterpart on the line, by their place in `quotes`.
        fileprivate var unclosed: [(kind: Int, start: Int)] = []
        /// Where a whole number of four or more digits starts.
        var numbers: [Int] = []
    }

    /// The start of a heredoc with its label: `<<<EOT` in PHP, `<<~EOT` in Ruby.
    private static let heredoc = try! NSRegularExpression(
        pattern: #"<<(?:<[ \t]{0,8}|[~-]?)["'`]?([A-Za-z_][A-Za-z0-9_]*+)[^\r\n]*+"#)
    /// The start of a raw string of C++ with its delimiter, and its end: `R"x(…)x"`.
    private static let rawStart = try! NSRegularExpression(
        pattern: #"R"([^()\\\s"]{0,16})\("#)
    private static let rawEnd = try! NSRegularExpression(
        pattern: #"\)([^()\\\s"]{0,16})""#)
    private static let minimumDigits = 4
    /// `_usize` in Rust.
    private static let longestSuffix = 6
    /// How deep interpolations in the strings of interpolations are read.
    private static let nestingLimit = 4
    /// What may stand glued to the quote of a string: `b'…'`, `rf'…'`.
    static let stringPrefixes: Set<String> = [
        "b", "f", "r", "t", "u", "br", "fr", "rb", "rf", "rt", "tr",
    ]

    let units: [UInt16]
    private let syntax: CodeSyntax
    private let quotes: [CodeSyntax.Quote]
    private let openers: Set<UInt16>
    private let hasLifetimes: Bool
    private let hasHeredocs: Bool
    private let hasRawStrings: Bool
    private let joinedEnds: [Int: Int]

    init(_ units: [UInt16], language: SnippetLanguage, syntax: CodeSyntax) {
        self.units = units
        self.syntax = syntax
        // Text in single quotes is read in every language: the code may be of a similar one.
        quotes = syntax.quotes + [CodeSyntax.Quote("'")]
        openers = Set(quotes.compactMap(\.open.first))
        hasLifetimes = language == .rust
        hasHeredocs = language == .php || language == .ruby
        hasRawStrings = language == .cpp || language == .c
        joinedEnds = Self.joinedEnds(of: units)
    }

    /// The literals of each line, read as if nothing were open in front of it.
    func literals(inLines lines: [Range<Int>]) -> [Found] {
        var closings = [Closing?](repeating: nil, count: quotes.count)
        return lines.map { line in
            var search = Search(quotes: quotes.count, lineEnd: line.upperBound)
            var found = scan(line, search: &search).found
            var outer = found.texts
            for _ in 0..<Self.nestingLimit where !outer.isEmpty {
                let inner = interpolations(in: outer, line: line)
                found.nested += inner.texts
                found.numbers += inner.numbers
                outer = inner.texts
            }
            found.nested += found.unclosed.map {
                unclosedText($0.start, kind: $0.kind, line: line, closing: &closings[$0.kind])
            }
            return found
        }
    }

    /// Where the search for the end of a string started, and the end or how far it could go on.
    private struct Closing {
        let start: Int
        let end: Int
    }

    /// A string without an end on its line. It goes on behind the line if a backslash ends that, or
    /// if its quotes span lines, unless the quote is the first character there: that one mostly
    /// closes a string that started further up.
    private func unclosedText(
        _ index: Int, kind: Int, line: Range<Int>, closing known: inout Closing?
    ) -> Text {
        let quote = quotes[kind]
        let start = min(index + quote.open.count, line.upperBound)
        let limit =
            quote.spansLines
            ? (startsLine(index, of: line) ? line.upperBound : units.count)
            : lastEnd(of: quote, onLineEndingAt: line.upperBound)
        guard limit > line.upperBound else {
            return Text(range: index..<line.upperBound, content: start..<line.upperBound)
        }
        // All quotes up to the end that was found have the same one.
        if known.map({ start < $0.start || start > $0.end }) ?? true {
            let end = closing(quote, from: start, limit: limit) ?? limit
            known = Closing(start: start, end: end)
        }
        let end = known?.end ?? units.count
        return Text(
            range: index..<min(end + quote.close.count, units.count), content: start..<end)
    }

    /// Up to where a string goes on whose quotes do not span lines by themselves.
    private func lastEnd(of quote: CodeSyntax.Quote, onLineEndingAt end: Int) -> Int {
        quote.escape == Char.backslash ? joinedEnds[end] ?? end : end
    }

    /// The end of each line that a backslash joins to the next one, with the end of the last line
    /// joined to it. Read from the end, so that no line is searched twice.
    private static func joinedEnds(of units: [UInt16]) -> [Int: Int] {
        var joined: [Int: Int] = [:]
        var nextEnd = units.count
        for end in units.indices.reversed() where Char.isLineBreak(units[end]) {
            let isPairEnd =
                units[end] == Char.newline && end > 0 && units[end - 1] == Char.carriageReturn
            if isPairEnd { continue }
            var start = end
            while start > 0, units[start - 1] == Char.backslash { start -= 1 }
            if (end - start) % 2 == 1 { joined[end] = joined[nextEnd] ?? nextEnd }
            nextEnd = end
        }
        return joined
    }

    private func startsLine(_ index: Int, of line: Range<Int>) -> Bool {
        units[line.lowerBound..<index].allSatisfy(Char.isBlank)
    }

    /// The last unit in front of `end` that is no blank and no line break.
    func lastFilled(before end: Int) -> Int? {
        var position = end - 1
        while position >= 0, Char.isBlank(units[position]) || Char.isLineBreak(units[position]) {
            position -= 1
        }
        return position >= 0 ? position : nil
    }

    /// Reads what follows a bracket such as `${`, `#{`, `\(` or `{` in a string as code, up to its
    /// counterpart. That may lie behind the end of the string, because the first quote inside an
    /// interpolation seems to close it: `"${name ?: "…"}"`.
    private func interpolations(in texts: [Text], line: Range<Int>) -> Found {
        var search = Search(quotes: quotes.count, lineEnd: line.upperBound)
        var found = Found()
        var end = line.lowerBound
        for text in texts {
            for index in text.content where index >= end && opensInterpolation(at: index) {
                let inner = scan(
                    index + 1..<line.upperBound, search: &search, stopsAtBracket: true)
                found.texts += inner.found.texts
                found.numbers += inner.found.numbers
                end = inner.end
            }
        }
        return found
    }

    private func opensInterpolation(at index: Int) -> Bool {
        if units[index] == Char.openBrace { return true }
        return units[index] == Char.openParen && index > 0
            && [Char.backslash, Char.dollar, Char.hash].contains(units[index - 1])
    }

    /// The strings of the whole text, also those over several lines.
    func texts(in text: String) -> [Text] {
        var search = Search(quotes: quotes.count)
        let strings = scan(units.indices, search: &search, keepsUnclosed: true).found.texts
        if hasRawStrings { return strings + rawStrings(in: text) }
        return hasHeredocs ? strings + heredocs(in: text) : strings
    }

    /// The raw strings of C++ with their whole content, up to the next end with their delimiter.
    private func rawStrings(in text: String) -> [Text] {
        let whole = NSRange(text.startIndex..., in: text)
        let starts = Self.rawStart.matches(in: text, range: whole)
        guard !starts.isEmpty else { return [] }
        var closings = Self.rawEnd.matches(in: text, range: whole)
        /// The nearest end behind the current start for each delimiter.
        var ends: [ArraySlice<UInt16>: Range<Int>] = [:]
        return starts.reversed().compactMap { match in
            guard let range = Range(match.range), let delimiter = Range(match.range(at: 1))
            else { return nil }
            while let last = closings.last, last.range.location >= range.upperBound {
                if let end = Range(last.range), let name = Range(last.range(at: 1)) {
                    ends[units[name]] = end
                }
                closings.removeLast()
            }
            let end = ends[units[delimiter]] ?? units.count..<units.count
            return Text(
                range: range.lowerBound..<end.upperBound,
                content: range.upperBound..<end.lowerBound)
        }
    }

    /// The heredocs with their whole content, up to the next line that starts with the label.
    private func heredocs(in text: String) -> [Text] {
        let whole = NSRange(text.startIndex..., in: text)
        let starts = Self.heredoc.matches(in: text, range: whole)
        guard !starts.isEmpty else { return [] }
        var lines = lineStarts()
        /// The nearest line behind the current heredoc that starts with each word.
        var ends: [String: Int] = [:]
        return starts.reversed().compactMap { match in
            guard let range = Range(match.range), let label = Range(match.range(at: 1))
            else { return nil }
            while let line = lines.last, line >= range.upperBound {
                if let word = firstWord(from: line) { ends[word] = line }
                lines.removeLast()
            }
            let end = ends[String(decoding: units[label], as: UTF16.self)] ?? units.count
            return Text(range: range.lowerBound..<end, content: range.upperBound..<end)
        }
    }

    private func lineStarts() -> [Int] {
        [0] + units.indices.filter { Char.isLineBreak(units[$0]) }.map { $0 + 1 }
    }

    private func firstWord(from line: Int) -> String? {
        var start = line
        while start < units.count, Char.isBlank(units[start]) { start += 1 }
        var end = start
        while end < units.count, Char.isWordUnit(units[end]) { end += 1 }
        return end > start ? String(decoding: units[start..<end], as: UTF16.self) : nil
    }

    /// What is known about the rest of a line, so that it is not searched again.
    private struct Search {
        /// Up to where each quote is known to have no counterpart.
        var unclosedUntil: [Int]
        var lineEnd: Int

        init(quotes: Int, lineEnd: Int = 0) {
            unclosedUntil = [Int](repeating: 0, count: quotes)
            self.lineEnd = lineEnd
        }
    }

    /// - Parameters:
    ///   - keepsUnclosed: whether a string without an end counts, up to where it could go on.
    ///   - stopsAtBracket: whether a closing bracket without its counterpart ends the scan.
    private func scan(
        _ range: Range<Int>, search: inout Search, keepsUnclosed: Bool = false,
        stopsAtBracket: Bool = false
    ) -> (found: Found, end: Int) {
        var found = Found()
        var depth = 0
        var index = range.lowerBound
        scanning: while index < range.upperBound {
            if stopsAtBracket {
                if Char.isOpeningBracket(units[index]) { depth += 1 }
                if Char.isClosingBracket(units[index]) { depth -= 1 }
                if depth < 0 { return (found, index + 1) }
            }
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
            if index >= search.lineEnd { search.lineEnd = units.endOfLine(from: index) }
            for (kind, quote) in quotes.enumerated()
            where index >= search.unclosedUntil[kind] && opens(quote, at: index) {
                let lineEnd = lastEnd(of: quote, onLineEndingAt: search.lineEnd)
                let limit = quote.spansLines ? range.upperBound : min(lineEnd, range.upperBound)
                let start = index + quote.open.count
                if let close = closing(quote, from: start, limit: limit) {
                    let end = close + quote.close.count
                    found.texts.append(Text(range: index..<end, content: start..<close))
                    index = end
                    continue scanning
                }
                search.unclosedUntil[kind] = limit
                if !keepsUnclosed {
                    found.unclosed.append((kind, index))
                } else if start <= limit {
                    found.texts.append(Text(range: index..<limit, content: start..<limit))
                }
            }
            index += 1
        }
        return (found, range.upperBound)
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
        if let (start, word) = word(endingAt: index) {
            // `-eq'…'` in PowerShell.
            let isOperator =
                syntax.hasDashParameters && start > 0 && units[start - 1] == Char.minus
            if isOperator || isKeyword(word) || Self.stringPrefixes.contains(word.lowercased()) {
                return false
            }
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

    /// Digits with separators (`12_345_678`, `12'345'678` in C++) and a suffix such as `UL`, `n`
    /// or `u64`.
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
        while suffix < units.count, suffix - end <= Self.longestSuffix,
            Char.isWordUnit(units[suffix])
        {
            suffix += 1
        }
        let suffixStart = units[end..<suffix].first { $0 != UInt16(ascii: "_") }
        let isGlued =
            suffix - end > Self.longestSuffix
            || (suffix > end && !(suffixStart.map("uUlLnim".utf16.contains) ?? false))
        let isFraction =
            suffix + 1 < units.count && units[suffix] == Char.dot
            && Char.isDigit(units[suffix + 1])
        return (end, digits >= Self.minimumDigits && !isGlued && !isFraction)
    }
}

extension UInt16 {
    fileprivate init(ascii character: Unicode.Scalar) { self.init(UInt8(ascii: character)) }
}
