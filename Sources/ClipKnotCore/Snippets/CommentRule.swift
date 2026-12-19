import Foundation

/// Finds the comments and strings of a program, whose text may hold a task list, a table or a
/// fenced block. Fenced blocks outside them stay as they are: they belong to a Markdown document.
enum CommentRule {
    private static let blocks = [("/*", "*/"), ("<#", "#>"), ("=begin", "=end")]
    /// `text = <<~MD` in Ruby and `<<<MD` in PHP.
    private static let heredoc = SnippetFilter.regex(#"<<[<~-]?["']?([A-Z_]\w*+)["']?"#)
    /// A template string that starts at the end of its line.
    private static let template = SnippetFilter.regex(#"[=(,:+]\h*`$"#)

    /// The lines without block comments.
    static func removingComments(from lines: [String], isTruncated: Bool) -> [String] {
        var result: [String] = []
        var fence = Fence()
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            let content = line.drop(while: \.isWhitespace)
            guard !fence.contains(content),
                let block = blocks.first(where: { content.hasPrefix($0.0) })
            else {
                result.append(line)
                continue
            }
            let first = content.dropFirst(block.0.count)
            if let end = first.range(of: block.1) {
                append(first[end.upperBound...], to: &result)
            } else if let last = lines[index...].firstIndex(where: { $0.contains(block.1) }) {
                if let end = lines[last].range(of: block.1) {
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

    /// The lines without the text of strings that span several of them.
    static func removingStrings(from lines: [String]) -> [String] {
        var result: [String] = []
        var fence = Fence()
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            let content = line.drop(while: \.isWhitespace)
            guard !fence.contains(content) else {
                result.append(line)
                continue
            }
            if let quotes = ["\"\"\"", "'''"].first(where: content.contains) {
                if !content.hasPrefix(quotes) { result.append(line) }
                let isOpen = content.components(separatedBy: quotes).count.isMultiple(of: 2)
                guard isOpen else { continue }
                // Without an end the copy stops inside the string.
                guard let end = lines[index...].firstIndex(where: { $0.contains(quotes) })
                else { return result }
                index = end + 1
                continue
            }
            result.append(line)
            if let end = endOfString(openedBy: line, in: lines[index...]) { index = end + 1 }
        }
        return result
    }

    private static func endOfString(openedBy line: String, in rest: ArraySlice<String>) -> Int? {
        if SnippetFilter.matches(template, line) { return rest.firstIndex { $0.contains("`") } }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = heredoc.firstMatch(in: line, range: range),
            let name = Range(match.range(at: 1), in: line)
        else { return nil }
        return rest.firstIndex { $0.drop(while: \.isWhitespace).hasPrefix(line[name]) }
    }

    private static func append(_ rest: Substring, to lines: inout [String]) {
        if rest.contains(where: { !$0.isWhitespace }) { lines.append(String(rest)) }
    }

    /// Follows the fenced blocks of a document line by line.
    private struct Fence {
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
}
