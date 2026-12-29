import Foundation

/// Finds code in which the name of a credential stands near a literal value, such as
/// `'password' => 'Ab3xyz9q'` or a getter `Password` that returns a string some lines below.
/// `SecretDetector` does not know all of these forms and leaves short and plain words alone, so the
/// anonymiser would keep the value.
///
/// It only decides whether code is captured without asking. How name and value belong together does
/// not matter: when in doubt it reports a value, because leaving code out costs less than storing a
/// password.
struct CodeCredentialCheck {
    /// How many lines behind a name are searched for a value. Blank lines do not count.
    static let reach = 5

    private struct Name {
        let range: Range<Int>
        let line: Int
        let text: Substring
    }

    private let text: String
    private let syntax: CodeSyntax
    private let scanner: CodeLiteralScanner
    /// The lines that are not blank, in order.
    private let lines: [Range<Int>]
    private var units: [UInt16] { scanner.units }

    static func holdsLiteralValue(_ text: String, language: SnippetLanguage) -> Bool {
        guard let syntax = CodeSyntax.syntax(of: language) else { return true }
        return CodeCredentialCheck(text, language: language, syntax: syntax).holdsLiteralValue()
    }

    private init(_ text: String, language: SnippetLanguage, syntax: CodeSyntax) {
        self.text = text
        self.syntax = syntax
        scanner = CodeLiteralScanner(Array(text.utf16), language: language, syntax: syntax)
        lines = Self.filledLines(of: scanner.units)
    }

    private func holdsLiteralValue() -> Bool {
        let names = names()
        guard !names.isEmpty else { return false }
        let found = lines.map(scanner.literals(inLine:))
        if holdsNumber(found, names: names) { return true }

        let namedLines = Set(names.map(\.line))
        let lineTexts = found.flatMap(\.texts)
        let identifiers = identifiers(among: names, outside: lineTexts)
        // Each line is also read on its own, because a stray quote, for example in a comment,
        // turns strings and code around in all that follows it.
        return (lineTexts + scanner.texts(in: text)).contains { literal in
            let line = line(at: literal.range.lowerBound)
            let nearby = (line - Self.reach)...line
            guard nearby.contains(where: namedLines.contains), !isKey(literal),
                let content = substring(literal.content)
            else { return false }
            return !CodeLiteralJudgement.isHarmless(content)
                && !nearby.contains {
                    identifiers[$0]?.contains(CodeLiteralJudgement.letters(of: content)) ?? false
                }
        }
    }

    // MARK: Names and lines

    private func names() -> [Name] {
        let whole = NSRange(text.startIndex..., in: text)
        return CodeLiteralJudgement.credentialName.matches(in: text, range: whole).compactMap {
            guard let range = Range($0.range), let name = substring(range) else { return nil }
            return Name(range: range, line: line(at: range.lowerBound), text: name)
        }
    }

    /// The names by line that are no part of a string. A string may repeat one of them; a name in
    /// a string must not excuse the string it stands in.
    private func identifiers(
        among names: [Name], outside texts: [CodeLiteralScanner.Text]
    ) -> [Int: Set<String>] {
        var isInText = [Bool](repeating: false, count: units.count)
        for index in texts.lazy.flatMap(\.range) { isInText[index] = true }
        var identifiers: [Int: Set<String>] = [:]
        for name in names where !isInText[name.range.lowerBound] {
            let member = name.text.split(separator: ".").last ?? name.text
            identifiers[name.line, default: []].insert(CodeLiteralJudgement.letters(of: member))
        }
        return identifiers
    }

    /// Whether a number stands behind the name of a password on the same line.
    private func holdsNumber(_ found: [CodeLiteralScanner.Found], names: [Name]) -> Bool {
        var ends: [Int: Int] = [:]
        for name in names where CodeLiteralJudgement.isPasswordName(name.text) {
            ends[name.line] = min(ends[name.line] ?? .max, name.range.upperBound)
        }
        return ends.contains { line, end in found[line].numbers.contains { $0 >= end } }
    }

