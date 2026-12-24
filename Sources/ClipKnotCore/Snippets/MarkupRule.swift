import Foundation

/// Tells PHP pages, HTML and XML apart.
enum MarkupRule {
    struct Match {
        /// PHP, HTML or XML.
        let language: SnippetLanguage
        /// The text that is no part of the markup. Another language there contradicts the match.
        let outsideText: String
    }

    private static let phpTagLine = SnippetFilter.regex(
        #"(?m)^\h*+<\?(?:php(?:$|\h[^\n;$({:]{0,300}+[;$({:])|=\h*+[\w$"'(\\])"#)
    /// A tag behind other markup; one in backticks is only mentioned.
    private static let phpTagInLine = SnippetFilter.regex(
        #"(?m)[^\n`]<\?(?:php(?:$|\h[^\n;$({:]{0,300}+[;$({:])|=\h*+[\w$"'(\\])"#)
    private static let elementLine = SnippetFilter.regex(
        #"(?m)^(?:<([A-Za-z][\w:.-]{0,60})(?:\h[^<>\n]{0,300})?>[^\n]{0,400}</\1>$|</[A-Za-z][\w:.-]{0,60}>$|<\?xml\h|<!(?i:doctype)\h)"#
    )

    /// A first line that opens an element, and the centred head many README files start with.
    private static let openingLine = SnippetFilter.regex(
        #"^\h*+<([a-z][a-z0-9]*+)(?:\h[^<>]*+)?>"#)
    private static let centredElement = SnippetFilter.regex(
        #"^\h*+<(?:div|p|h[1-6])\h[^<>]*?\balign=["']?center\b"#)

    /// Whether the text starts with the tag of an HTML element.
    static func startsWithHTMLElement(_ line: String) -> Bool {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = openingLine.firstMatch(in: line, range: range),
            let name = Range(match.range(at: 1), in: line)
        else { return false }
        // Scripts and styles are read as what they contain.
        return HTMLTags.known.contains(String(line[name]))
            && !HTMLTags.raw.contains(String(line[name]))
    }

    static func startsWithCentredElement(_ line: String) -> Bool {
        SnippetFilter.matches(centredElement, line)
    }

    static func match(_ lines: [String], isTruncated: Bool) -> Match? {
        let text = lines.joined(separator: "\n")
        let startsWithMarkup = text.first { !$0.isWhitespace } == "<"
        let isPHP =
            (SnippetFilter.matches(phpTagLine, text) && !isInsideFence(lines))
            || (startsWithMarkup && SnippetFilter.matches(phpTagInLine, text))
        if isPHP {
            let page = removingPHPBlocks(from: text)
            let markup = markupMatch(page, isTruncated: isTruncated)
            return Match(language: .php, outsideText: markup?.outsideText ?? page)
        }
        return startsWithMarkup ? markupMatch(text, isTruncated: isTruncated) : nil
    }

    /// Whether an element, a doctype or an XML declaration starts at the margin of a text that
    /// does not start with markup.
    static func hasElementLine(_ code: String) -> Bool {
        SnippetFilter.matches(elementLine, code)
    }

    private static func markupMatch(_ text: String, isTruncated: Bool) -> Match? {
        guard text.first(where: { !$0.isWhitespace }) == "<" else { return nil }
        // HTML leaves tags open and has void ones, so the two read the same tags differently.
        let html = MarkupScan(text, syntax: .html, isTruncated: isTruncated)
        if HTMLTags.prove(html) { return Match(language: .html, outsideText: html.outsideText) }
        let xml = MarkupScan(text, syntax: .xml, isTruncated: isTruncated)
        return xml.isWellFormed ? Match(language: .xml, outsideText: xml.outsideText) : nil
    }

    private static func removingPHPBlocks(from text: String) -> String {
        var result = ""
        var rest = text[...]
        while let start = rest.range(of: "<?"), !rest[start.upperBound...].hasPrefix("xml") {
            result += rest[..<start.lowerBound]
            guard let end = rest[start.upperBound...].range(of: "?>") else { return result }
            rest = rest[end.upperBound...]
        }
        return result + rest
    }

    /// Whether the PHP tag belongs to a code block of a Markdown document.
    private static func isInsideFence(_ lines: [String]) -> Bool {
        lines.prefix { !$0.contains("<?php") && !$0.contains("<?=") }.contains { line in
            let content = line.drop(while: \.isWhitespace)
            return content.hasPrefix("```") || content.hasPrefix("~~~")
        }
    }
}

private enum HTMLTags {
    static let void: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source",
        "track", "wbr",
    ]
    /// Elements whose content is code of another language, not markup.
    static let raw: Set<String> = ["script", "style"]
    static let known: Set<String> = void.union(ambiguous).union([
        "a", "abbr", "article", "aside", "audio", "b", "bdi", "bdo", "blockquote", "body", "button",
        "canvas", "caption", "cite", "colgroup", "datalist", "dd", "del", "details", "dfn",
        "dialog", "div", "dl", "dt", "em", "fieldset", "figcaption", "figure", "footer", "h1",
        "h2", "h3", "h4", "h5", "h6", "head", "header", "hgroup", "html", "i", "iframe", "ins",
        "kbd", "legend", "li", "main", "mark", "meter", "nav", "noscript", "ol", "optgroup", "p",
        "picture", "pre", "progress", "q", "rp", "rt", "ruby", "s", "samp", "script", "search",
        "select", "slot", "small", "span", "strong", "sub", "sup", "tbody", "td", "template",
        "textarea", "tfoot", "th", "thead", "tr", "u", "ul", "var",
    ])
    /// Names that are just as common in XML formats. They count only among other HTML tags.
    private static let ambiguous: Set<String> = [
        "address", "code", "data", "form", "label", "link", "map", "menu", "object", "option",
        "output", "param", "section", "source", "style", "summary", "svg", "table", "time", "title",
        "video",
    ]

    /// Whether the text has an HTML doctype, or its outermost tag is an HTML tag that is really
    /// used as one: closed, void or followed by more HTML.
    static func prove(_ scan: MarkupScan) -> Bool {
        if scan.hasHTMLDoctype { return true }
        guard let root = scan.openedNames.first, known.contains(root) else { return false }
        if root == "html" { return true }
        let isKnown = { (name: String) in known.contains(name) || name.contains("-") }
        if scan.hasXMLDeclaration { return false }
        if ambiguous.contains(root), !scan.openedNames.allSatisfy(isKnown) { return false }
        return void.contains(root) || scan.closesRoot
            || scan.openedNames.dropFirst().contains(where: isKnown)
    }
}

/// One linear pass over the tags of a text. It only notes what the rules above ask for.
struct MarkupScan {
    enum Syntax {
        /// Names ignore case, void tags need no end and open tags end with their parent.
        case html
        /// Every tag has to be closed in order.
        case xml
    }

    private(set) var openedNames: [String] = []
    private(set) var closesRoot = false
    private(set) var hasXMLDeclaration = false
    private(set) var hasHTMLDoctype = false
    /// Every tag is closed in order and attributes are quoted, apart from the text outside.
    private(set) var isWellFormed = false
    /// The lines, or ends of lines, that follow no open tag. When a tag is never closed, the
    /// text below it counts as outside too, because nothing shows where the element ends.
    var outsideText: String { String(decoding: outside, as: UTF8.self) }

    private let syntax: Syntax
    private let bytes: [UInt8]
    private var position = 0
    private var outside: [UInt8] = []
    private var openTags: [(name: String, start: Int)] = []
    /// How often each name is in `openTags`, so that a stray end tag costs no search.
    private var openCounts: [String: Int] = [:]
    /// The contents of `script` and `style`.
    private var rawRanges: [Range<Int>] = []
    private var hasClosedElement = false
    private var hasError = false
    private var wasCutOff = false

    private enum Tag {
        case opening(String)
        case selfClosing(String)
        case closing(String)
    }

    init(_ text: String, syntax: Syntax, isTruncated: Bool) {
        self.syntax = syntax
        bytes = Array(text.utf8)
        hasXMLDeclaration = starts(with: "<?xml")
        scan()
        let isComplete = isTruncated || (openTags.isEmpty && !wasCutOff)
        isWellFormed = hasClosedElement && !hasError && isComplete
        if syntax == .html, !isTruncated { noteTextBelowUnclosedTag() }
    }

    private mutating func scan() {
        while position < bytes.count {
            guard bytes[position] == UInt8(ascii: "<") else {
                if openTags.isEmpty, !isSpace(bytes[position]) {
                    noteOutsideLine()
                } else {
                    if openTags.isEmpty, bytes[position] == UInt8(ascii: "\n") {
                        outside.append(bytes[position])
                    }
                    position += 1
                }
                continue
            }
            let start = position
            if starts(with: "<!--") {
                skip(past: "-->")
            } else if starts(with: "<![CDATA[") {
                skip(past: "]]>")
            } else if starts(with: "<?") {
                skip(past: "?>")
            } else if starts(with: "<!") {
                skip(past: ">")
                noteDeclaration(bytes[start..<min(position, start + 20)])
            } else if let tag = readTag() {
                note(tag, start: start)
            } else {
                hasError = true
                if openTags.isEmpty {
                    position = start
                    noteOutsideLine()
                }
            }
        }
    }

    /// Takes the rest of the line as it is: a `<` in there is an operator or inline markup.
    private mutating func noteOutsideLine() {
        while let byte = current {
            outside.append(byte)
            position += 1
            if byte == UInt8(ascii: "\n") { return }
        }
    }

    private mutating func noteDeclaration(_ start: ArraySlice<UInt8>) {
        let words = String(decoding: start, as: UTF8.self).lowercased()
            .split { $0.isWhitespace || $0 == ">" }
        if words.prefix(2) == ["<!doctype", "html"] { hasHTMLDoctype = true }
    }

    private mutating func noteTextBelowUnclosedTag() {
        guard let first = openTags.first else { return }
        var content = bytes
        for range in rawRanges {
            for index in range where content[index] != UInt8(ascii: "\n") {
                content[index] = UInt8(ascii: " ")
            }
        }
        for line in content[first.start...].split(separator: UInt8(ascii: "\n")) {
            guard let start = line.first(where: { !isSpace($0) }), start != UInt8(ascii: "<") else {
                continue
            }
            outside.append(UInt8(ascii: "\n"))
            outside.append(contentsOf: line)
        }
    }

    private mutating func note(_ tag: Tag, start: Int) {
        switch tag {
        case .opening(let name):
            openedNames.append(name)
            if syntax == .html, HTMLTags.void.contains(name) { return }
            openTags.append((name, start))
            openCounts[name, default: 0] += 1
            if syntax == .html, HTMLTags.raw.contains(name) { skipRawContent(of: name) }
        case .selfClosing(let name):
            openedNames.append(name)
            hasClosedElement = true
            if openedNames.count == 1 { closesRoot = true }
        case .closing(let name):
            if name == openedNames.first { closesRoot = true }
            guard openCounts[name, default: 0] > 0 else {
                hasError = true
                return
            }
            hasClosedElement = true
            while let last = openTags.popLast() {
                openCounts[last.name, default: 1] -= 1
                if last.name == name { break }
                hasError = true
            }
        }
    }

    /// Moves to the end tag of a `script` or `style`, or to the end of the text.
    private mutating func skipRawContent(of name: String) {
        let start = position
        let end = Array("</\(name)".utf8)
        while position < bytes.count {
            if bytes[position] == UInt8(ascii: "<"),
                bytes[position...].prefix(end.count).map(lowercased).elementsEqual(end)
            {
                break
            }
            position += 1
        }
        rawRanges.append(start..<position)
    }

    /// Reads the tag at the current position and always moves on, so the pass stays linear.
    private mutating func readTag() -> Tag? {
        position += 1
        let isClosing = current == UInt8(ascii: "/")
        if isClosing { position += 1 }
        guard let start = current, isNameStart(start) else { return nil }
        let name = syntax == .html ? readName().lowercased() : readName()
        guard let next = current else {
            wasCutOff = true
            return nil
        }
        guard isSpace(next) || next == UInt8(ascii: ">") || next == UInt8(ascii: "/") else {
            return nil
        }
        while let byte = current {
            if byte == UInt8(ascii: ">") {
                position += 1
                return isClosing ? .closing(name) : .opening(name)
            }
            if byte == UInt8(ascii: "/") {
                position += 1
                guard current == UInt8(ascii: ">"), !isClosing else { return nil }
                position += 1
                return .selfClosing(name)
            }
            if isSpace(byte) {
                position += 1
                continue
            }
            guard readAttribute() else { return nil }
        }
        wasCutOff = true
        return nil
    }

    /// Reads `name="value"`. HTML also allows a bare name or an unquoted value; those are read
    /// but are no well-formed XML. False when there is no attribute here.
    private mutating func readAttribute() -> Bool {
        guard let start = current, isNameStart(start) || start == UInt8(ascii: "@") else {
            return false
        }
        position += 1
        _ = readName()
        skipSpace()
        guard current == UInt8(ascii: "=") else {
            hasError = true
            return true
        }
        position += 1
        skipSpace()
        guard let quote = current else { return true }
        guard quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") else {
            hasError = true
            while let byte = current, !isSpace(byte), byte != UInt8(ascii: ">"),
                byte != UInt8(ascii: "<")
            {
                position += 1
            }
            return true
        }
        position += 1
        while let byte = current, byte != quote { position += 1 }
        position += 1
        return true
    }

    private var current: UInt8? { position < bytes.count ? bytes[position] : nil }

    private mutating func readName() -> String {
        let start = position
        while let byte = current, isNamePart(byte) { position += 1 }
        return String(decoding: bytes[start..<position], as: UTF8.self)
    }

    private mutating func skipSpace() {
        while let byte = current, isSpace(byte) { position += 1 }
    }

    private mutating func skip(past end: StaticString) {
        while position < bytes.count {
            if bytes[position] == end.utf8Start[0], starts(with: end) {
                position += end.utf8CodeUnitCount
                return
            }
            position += 1
        }
        wasCutOff = true
    }

    private func starts(with prefix: StaticString) -> Bool {
        let count = prefix.utf8CodeUnitCount
        guard position + count <= bytes.count else { return false }
        for offset in 0..<count where bytes[position + offset] != prefix.utf8Start[offset] {
            return false
        }
        return true
    }

    private func lowercased(_ byte: UInt8) -> UInt8 {
        (0x41...0x5A).contains(byte) ? byte + 0x20 : byte
    }

    private func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09...0x0D).contains(byte) }

    private func isNameStart(_ byte: UInt8) -> Bool {
        (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) || byte >= 0x80
            || byte == UInt8(ascii: "_") || byte == UInt8(ascii: ":")
    }

    private func isNamePart(_ byte: UInt8) -> Bool {
        isNameStart(byte) || (0x30...0x39).contains(byte) || byte == UInt8(ascii: "-")
            || byte == UInt8(ascii: ".")
    }
}
