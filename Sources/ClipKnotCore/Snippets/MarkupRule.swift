import Foundation

/// Tells PHP pages, HTML and XML apart in a text that starts with markup.
enum MarkupRule {
    private static let phpTagLine = SnippetFilter.regex(
        #"(?m)^\h*+<\?php(?:$|\h[^\n]{0,300}[;$({:])"#)
    private static let htmlDoctype = SnippetFilter.regex(#"(?i)^\s*+<!doctype\h+html\b"#)

    static func language(of lines: [String], isTruncated: Bool) -> SnippetLanguage? {
        let text = lines.joined(separator: "\n")
        let startsWithMarkup = text.first { !$0.isWhitespace } == "<"
        if SnippetFilter.matches(phpTagLine, text) { return isInsideFence(lines) ? nil : .php }
        guard startsWithMarkup else { return nil }
        if text.contains("<?php") { return .php }
        if SnippetFilter.matches(htmlDoctype, text) { return .html }
        let scan = MarkupScan(text, isTruncated: isTruncated)
        if HTMLTags.prove(scan) { return .html }
        return scan.isWellFormed ? .xml : nil
    }

    /// Whether the PHP tag belongs to a code block of a Markdown document.
    private static func isInsideFence(_ lines: [String]) -> Bool {
        lines.prefix { !$0.contains("<?php") }.contains { line in
            let content = line.drop(while: \.isWhitespace)
            return content.hasPrefix("```") || content.hasPrefix("~~~")
        }
    }
}

private enum HTMLTags {
    private static let void: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source",
        "track", "wbr",
    ]
    private static let known: Set<String> = void.union(ambiguous).union([
        "a", "abbr", "article", "aside", "audio", "b", "bdi", "bdo", "blockquote", "body", "button",
        "canvas", "caption", "cite", "colgroup", "datalist", "dd", "del", "details", "dfn",
        "dialog", "div", "dl", "dt", "em", "fieldset", "figcaption", "figure", "footer", "h1",
        "h2", "h3", "h4", "h5", "h6", "head", "header", "hgroup", "html", "i", "iframe", "ins",
        "kbd", "legend", "li", "main", "mark", "meter", "nav", "noscript", "ol", "optgroup", "p",
        "picture", "pre", "progress", "q", "rp", "rt", "ruby", "s", "samp", "script", "search",
        "select", "slot", "small", "span", "strong", "sub", "sup", "svg", "tbody", "td", "template",
        "textarea", "tfoot", "th", "thead", "tr", "u", "ul", "var",
    ])
    /// Names that are just as common in XML formats. They count only among other HTML tags.
    private static let ambiguous: Set<String> = [
        "address", "code", "data", "form", "label", "link", "map", "menu", "object", "option",
        "output", "param", "section", "source", "style", "summary", "table", "time", "title",
        "video",
    ]

    /// Whether the outermost tag is an HTML tag that is really used as one: closed, void or
    /// followed by more HTML.
    static func prove(_ scan: MarkupScan) -> Bool {
        guard let root = scan.openedNames.first?.lowercased(), known.contains(root) else {
            return false
        }
        if root == "html" { return true }
        let names = scan.openedNames.map { $0.lowercased() }
        let isKnown = { (name: String) in known.contains(name) || name.contains("-") }
        if scan.hasXMLDeclaration { return false }
        if ambiguous.contains(root), !names.allSatisfy(isKnown) { return false }
        return void.contains(root) || scan.closesRoot || names.dropFirst().contains(where: isKnown)
    }
}

/// One linear pass over the tags of a text. It only notes what the rules above ask for.
struct MarkupScan {
    private(set) var openedNames: [String] = []
    private(set) var closesRoot = false
    private(set) var hasXMLDeclaration = false
    /// Every tag is closed in order, attributes are quoted and no text stands outside.
    private(set) var isWellFormed = false

    private let bytes: [UInt8]
    private var position = 0
    private var openTags: [String] = []
    private var hasClosedElement = false
    private var hasError = false
    private var wasCutOff = false

    private enum Tag {
        case opening(String)
        case selfClosing(String)
        case closing(String)
    }

    init(_ text: String, isTruncated: Bool) {
        bytes = Array(text.utf8)
        hasXMLDeclaration = starts(with: "<?xml")
        scan()
        let isComplete = isTruncated || (openTags.isEmpty && !wasCutOff)
        isWellFormed = hasClosedElement && !hasError && isComplete
    }

    private mutating func scan() {
        while position < bytes.count {
            guard bytes[position] == UInt8(ascii: "<") else {
                if openTags.isEmpty, !isSpace(bytes[position]) { hasError = true }
                position += 1
                continue
            }
            if starts(with: "<!--") {
                skip(past: "-->")
            } else if starts(with: "<![CDATA[") {
                skip(past: "]]>")
            } else if starts(with: "<?") {
                skip(past: "?>")
            } else if starts(with: "<!") {
                skip(past: ">")
            } else if let tag = readTag() {
                note(tag)
            } else {
                hasError = true
            }
        }
    }

    private mutating func note(_ tag: Tag) {
        switch tag {
        case .opening(let name):
            openedNames.append(name)
            openTags.append(name)
        case .selfClosing(let name):
            openedNames.append(name)
            hasClosedElement = true
            if openedNames.count == 1 { closesRoot = true }
        case .closing(let name):
            if name == openedNames.first { closesRoot = true }
            if openTags.last == name {
                openTags.removeLast()
                hasClosedElement = true
            } else {
                hasError = true
            }
        }
    }

    /// Reads the tag at the current position and always moves on, so the pass stays linear.
    private mutating func readTag() -> Tag? {
        position += 1
        let isClosing = current == UInt8(ascii: "/")
        if isClosing { position += 1 }
        guard let start = current, isNameStart(start) else { return nil }
        let name = readName()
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

    private mutating func skip(past end: String) {
        while position < bytes.count {
            if starts(with: end) {
                position += end.utf8.count
                return
            }
            position += 1
        }
        wasCutOff = true
    }

    private func starts(with prefix: String) -> Bool {
        bytes[position...].starts(with: prefix.utf8)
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
