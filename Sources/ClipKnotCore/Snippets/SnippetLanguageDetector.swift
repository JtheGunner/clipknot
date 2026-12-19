import Foundation

/// Suggests the language of a text the user is about to keep as a snippet. It knows every
/// language of `SnippetLanguage` and answers `nil` when the text proves none of them. It only
/// preselects a language: what is captured automatically is decided by `SnippetFilter` alone.
/// Strict, pure and deterministic, with the size limits of the filter.
public enum SnippetLanguageDetector {
    /// Each line is cut to this length, which bounds every per-line rule.
    static let maximumLineLength = 500

    /// Kinds that are something else than code. Their parts must not be read as a language.
    private static let rejectedKinds: Set<ContentKind> = [
        .url, .email, .path, .number, .color, .phone, .stacktrace, .secret,
    ]

    /// Languages that contain their base language: a feature only they have outweighs the
    /// features they share with it.
    private static let specialisations: [(specific: SnippetLanguage, base: SnippetLanguage)] = [
        (.cpp, .c), (.scss, .css), (.typescript, .javascript), (.toml, .ini),
    ]

    /// The language to preselect: the detected one, or plain text when none is certain.
    public static func suggestion(for text: String) -> SnippetLanguage {
        detect(text) ?? .plaintext
    }

    /// The language the text proves, or `nil` when no language or several unrelated ones match.
    public static func detect(_ text: String) -> SnippetLanguage? {
        guard text.utf8.count <= SnippetFilter.Threshold.maximumBytes else { return nil }
        if let language = SnippetFilter.evaluate(text) { return language }
        let kind = ContentClassifier.classify(text)
        if kind == .json { return .json }
        guard !rejectedKinds.contains(kind) else { return nil }

        var source = inspectedLines(of: text)
        guard !source.lines.isEmpty else { return nil }
        // Its heredocs hold files of other languages, so it is judged before any of them.
        if isDockerfile(source.lines, isTruncated: source.isTruncated) { return .dockerfile }
        source.lines = ShellHeredocRule.removingBodies(
            from: source.lines, isTruncated: source.isTruncated)
        // Markup and PHP pages carry other languages inside, so only the text around them counts.
        if let markup = MarkupRule.match(source.lines, isTruncated: source.isTruncated) {
            return language(of: markup, isTruncated: source.isTruncated)
        }
        let found = findings(in: source.lines, isTruncated: source.isTruncated)
        return found.isMixed ? nil : onlyLanguage(of: found.languages)
    }

    private static func isDockerfile(_ lines: [String], isTruncated: Bool) -> Bool {
        let shortened = lines.map { String($0.prefix(maximumLineLength)) }
        let code = removingComments(from: shortened)
        if case .whole = DockerfileRule.evaluate(code, isTruncated: isTruncated) { return true }
        return false
    }

    /// The language of a text with markup. Another language outside the markup contradicts it,
    /// except Markdown, which may contain elements.
    private static func language(
        of markup: MarkupRule.Match, isTruncated: Bool
    ) -> SnippetLanguage? {
        let lines = inspectedLines(of: markup.outsideText).lines
        guard !lines.isEmpty else { return markup.language }
        var outside = findings(in: lines, isTruncated: isTruncated)
        let text = lines.joined(separator: "\n")
        if let language = SnippetFilter.evaluate(text) { outside.languages.insert(language) }
        if ContentClassifier.classify(text) == .json { outside.languages.insert(.json) }
        if markup.language == .php {
            // A PHP page may print scripts and styles without a tag around them.
            outside.languages.subtract([.css, .scss, .javascript, .typescript])
        } else if outside.languages == [.markdown], !outside.isMixed {
            return .markdown
        }
        guard outside.languages.isEmpty, !outside.isMixed, !outside.hasUnknownLanguage else {
            return nil
        }
        switch markup.language {
        case .html: return MarkdownRule.hasAnyFeature(lines) ? nil : .html
        // Nothing may stand outside the elements of an XML document.
        case .xml: return nil
        default: return markup.language
        }
    }

    private struct Findings {
        var languages: Set<SnippetLanguage>
        /// A Dockerfile or a configuration file is followed by something else.
        let isMixed: Bool
        let hasUnknownLanguage: Bool
    }

