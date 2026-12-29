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
    private let language: SnippetLanguage
    private let scanner: CodeLiteralScanner
    /// The lines that are not blank, in order.
    private let lines: [Range<Int>]
    /// What each line holds when it is read on its own. A stray quote, for example in a comment,
    /// turns strings and code around in all that follows it.
    private let found: [CodeLiteralScanner.Found]
    /// Whether each unit belongs to a string of its line.
    private let isInText: [Bool]
    private var units: [UInt16] { scanner.units }

    static func holdsLiteralValue(_ text: String, language: SnippetLanguage) -> Bool {
        guard let syntax = CodeSyntax.syntax(of: language) else { return true }
        return CodeCredentialCheck(text, language: language, syntax: syntax).holdsLiteralValue()
    }

    private init(_ text: String, language: SnippetLanguage, syntax: CodeSyntax) {
        self.text = text
        self.language = language
        scanner = CodeLiteralScanner(Array(text.utf16), language: language, syntax: syntax)
        lines = Self.filledLines(of: scanner.units)
        found = lines.map(scanner.literals(inLine:))
        var isInText = [Bool](repeating: false, count: scanner.units.count)
        for index in found.lazy.flatMap(\.texts).flatMap(\.range) { isInText[index] = true }
        self.isInText = isInText
    }

    private func holdsLiteralValue() -> Bool {
        let names = names()
        guard !names.isEmpty else { return false }
        if holdsNumber(names: names) { return true }

        let namedLines = Set(names.map(\.line))
        let identifiers = identifiers(among: names)
        let nameEnds = Set(names.map(\.range.upperBound))
        let brackets = innermostBrackets()
        return (found.flatMap(\.texts) + found.flatMap(\.nested) + scanner.texts(in: text)).contains
        { literal in
            let line = line(at: literal.range.lowerBound)
            let nearby = (line - Self.reach)...line
            guard nearby.contains(where: namedLines.contains), !isKey(literal, brackets: brackets),
                let content = substring(literal.content)
            else { return false }
            return !CodeLiteralJudgement.isHarmless(
                content,
                isReference: isReference(literal, brackets: brackets, nameEnds: nameEnds))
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
    private func identifiers(among names: [Name]) -> [Int: Set<String>] {
        var identifiers: [Int: Set<String>] = [:]
        for name in names where !isInText[name.range.lowerBound] {
            let member = name.text.split(separator: ".").last ?? name.text
            identifiers[name.line, default: []].insert(CodeLiteralJudgement.letters(of: member))
        }
        return identifiers
    }

    /// Whether a number stands behind the name of a password on the same line, or starts the next
    /// one when the line ends in an operator or an opening bracket.
    private func holdsNumber(names: [Name]) -> Bool {
        var ends: [Int: Int] = [:]
        for name in names where CodeLiteralJudgement.isPasswordName(name.text) {
            ends[name.line] = min(ends[name.line] ?? .max, name.range.upperBound)
        }
        return ends.contains { line, end in
            if found[line].numbers.contains(where: { $0 >= end }) { return true }
            guard line + 1 < lines.count, let number = found[line + 1].numbers.first,
                units[lines[line + 1].lowerBound..<number].allSatisfy(Char.isBlank),
                let last = lines[line].last(where: { !Char.isBlank(units[$0]) })
            else { return false }
            return isGivingOperator(endingWith: last) || Char.isOpeningBracket(units[last])
        }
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

    // MARK: Values

    /// Whether the string is an argument of a call, an element of a list or an index, all by
    /// itself: `input('password')`, `['name', 'token']`, `row["secret"]`. The arguments of
    /// `std::string password("…")` and `setPassword("…")` are values.
    private func isReference(
        _ literal: CodeLiteralScanner.Text, brackets: [Int], nameEnds: Set<Int>
    ) -> Bool {
        guard let before = lastFilled(before: literal.range.lowerBound) else { return false }
        var bracket = before
        if units[before] == Char.comma {
            // The brackets inside a string are not known.
            guard !isInText[before] else { return false }
            bracket = brackets[before]
        }
        guard bracket >= 0 else { return false }
        if units[bracket] == Char.openBracket { return true }
        return units[bracket] == Char.openParen && opensCall(at: bracket)
            && !nameEnds.contains(bracket)
    }

    /// `input(`, `println!(` and PHP's `array(`, but not `= (` or `return(`.
    private func opensCall(at bracket: Int) -> Bool {
        let isMacro = bracket > 1 && units[bracket - 1] == Char.exclamation
        let end = isMacro ? bracket - 1 : bracket
        return endsOperand(at: end) || isArrayCall(at: bracket)
    }

    /// `=`, `=>`, `:`, `:=`, `==`, `??`, `||`, `?:` and the like. The `>` of a tag or of `->name`
    /// is none.
    private func isGivingOperator(endingWith index: Int) -> Bool {
        switch units[index] {
        case Char.equals, Char.colon, Char.question, Char.pipe: return true
        case Char.greaterThan:
            return index > 0
                && (units[index - 1] == Char.equals || units[index - 1] == Char.minus
                    || Char.isBlank(units[index - 1]))
        default: return false
        }
    }

    private func lastFilled(before end: Int) -> Int? {
        var position = end - 1
        while position >= 0, Char.isBlank(units[position]) || Char.isLineBreak(units[position]) {
            position -= 1
        }
        return position >= 0 ? position : nil
    }

    // MARK: Keys

    /// Whether `=>` stands behind keys; in the other languages it stands behind patterns.
    private var hasArrowKeys: Bool { language == .php || language == .ruby }

    /// For each unit the bracket that is open there, or -1. A closing bracket without its
    /// counterpart is passed over, and one that has it closes all brackets in between.
    private func innermostBrackets() -> [Int] {
        let counterparts = [
            Char.closeParen: Char.openParen, Char.closeBracket: Char.openBracket,
            Char.closeBrace: Char.openBrace,
        ]
        var open: [Int] = []
        var counts: [UInt16: Int] = [:]
        return units.indices.map { index in
            let innermost = open.last ?? -1
            let unit = units[index]
            if isInText[index] { return innermost }
            if Char.isOpeningBracket(unit) {
                open.append(index)
                counts[unit, default: 0] += 1
            } else if let counterpart = counterparts[unit], counts[counterpart, default: 0] > 0 {
                while let last = open.popLast() {
                    counts[units[last], default: 0] -= 1
                    if units[last] == counterpart { break }
                }
            }
            return innermost
        }
    }

    /// Whether keys stand in front of `=>` in this bracket: `[` and `array(` in PHP, any in Ruby.
    /// The braces of a PHP `match` hold patterns.
    private func holdsArrowKeys(_ bracket: Int) -> Bool {
        guard bracket >= 0 else { return false }
        if language == .ruby || units[bracket] == Char.openBracket { return true }
        return units[bracket] == Char.openParen && isArrayCall(at: bracket)
    }

    /// `array(` and `list(` of PHP.
    private func isArrayCall(at bracket: Int) -> Bool {
        guard language == .php, let last = lastFilled(before: bracket),
            let word = scanner.word(endingAt: last + 1)?.text.lowercased()
        else { return false }
        return word == "array" || word == "list"
    }

    /// Whether the string names an entry instead of being a value: `'name' => …`, `$row['name']`
    /// or `{ 'name': … }`. The brackets around it have to prove it, because `cond ? "…" : x`,
    /// `['…']` and `case "a", "…":` hold values.
    private func isKey(_ literal: CodeLiteralScanner.Text, brackets: [Int]) -> Bool {
        var next = literal.range.upperBound
        while next < units.count, Char.isBlank(units[next]) { next += 1 }
        guard next < units.count, let before = lastFilled(before: literal.range.lowerBound)
        else { return false }
        if units[next] == Char.closeBracket {
            return units[before] == Char.openBracket && opensSubscript(at: before)
        }
        // The brace of an interpolation holds no keys: `f"{'…':>10}"`.
        guard !isInText[before] else { return false }
        if units.matches([Char.equals, Char.greaterThan], at: next) {
            return hasArrowKeys && holdsArrowKeys(brackets[literal.range.lowerBound])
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
        return last == Char.closeBracket || last == Char.closeParen || endsOperand(at: bracket)
    }

    /// Whether a name ends here that is no keyword.
    private func endsOperand(at end: Int) -> Bool {
        guard end > 0, Char.isWordUnit(units[end - 1]) else { return false }
        guard let word = scanner.word(endingAt: end) else { return true }
        let isVariableOrMember =
            word.start > 0
            && [Char.dollar, Char.dot, Char.greaterThan].contains(units[word.start - 1])
        return isVariableOrMember || !scanner.isKeyword(word.text)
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
