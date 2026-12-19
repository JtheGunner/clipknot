import Foundation

/// Empties strings that span several lines: templates, documentation strings and heredocs. They
/// hold text of any kind, which says nothing about the program around them.
///
/// A quote without a partner is common in prose, comments and other languages. So a string needs a
/// place where a value starts and an end that closes an expression; otherwise the quote is text.
enum MultilineStringRule {
    /// `text = <<~MD` in Ruby and `<<<MD` in PHP.
    private static let heredoc = SnippetFilter.regex(#"<<[<~-]?["']?([A-Z_]\w*+)["']?"#)

    /// The lines with each such string joined to one line that keeps only its quotes. Fenced
    /// blocks stay as they are: they belong to a Markdown document.
    static func emptyingStrings(in lines: [String], isTruncated: Bool) -> [String] {
        let source = lines.map { Array($0.utf8) }
        var result: [String] = []
        var fence = FencedBlock()
        var index = 0
        while index < lines.count {
            let content = lines[index].drop(while: \.isWhitespace)
            index += 1
            if fence.contains(content) || isCommentLine(content) {
                result.append(lines[index - 1])
                continue
            }
            var line = source[index - 1]
            var position = 0
            // A line asks only once for the end of each kind of string, which keeps this linear.
            var searched: Set<[UInt8]> = []
            while let opener = nextOpener(in: line, from: position) {
                position = opener.end
                guard searched.insert(opener.quotes).inserted else { continue }
                guard let end = end(of: opener, in: source[index...]) else {
                    guard isTruncated, opener.style == .documentation else { continue }
                    // The inspected part ends inside the string.
                    result.append(string(line[..<opener.end]))
                    return result
                }
                line = Array(line[..<opener.end]) + source[end.line][end.position...]
                position = opener.end + opener.quotes.count
                index = end.line + 1
                searched = []
            }
            if let end = endOfHeredoc(openedIn: string(line[...]), in: lines[index...]) {
                line += end.rest.utf8
                index = end.line + 1
            }
            result.append(string(line[...]))
        }
        return result
    }

    private static func isCommentLine(_ content: Substring) -> Bool {
        content.hasPrefix("//") || content.hasPrefix("# ")
    }

    private static func string(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    // MARK: - Quotes

    private enum Style {
        case plain
        /// Three quotes in a row.
        case documentation
        /// `@"…"` in C#: a backslash is text and a doubled quote stands for one.
        case verbatim
        /// `r#"…"#` in Rust: nothing is escaped.
        case raw
    }

    private struct Opener {
        let quotes: [UInt8]
        let style: Style
        /// The position behind the quotes.
        let end: Int
        /// The braces of a `${…}` that are still open at the end of the line.
        var depth = 0
    }

    private static let backslash = UInt8(ascii: "\\")
    private static let slash = UInt8(ascii: "/")
    private static let star = UInt8(ascii: "*")
    private static let hash = UInt8(ascii: "#")
    private static let space = UInt8(ascii: " ")
    private static let tab = UInt8(ascii: "\t")
    private static let apostrophe = UInt8(ascii: "'")
    private static let backtick = UInt8(ascii: "`")
    private static let at = UInt8(ascii: "@")
    private static let dollar = UInt8(ascii: "$")
    private static let quotationMark = UInt8(ascii: "\"")
    private static let quotes: Set<UInt8> = [quotationMark, apostrophe, backtick]
    private static let valueStarts = Set("=(,+.[{:?>".utf8)
    private static let expressionEnds = Set(";,)].}+:? \t".utf8)
    /// Commands and keywords that take a string without brackets. Behind a word of a sentence they
    /// are only words, so they have to start a statement.
    private static let valueKeyword = SnippetFilter.regex(
        #"(?:^|[;{}()>&|])\h*+(?:return|yield|throw|echo|print|puts)(?:\h++-\w++)*+\h*+$"#)
    /// The program of `jq` stands in single quotes behind its options.
    private static let jqCommand = SnippetFilter.regex(#"(?:^|[|;&(])\h*+jq\h[^'"|;]*+$"#)

    /// The next string that does not end on its line. Strings that do are skipped, and so is a
    /// comment at the end of the line.
    private static func nextOpener(in line: [UInt8], from start: Int) -> Opener? {
        var index = start
        while index < line.count {
            let byte = line[index]
            let next = index + 1 < line.count ? line[index + 1] : space
            let isSpaced = index == 0 || line[index - 1] == space || line[index - 1] == tab
            if byte == backslash {
                index += 2
                continue
            }
            if byte == slash, isSpaced, next == slash || next == star { return nil }
            if byte == hash, isSpaced, next == space { return nil }
            guard quotes.contains(byte) else {
                index += 1
                continue
            }
            if byte == quotationMark, let opener = prefixedOpener(in: line, at: index) {
                var depth = 0
                guard let end = position(of: opener, in: line, from: opener.end, &depth)
                else { return opener }
                index = end + opener.quotes.count
                continue
            }
            let run = line[index...].prefix { $0 == byte }.count
            if byte != backtick, run >= 3 {
                let opener = Opener(
                    quotes: [byte, byte, byte], style: .documentation, end: index + 3)
                var depth = 0
                guard let end = position(of: opener, in: line, from: opener.end, &depth)
                else { return opener }
                index = end + 3
                continue
            }
            if run >= 2 {
                // An empty string or a run of backticks.
                index += run
                continue
            }
            if byte == apostrophe, index > 0, isWord(line[index - 1]) {
                index += 1
                continue
            }
            var depth = 0
            var opener = Opener(quotes: [byte], style: .plain, end: index + 1)
            if let end = position(of: opener, in: line, from: opener.end, &depth) {
                index = end + 1
            } else if startsValue(line, at: index) {
                opener.depth = depth
                return opener
            } else {
                index += 1
            }
        }
        return nil
    }

    /// The string of C# or Rust whose quotation mark stands at `index` behind its prefix.
    private static func prefixedOpener(in line: [UInt8], at index: Int) -> Opener? {
        let before = line[..<index]
        let signs = before.reversed().prefix { $0 == at || $0 == dollar }
        if signs.count <= 2, signs.filter({ $0 == at }).count == 1 {
            guard startsValue(line, at: index - signs.count) else { return nil }
            return Opener(quotes: [quotationMark], style: .verbatim, end: index + 1)
        }
        let hashes = before.reversed().prefix { $0 == hash }.count
        guard hashes > 0 else { return nil }
        var prefix = before.dropLast(hashes)
        guard prefix.popLast() == UInt8(ascii: "r") else { return nil }
        if prefix.last == UInt8(ascii: "b") { prefix.removeLast() }
        guard prefix.last.map({ !isWord($0) }) ?? true else { return nil }
        return Opener(
            quotes: [quotationMark] + Array(repeating: hash, count: hashes), style: .raw,
            end: index + 1)
    }

    /// Whether a value can start here: behind an operator, a bracket or a keyword, or behind the
    /// tag of a template.
    private static func startsValue(_ line: [UInt8], at index: Int) -> Bool {
        let before = line[..<index]
        if line[index] == backtick, let last = before.last,
            isWord(last) || last == UInt8(ascii: ")")
        {
            return true
        }
        guard let last = before.last(where: { $0 != space && $0 != tab }) else { return false }
        if valueStarts.contains(last) { return true }
        let text = string(before)
        return SnippetFilter.matches(valueKeyword, text)
            || (line[index] == apostrophe && SnippetFilter.matches(jqCommand, text))
    }

    private static func isWord(_ byte: UInt8) -> Bool {
        byte >= 0x80 || byte == UInt8(ascii: "_")
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
            || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte | 0x20)
    }

    private static func end(
        of opener: Opener, in rest: ArraySlice<[UInt8]>
    ) -> (line: Int, position: Int)? {
        var depth = opener.depth
        for (line, bytes) in zip(rest.indices, rest) {
            guard let position = position(of: opener, in: bytes, from: 0, &depth) else {
                continue
            }
            let behind = position + opener.quotes.count
            let closes =
                opener.style == .documentation || opener.style == .raw || behind == bytes.count
                || expressionEnds.contains(bytes[behind])
                // `"@` ends a here-string of PowerShell.
                || (opener.style == .verbatim && bytes[behind] == at)
            return closes ? (line, position) : nil
        }
        return nil
    }

    /// The first unescaped quotes. `depth` counts the open braces of a `${…}` in a template, whose
    /// own strings do not end it.
    private static func position(
        of opener: Opener, in line: [UInt8], from start: Int, _ depth: inout Int
    ) -> Int? {
        let quotes = opener.quotes
        let isEscaping = opener.style == .plain || opener.style == .documentation
        let isTemplate = quotes == [backtick]
        var index = start
        while index < line.count {
            let byte = line[index]
            if isEscaping, byte == backslash {
                index += 2
                continue
            }
            if opener.style == .verbatim, line[index...].starts(with: [quotes[0], quotes[0]]) {
                index += 2
                continue
            }
            if isTemplate, byte == UInt8(ascii: "{"),
                depth > 0 || (index > start && line[index - 1] == UInt8(ascii: "$"))
            {
                depth += 1
            } else if depth > 0, byte == UInt8(ascii: "}") {
                depth -= 1
            } else if depth == 0, byte == quotes[0], line[index...].starts(with: quotes) {
                return index
            }
            index += 1
        }
        return nil
    }

    // MARK: - Heredocs

    /// The line that ends the heredoc, and what follows the name on it.
    private static func endOfHeredoc(
        openedIn line: String, in rest: ArraySlice<String>
    ) -> (line: Int, rest: Substring)? {
        guard line.contains("<<") else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = heredoc.firstMatch(in: line, range: range),
            let name = Range(match.range(at: 1), in: line).map({ line[$0] })
        else { return nil }
        for (index, candidate) in zip(rest.indices, rest) {
            let content = candidate.drop(while: \.isWhitespace)
            guard content.hasPrefix(name) else { continue }
            let behind = content.dropFirst(name.count)
            if behind.first.map({ ";,).]".contains($0) }) ?? true { return (index, behind) }
        }
        return nil
    }
}

/// Follows the fenced blocks of a document line by line.
struct FencedBlock {
    private var open: String?

    /// Whether the line belongs to a fenced block, its first and last line included.
    mutating func contains(_ content: Substring) -> Bool {
        if let fence = open {
            if content == fence { open = nil }
            return true
        }
        open = ["```", "~~~"].first(where: content.hasPrefix)
        return open != nil
    }
}