    /// Every language with a feature in the lines.
    private static func findings(in lines: [String], isTruncated: Bool) -> Findings {
        let shortened = lines.map { String($0.prefix(maximumLineLength)) }
        let visible = CommentRule.removingComments(from: shortened, isTruncated: isTruncated)
        let code = removingComments(
            from: MarkdownRule.evaluate(visible, isTruncated: isTruncated).linesOutsideFences)
        let text = code.joined(separator: "\n")
        var languages: Set<SnippetLanguage> = []
        var isMixed = false
        for result in [
            ConfigurationRule.evaluate(code, isTruncated: isTruncated),
            DockerfileRule.evaluate(code, isTruncated: isTruncated),
        ] {
            switch result {
            case .none: break
            case .whole(let language): languages.insert(language)
            case .part: isMixed = true
            }
        }
        if !ProseRule.isMostlyProse(code) {
            languages.formUnion(SnippetLanguageSigns.languages(in: text))
        }
        let document = CommentRule.removingDocumentationStrings(
            from: visible, isTruncated: isTruncated)
        // In code a `#` starts a comment, so its words prove no Markdown there.
        let isMarkdown = MarkdownRule.evaluate(
            languages.isEmpty ? document : CommentRule.emptyingHashLines(document),
            isTruncated: isTruncated
        ).isMarkdown
        if isMarkdown {
            // The filter saw the whole text, not what stands between the fenced blocks.
            if let language = SnippetFilter.evaluate(text) { languages.insert(language) }
            languages.insert(.markdown)
        } else if !languages.isEmpty, languages.isDisjoint(with: [.javascript, .typescript]),
            MarkupRule.hasElementLine(text)
        {
            // Scripts write elements as expressions; elsewhere they are a second language.
            languages.insert(.xml)
        }
        return Findings(
            languages: languages, isMixed: isMixed,
            hasUnknownLanguage: SnippetLanguageSigns.hasUnknownLanguage(text))
    }

    /// The one language the candidates agree on. Features of unrelated languages contradict
    /// each other and prove nothing.
    private static func onlyLanguage(of candidates: Set<SnippetLanguage>) -> SnippetLanguage? {
        var remaining = candidates
        for (specific, base) in specialisations where candidates.contains(specific) {
            remaining.remove(base)
        }
        return remaining.count == 1 ? remaining.first : nil
    }

    /// The start of the text without surrounding blank lines and trailing whitespace.
    private static func inspectedLines(of text: String) -> (lines: [String], isTruncated: Bool) {
        var lines: [String] = []
        var isTruncated = false
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = String(rawLine.reversed().drop(while: \.isWhitespace).reversed())
            if lines.isEmpty, trimmed.isEmpty { continue }
            if lines.count == SnippetFilter.Threshold.maximumInspectedLines {
                isTruncated = true
                break
            }
            lines.append(trimmed)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return (lines, isTruncated)
    }

    /// Drops comments that start a line, whose words must not count as code. `#` needs a space
    /// behind it, because `#include`, `#[derive]` and `#!` are code.
    private static func removingComments(from lines: [String]) -> [String] {
        var result: [String] = []
        var isInsideBlock = false
        for line in lines {
            let content = line.drop(while: \.isWhitespace)
            if isInsideBlock || content.hasPrefix("/*") {
                guard let end = content.range(of: "*/") else {
                    isInsideBlock = true
                    continue
                }
                isInsideBlock = false
                result.append(String(content[end.upperBound...]))
                continue
            }
            if content.hasPrefix("//") || content.hasPrefix("# ") || content == "#" { continue }
            result.append(line)
        }
        return result
    }
}

/// What a rule that judges every line of a text found.
enum LineRuleResult {
    case none
    /// Every line belongs to the language.
    case whole(SnippetLanguage)
    /// The text starts like the language, but other lines follow.
    case part
}

/// Documents with a fenced block, a table or a task list, or with several lighter features.
enum MarkdownRule {
    struct Result {
        let isMarkdown: Bool
        /// Fenced blocks hold code of other languages and say nothing about the document.
        let linesOutsideFences: [String]
    }

