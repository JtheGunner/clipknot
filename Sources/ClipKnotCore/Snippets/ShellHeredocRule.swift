import Foundation

/// Shell heredocs, whose body is another file: `cat > app.py <<EOF`. Ruby, PHP and HCL have
/// heredocs too. There the text belongs to the code, so only a line that is a shell command counts.
enum ShellHeredocRule {
    private static let opener = SnippetFilter.regex(
        #"(?<!<)<<-?\h*+(?:\\?([A-Za-z_]\w*+)|"([A-Za-z_][\w -]{0,60})"|'([A-Za-z_][\w -]{0,60})')"#
    )
    /// A program that reads its input, at a place where a command starts.
    private static let knownCommand = SnippetFilter.regex(
        #"(?:^|[|;&(`{]|\b(?:then|do|else|exec|env|time|command)\h)\h*+(?:[A-Za-z_]\w*+=\S*+\h++)*+(?:sudo\h++(?:-\w++\h++(?:\w++\h++)??){0,4})?(?:[\w./~-]*/)?(?:cat|tee|sudo|ssh|bash|sh|zsh|fish|dash|python[\d.]*|ruby|node|php|perl|psql|mysql|mariadb|sqlite3|sqlplus|mongosh|redis-cli|docker|podman|kubectl|oc|helm|curl|mail|sendmail|nc|sftp|ftp|patch|git|gh|at|crontab|bc|jq|yq|awk|sed|grep|tr|sort|base64|openssl|gpg|read|while|envsubst|osascript|pwsh|swift|deno|bun)(?=\h|$)"#
    )
    /// An option or a file the output goes to.
    private static let commandLine = SnippetFilter.regex(
        #"^\h*+[\w./~-]++(?:\h[^\n=(,]*)?\h(?:--?[A-Za-z]|\d?>{1,2}\h*+[\w./~$"'-])"#)
    private static let blockOrPath = SnippetFilter.regex(
        #"^\h*+(?:$|(?:done|fi|\})\h*+$|[.~]{0,2}/[\w./-]++(?:\h|$))"#)
    private static let outputBehind = SnippetFilter.regex(
        #"^\h*+(?:\d?>{1,2}\h*+[\w./~$"'&-]|\|\h*+[a-z])"#)

    /// Nothing but plain words, as in `mycli load`. An operator of another language looks the same
    /// (`cout << name`), so here the line that ends the body has to exist.
    private static let plainCommand = SnippetFilter.regex(
        #"^\h*+[a-z][\w./-]*+(?:\h++[\w./-]++)*+\h*+$"#)

    /// The lines without the bodies of shell heredocs; the commands themselves stay.
    static func removingBodies(from lines: [String], isTruncated: Bool) -> [String] {
        var result: [String] = []
        var openFence: String?
        var index = 0
        while index < lines.count {
            let line = lines[index]
            result.append(line)
            index += 1
            let content = line.trimmingCharacters(in: .whitespaces)
            if let fence = openFence {
                // The blocks of a Markdown document are left to its rule.
                if content == fence { openFence = nil }
                continue
            }
            if let fence = ["```", "~~~"].first(where: content.hasPrefix) {
                openFence = fence
                continue
            }
            guard let delimiter = delimiter(in: line) else { continue }
            let end = lines[index...].firstIndex {
                $0.trimmingCharacters(in: .whitespaces) == delimiter.name
            }
            if let end {
                index = end + 1
            } else if delimiter.isCertain, isTruncated || result.count == 1 {
                // The copy or the inspected part ends inside the body.
                return result
            }
        }
        return result
    }

    /// Whether the text is a script with a heredoc at its margin. An indented one may belong to a
    /// block of a YAML file.
    static func hasCommandAtMargin(_ lines: [String]) -> Bool {
        let ends = Set(lines.map { $0.trimmingCharacters(in: .whitespaces) })
        return lines.contains { line in
            guard line.first?.isWhitespace == false, let end = delimiter(in: line) else {
                return false
            }
            return end.isCertain || ends.contains(end.name)
        }
    }

    /// The word that ends the body when the line is a shell command with a heredoc.
    private static func delimiter(in line: String) -> (name: String, isCertain: Bool)? {
        let shortened = String(line.prefix(SnippetLanguageDetector.maximumLineLength))
        let range = NSRange(shortened.startIndex..., in: shortened)
        guard shortened.contains("<<"),
            let match = opener.firstMatch(in: shortened, range: range),
            let whole = Range(match.range, in: shortened),
            let name = (1...3).lazy.compactMap({ Range(match.range(at: $0), in: shortened) }).first
        else { return nil }
        let head = String(shortened[..<whole.lowerBound])
        let tail = String(shortened[whole.upperBound...])
        let isShell =
            [knownCommand, commandLine, blockOrPath].contains { SnippetFilter.matches($0, head) }
            || SnippetFilter.matches(outputBehind, tail)
        guard isShell || (tail.isEmpty && SnippetFilter.matches(plainCommand, head)) else {
            return nil
        }
        return (String(shortened[name]), isShell)
    }
}
