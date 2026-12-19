import Foundation

/// Finds comments, whose lists, headings and links would otherwise look like Markdown.
enum CommentRule {
    private static let blocks = [("/*", "*/"), ("<#", "#>"), ("=begin", "=end")]
    private static let documentationStrings = [("\"\"\"", "\"\"\""), ("'''", "'''")]

    /// The lines without block comments and `//` lines. Fenced blocks stay as they are, because
    /// the comments in them belong to a Markdown document.
    static func removingComments(from lines: [String], isTruncated: Bool) -> [String] {
        removing(blocks, from: lines, isTruncated: isTruncated) { $0.hasPrefix("//") }
    }

    /// The lines without the strings that document Python code.
    static func removingDocumentationStrings(
        from lines: [String], isTruncated: Bool
    ) -> [String] {
        removing(documentationStrings, from: lines, isTruncated: isTruncated) { _ in false }
    }

    /// `# See [the guide](…)` is a heading or a comment. This leaves only a bare heading of it.
    static func emptyingHashLines(_ lines: [String]) -> [String] {
        lines.map { $0.drop(while: \.isWhitespace).hasPrefix("# ") ? "# …" : $0 }
    }

    private static func removing(
        _ blocks: [(start: String, end: String)], from lines: [String], isTruncated: Bool,
        isCommentLine: (Substring) -> Bool
    ) -> [String] {
        var result: [String] = []
        var openFence: String?
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            let content = line.drop(while: \.isWhitespace)
            if let fence = openFence {
                if content == fence { openFence = nil }
                result.append(line)
                continue
            }
            if let fence = ["```", "~~~"].first(where: content.hasPrefix) {
                openFence = fence
                result.append(line)
                continue
            }
            if isCommentLine(content) { continue }
            guard let block = blocks.first(where: { content.hasPrefix($0.start) }) else {
                result.append(line)
                continue
            }
            let first = content.dropFirst(block.start.count)
            if let end = first.range(of: block.end) {
                append(first[end.upperBound...], to: &result)
            } else if let last = lines[index...].firstIndex(where: { $0.contains(block.end) }) {
                if let end = lines[last].range(of: block.end) {
                    append(lines[last][end.upperBound...], to: &result)
                }
                index = last + 1
            } else if isTruncated || content.hasPrefix("/**") {
                // The copy or the inspected part ends inside the comment.
                return result
            } else {
                // Nothing closes it, so it is no comment.
                result.append(line)
            }
        }
        return result
    }

    private static func append(_ rest: Substring, to lines: inout [String]) {
        if rest.contains(where: { !$0.isWhitespace }) { lines.append(String(rest)) }
    }
}