    private static let labelledFence = SnippetFilter.regex(#"^(?:`{3}|~{3})\{?[A-Za-z][^`]*$"#)
    private static let keyLine = SnippetFilter.regex(#"^[A-Za-z_][\w-]*+:(?:\h|$)"#)
    private static let tableSeparator = SnippetFilter.regex(
        #"^\h*\|?\h*:?-{3,}+:?\h*(?:\|\h*:?-{3,}+:?\h*)++\|?$"#)
    private static let taskItem = SnippetFilter.regex(#"^\h*+[-*+]\h+\[[ xX]\]\h+\S"#)
    private static let mainHeading = SnippetFilter.regex(#"^#\h+\S"#)
    private static let subheading = SnippetFilter.regex(#"^#{2,6}\h+\S"#)
    private static let listItem = SnippetFilter.regex(#"^\h*+(?:[-*+]|\d{1,3}\.)\h+\S"#)
    private static let bold = SnippetFilter.regex(
        #"(?:^|[\h(])\*\*[^\s*][^*\n]{0,200}+\*\*(?:$|[\h.,:;!?)])"#)
    private static let link = SnippetFilter.regex(
        #"\[[^\[\]\n]{1,200}+\]\((?:https?://|mailto:|[./#]|[\w-]+[./])[^\s()]{0,300}+\)"#)

    static func evaluate(_ lines: [String], isTruncated: Bool) -> Result {
        var outside: [String] = []
        var hasFencedBlock = false
        var openFence: String?
        for line in lines {
            let content = line.trimmingCharacters(in: .whitespaces)
            if SnippetFilter.matches(labelledFence, content) {
                // Only Markdown names a language here, even when the copy ends inside the block.
                hasFencedBlock = true
                openFence = String(content.prefix(3))
            } else if let fence = openFence {
                guard content == fence else { continue }
                hasFencedBlock = true
                openFence = nil
            } else if content == "```" || content == "~~~" {
                openFence = content
            } else {
                outside.append(line)
            }
        }
        if openFence != nil, !hasFencedBlock {
            // A bare fence nobody closes is no block, unless its end was cut off.
            guard isTruncated else { return Result(isMarkdown: false, linesOutsideFences: lines) }
            hasFencedBlock = true
        }
        return Result(
            isMarkdown: hasFencedBlock || isDocument(outside), linesOutsideFences: outside)
    }

    /// Whether a line has a feature that alone proves no document.
    static func hasAnyFeature(_ lines: [String]) -> Bool {
        [mainHeading, subheading, listItem, bold, link].contains { contains($0, lines) }
    }

    private static func isDocument(_ lines: [String]) -> Bool {
        let hasTable = zip(lines, lines.dropFirst()).contains { header, separator in
            header.contains("|") && SnippetFilter.matches(tableSeparator, separator)
        }
        if hasTable || contains(taskItem, lines) { return true }
        let hasHeading = contains(subheading, lines) || startsWithTitle(lines)
        let hasLink = contains(link, lines)
        // A list or bold words alone are common in plain notes and chat messages.
        guard hasHeading || hasLink else { return false }
        let features = [hasHeading, hasLink, contains(listItem, lines), contains(bold, lines)]
        return features.filter { $0 }.count >= 2
    }

    /// `# Title` is also a comment in many languages. A title stands alone above a blank line, and
    /// no `key:` follows, which would make the list items below those of a YAML file.
    private static func startsWithTitle(_ lines: [String]) -> Bool {
        guard lines.count >= 2, !contains(keyLine, lines) else { return false }
        return SnippetFilter.matches(mainHeading, lines[0]) && lines[1].isEmpty
    }

    private static func contains(_ regex: NSRegularExpression, _ lines: [String]) -> Bool {
        lines.contains { SnippetFilter.matches(regex, $0) }
    }
}

/// INI and TOML: every line is a section header or an assignment.
enum ConfigurationRule {
    private static let section = SnippetFilter.regex(
        #"^\h*+\[[^\[\]=]{1,100}+\](?:\h+[#;].*)?$"#)
    private static let tableArray = SnippetFilter.regex(#"^\h*+\[\[[\w."' -]{1,100}+\]\]$"#)
    private static let assignment = SnippetFilter.regex(
        #"^\h*+["'\w][\w.\-/\\:@"'*%\[\]]{0,100}+\h*+=\h*+(.*)$"#)
    private static let tomlArray = SnippetFilter.regex(
        #"^\[\h*(?:$|["'\[{\]#]|-?\d|true\b|false\b)"#)
    private static let tomlInlineTable = SnippetFilter.regex(#"^\{\h*(?:\}|["'\w.-]+\h*=)"#)

    static func evaluate(_ lines: [String], isTruncated: Bool) -> LineRuleResult {
        var hasSection = false
        var hasAssignment = false
        var hasTOMLFeature = false
        var startsWithSection = false
        /// What has to start or end a later line to close a value that spans several lines.
        var openValueEnd: String?
        for line in lines {
            let content = line.trimmingCharacters(in: .whitespaces)
            if let end = openValueEnd {
                if content.hasPrefix(end) || (end != "]" && content.hasSuffix(end)) {
                    openValueEnd = nil
                }
                continue
            }
            if content.isEmpty || content.hasPrefix("#") || content.hasPrefix(";") { continue }
            if SnippetFilter.matches(tableArray, line) {
                hasSection = true
                hasTOMLFeature = true
            } else if SnippetFilter.matches(section, line) {
                if !hasAssignment { startsWithSection = true }
                hasSection = true
            } else if let value = assignedValue(in: line) {
                hasAssignment = true
                if let quotes = ["\"\"\"", "'''"].first(where: value.hasPrefix) {
                    hasTOMLFeature = true
                    if !value.dropFirst(3).contains(quotes) { openValueEnd = quotes }
                } else if SnippetFilter.matches(tomlArray, value) {
                    hasTOMLFeature = true
                    if !value.contains("]") { openValueEnd = "]" }
                } else if SnippetFilter.matches(tomlInlineTable, value) {
                    hasTOMLFeature = true
                }
            } else if !(hasAssignment && line.first?.isWhitespace == true) {
                // Only an indented line, which continues the value above it, may be free text.
                return startsWithSection && hasAssignment ? .part : .none
            }
        }
        guard hasSection, hasAssignment, openValueEnd == nil || isTruncated else { return .none }
        return .whole(hasTOMLFeature ? .toml : .ini)
    }

    private static func assignedValue(in line: String) -> String? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = assignment.firstMatch(in: line, range: range),
            let value = Range(match.range(at: 1), in: line)
        else { return nil }
        return String(line[value])
    }
}

/// A `FROM` that names an image, as the first instruction, and nothing but instructions below.
enum DockerfileRule {
    private static let from = SnippetFilter.regex(
        #"^FROM\h+(?:--platform=\S+\h+)?[a-z$][\w./:@${}-]*+(?:\h+(?:AS|as)\h+[\w.-]+)?$"#)
    /// A tag, a digest, a variable or a stage name; a bare word could be a table in SQL.
    private static let explicitImage = SnippetFilter.regex(#"[:@$]|\h(?:AS|as)\h|\hscratch$"#)
    private static let instruction = SnippetFilter.regex(
        #"^\h*+(?:RUN|CMD|COPY|ADD|ENTRYPOINT|WORKDIR|ENV|EXPOSE|LABEL|VOLUME|HEALTHCHECK|USER|SHELL|STOPSIGNAL|ONBUILD|MAINTAINER|ARG|FROM)\h+\S"#
    )
    private static let heredoc = SnippetFilter.regex(#"(?<!<)<<-?["']?(\w+)"#)

    static func evaluate(_ lines: [String], isTruncated: Bool) -> LineRuleResult {
        let content = lines.filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .drop { $0.hasPrefix("ARG ") }
        guard let first = content.first, SnippetFilter.matches(from, first) else { return .none }
        let others = content.dropFirst()
        let namesImage = SnippetFilter.matches(explicitImage, first)
        guard hasOnlyInstructions(others, isTruncated: isTruncated) else {
            return namesImage ? .part : .none
        }
        return namesImage || !others.isEmpty ? .whole(.dockerfile) : .none
    }

    private static func hasOnlyInstructions(
        _ lines: ArraySlice<String>, isTruncated: Bool
    ) -> Bool {
        var isContinued = false
        var heredocEnd: String?
        for line in lines {
            if let end = heredocEnd {
                if line.trimmingCharacters(in: .whitespaces) == end { heredocEnd = nil }
                continue
            }
            guard isContinued || SnippetFilter.matches(instruction, line) else { return false }
            isContinued =
                line.hasSuffix("\\") || line.count >= SnippetLanguageDetector.maximumLineLength
            let range = NSRange(line.startIndex..., in: line)
            if let match = heredoc.firstMatch(in: line, range: range),
                let name = Range(match.range(at: 1), in: line)
            {
                heredocEnd = String(line[name])
            }
        }
        return heredocEnd == nil || isTruncated
    }
}