    private static func filledLines(of units: [UInt16]) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        while start < units.count {
            let end = units.endOfLine(from: start)
            if !units[start..<end].allSatisfy(Char.isBlank) { lines.append(start..<end) }
            start = end + 1
        }
        return lines
    }

    /// The last line that starts at or in front of `position`.
    private func line(at position: Int) -> Int {
        var low = 0
        var high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].lowerBound <= position { low = middle + 1 } else { high = middle }
        }
        return max(low - 1, 0)
    }

    private func substring(_ range: Range<Int>) -> Substring? {
        Range(NSRange(range), in: text).map { text[$0] }
    }

    // MARK: Keys

    /// Whether the string names an entry instead of being a value: `'name' => …`, `$row['name']`
    /// or `{ 'name': … }`. The brackets around it have to prove it, because `cond ? "…" : x`,
    /// `['…']` and `case "a", "…":` hold values.
    private func isKey(_ literal: CodeLiteralScanner.Text) -> Bool {
        var next = literal.range.upperBound
        while next < units.count, Char.isBlank(units[next]) { next += 1 }
        guard next < units.count else { return false }
        if units.matches([Char.equals, Char.greaterThan], at: next) { return true }

        var before = literal.range.lowerBound - 1
        while before >= 0, Char.isBlank(units[before]) || Char.isLineBreak(units[before]) {
            before -= 1
        }
        guard before >= 0 else { return false }
        if units[next] == Char.closeBracket {
            return units[before] == Char.openBracket && opensSubscript(at: before)
        }
        guard units[next] == Char.colon, next + 1 == units.count || units[next + 1] != Char.colon
        else { return false }
        return units[before] == Char.openBrace || units[before] == Char.openBracket
            || (units[before] == Char.comma && endsPair(at: before))
    }

    /// `row[` and `row['a'][`, but not `return[`.
    private func opensSubscript(at bracket: Int) -> Bool {
        guard bracket > 0 else { return false }
        let last = units[bracket - 1]
        if last == Char.closeBracket || last == Char.closeParen { return true }
        var start = bracket
        while start > 0, bracket - start <= syntax.longestKeyword, Char.isWordUnit(units[start - 1])
        {
            start -= 1
        }
        guard start < bracket else { return false }
        let isVariableOrMember =
            start > 0 && [Char.dollar, Char.dot, Char.greaterThan].contains(units[start - 1])
        return isVariableOrMember
            || !syntax.keywords.contains(String(decoding: units[start..<bracket], as: UTF16.self))
    }

    /// Whether the comma ends an entry with a key on the same line: `{ a: b,` or `"a": b,`.
    private func endsPair(at comma: Int) -> Bool {
        let reach = 256
        let limit = max(0, comma - reach)
        var position = comma - 1
        while position >= limit, !Char.isLineBreak(units[position]),
            units[position] != Char.semicolon
        {
            if units[position] == Char.colon, isKeyEnd(at: position, limit: limit) { return true }
            position -= 1
        }
        return false
    }

    /// Whether a name or string at the start of a line or entry stands in front of the colon.
    private func isKeyEnd(at colon: Int, limit: Int) -> Bool {
        var position = colon - 1
        while position >= limit, Char.isBlank(units[position]) { position -= 1 }
        let end = position
        while position >= limit,
            Char.isWordUnit(units[position]) || units[position] == Char.minus
                || units[position] == Char.doubleQuote || units[position] == Char.singleQuote
        {
            position -= 1
        }
        guard position < end else { return false }
        while position >= limit, Char.isBlank(units[position]) { position -= 1 }
        guard position >= limit else { return limit == 0 }
        return Char.isLineBreak(units[position])
            || [Char.openBrace, Char.openBracket, Char.comma].contains(units[position])
    }
}
