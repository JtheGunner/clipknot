import Foundation

/// Finds the block comments of a program, whose text may hold a task list, a table or a fenced
/// block. Fenced blocks outside them stay as they are: they belong to a Markdown document.
enum CommentRule {
    private static let blocks = [("/*", "*/"), ("<#", "#>"), ("=begin", "=end")]

    /// The lines without block comments.
    static func removingComments(from lines: [String], isTruncated: Bool) -> [String] {
        var result: [String] = []
        var fence = FencedBlock()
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

    private static func append(_ rest: Substring, to lines: inout [String]) {
        if rest.contains(where: { !$0.isWhitespace }) { lines.append(String(rest)) }
    }
}
