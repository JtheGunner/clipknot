import Foundation

/// Tells letters, notes and sentences from code. Punctuation says little, because prose has
/// brackets, quotation marks and slashes too. The words decide: a line is prose when it is made of
/// plain words and has a word or an ending that only sentences have.
enum ProseRule {
    /// Plain words a line needs to be a sentence.
    private static let minimumSentenceWords = 3
    /// The same for an indented line without a typical word or ending, as in the body of code.
    private static let minimumIndentedWords = 5
    /// Plain words a sentence needs for each piece of code it mentions.
    private static let wordsPerCodeToken = 4
    /// Lines like "Step 1: open the file" that make a note without a single sentence.
    private static let minimumPhrases = 2

    private enum Line {
        case sentence
        /// A few words with a capital in front, such as a heading. Several of them are a note.
        case phrase
        /// A name or a few plain words, which count only next to a sentence.
        case fragment
        case code
        /// No words at all: a number, a link, a quotation or a rule.
        case neutral
    }

    /// Whether at least half of the lines that say anything read as prose.
    static func isMostlyProse(_ lines: [String]) -> Bool {
        var sentences = 0
        var phrases = 0
        var fragments = 0
        var code = 0
        for line in removingTextBlocks(from: lines) {
            switch kind(of: line) {
            case .sentence: sentences += 1
            case .phrase: phrases += 1
            case .fragment: fragments += 1
            case .code: code += 1
            case .neutral: break
            }
        }
        return (sentences > 0 || phrases >= minimumPhrases)
            && sentences + phrases + fragments >= code
    }

    // MARK: - Lines

    private static let quotation = SnippetFilter.regex(
        #""[^"\n]*+"|`[^`\n]*+`|(?<![\p{L}\d])'[^'\n]*+'(?![\p{L}\d])"#)
    private static let quotedLine = SnippetFilter.regex(#"^(["'`])[^"'`]*+\1$"#)
    private static let trailingComment = SnippetFilter.regex(#"\h(?://|#|/\*)\h.*$"#)
    private static let emoticon = SnippetFilter.regex(#"\h[:;]-?[|()DPp]$"#)
    private static let listMarker = SnippetFilter.regex(#"^(?:[-*•–>]|\d{1,2}[.)])\h+"#)
    private static let quotationPlaceholder = "\u{FFFC}"

    private static func kind(of line: String) -> Line {
        let isIndented = line.first?.isWhitespace == true
        let text = replacing(emoticon, in: replacing(trailingComment, in: line))
            .trimmingCharacters(in: .whitespaces)
        let unquoted =
            SnippetFilter.matches(quotedLine, text)
            ? text : replacing(quotation, in: text, with: quotationPlaceholder)
        let item = replacing(listMarker, in: unquoted)
        let isListItem = item != unquoted
        guard let last = item.last else { return .neutral }
        if "{([\\".contains(last) || item.hasPrefix("}") { return .code }

        let tokens = item.split(whereSeparator: \.isWhitespace).map(String.init)
        var words: [String] = []
        var codeTokens = 0
        for token in tokens {
            if SnippetFilter.matches(codeToken, token), !SnippetFilter.matches(neutralToken, token)
            {
                codeTokens += 1
            } else if let word = plainWord(in: token) {
                words.append(word)
            }
        }
        guard !words.isEmpty else { return codeTokens > 0 ? .code : .neutral }

        let hasTypicalWord = words.contains(where: isTypical)
        if codeTokens > 0 {
            let isSentence =
                hasTypicalWord && words.count >= codeTokens * wordsPerCodeToken
            return isSentence ? .sentence : .code
        }
        let ending = item.last { !#")]"'»“”’"#.contains($0) } ?? last
        let startsLikeCode = startsLikeCode(tokens[0])
        // `let name: String?` is a declaration, no question.
        let endsLikeSentence =
            ".!?…".contains(ending) && !(startsLikeCode && item.contains(": "))
        if words.count >= minimumSentenceWords, hasTypicalWord || endsLikeSentence {
            return .sentence
        }
        if isListItem { return .sentence }
        if startsLikeCode { return endsLikeSentence && ending != "." ? .sentence : .code }
        if words.contains(where: { isContraction($0) || salutations.contains($0.lowercased()) }) {
            return .sentence
        }
        let isCapitalised = words[0].first?.isUppercase == true
        if words.count >= 2 || (isCapitalised && item.contains(": ")), words.last != "do",
            quotesSentence(text)
        {
            return .sentence
        }
        if ending == ";" { return .code }
        if words.count >= (isIndented ? minimumIndentedWords : minimumSentenceWords) {
            return .sentence
        }
        // Members and arguments of code are short as well, but they are indented.
        guard !isIndented else { return .code }
        if words.count >= 2, "!?".contains(ending) { return .sentence }
        guard isCapitalised else { return .fragment }
        if ",.!?".contains(ending) || (words.count >= 2 && ending == ":") { return .sentence }
        return words.count >= 2 ? .phrase : .fragment
    }

    /// Whether a line with a quotation has a typical word anywhere: `Er sagte: "Das geht nicht."`
    private static func quotesSentence(_ text: String) -> Bool {
        guard SnippetFilter.matches(quotation, text) else { return false }
        return text.split(whereSeparator: \.isWhitespace).contains { token in
            plainWord(in: String(token)).map(isTypical) ?? false
        }
    }

    private static func isTypical(_ word: String) -> Bool {
        isContraction(word) || typicalWords.contains(word.lowercased())
    }

    /// Words such as "don't" or "geht's".
    private static func isContraction(_ word: String) -> Bool {
        word.contains { "'’".contains($0) }
    }

    // MARK: - Words

    /// Endings in brackets belong to the word: "file(s)", "Mitarbeiter(innen)".
    private static let codeToken = SnippetFilter.regex(
        #"[\w\])]\((?!(?:s|es|e|n|en|r|er|in|innen|inn)\))|\w\[|[={}$<>\\|]|;\S|[\p{L}_]:\w|\w:[\p{L}_]|^[!&:]\w|^\*{1,2}\w[^*]*$|\w_|_\w"#
    )
    private static let neutralToken = SnippetFilter.regex(
        #"^(?:[("„«]?https?://\S++|[$€£]\d[\d.,'’-]*+[.,:;!?)]*+|->|<3|[<>]|\d++:\d\S*+|[:;]-?[|()DPp])$"#
    )
    private static let word = SnippetFilter.regex(#"^\p{L}++(?:[-’'/]\p{L}++)*+-?$"#)
    private static let cmdlet = SnippetFilter.regex(#"^[A-Z][a-z]++-[A-Z]\w++$"#)
    private static let punctuation = CharacterSet(charactersIn: ".,:;!?()[]\"'„“”‚‘’«»‹›…–—*_")

    private static func plainWord(in token: String) -> String? {
        let content = replacing(wordEnding, in: token).trimmingCharacters(in: punctuation)
        return SnippetFilter.matches(word, content) ? content : nil
    }

    private static let wordEnding = SnippetFilter.regex(#"(?<=\p{L})\(\p{L}{1,5}\)"#)

    private static func startsLikeCode(_ token: String) -> Bool {
        let content = token.trimmingCharacters(in: punctuation)
        return codeWords.contains(content) || SnippetFilter.matches(cmdlet, content)
    }

    /// Lower-case words that start a line of code without further punctuation.
    private static let codeWords: Set<String> = [
        "abstract", "as", "assert", "async", "await", "begin", "break", "case", "catch", "class",
        "companion", "const", "continue", "data", "def", "default", "defer", "delete", "do",
        "done", "elif", "else", "elsif", "end", "ensure", "enum", "esac", "except", "export",
        "extend", "extends", "extension", "extern", "fi", "final", "finally", "fn", "for", "from",
        "fun", "func", "function", "gem", "global", "go", "goto", "guard", "if", "impl",
        "implements", "import", "include", "inline", "interface", "internal", "lambda", "let",
        "loop", "match", "mod", "module", "mut", "namespace", "new", "nil", "null", "object",
        "open", "override", "package", "pass", "private", "protected", "protocol", "public",
        "pub", "puts", "raise", "readonly", "require", "rescue", "return", "sealed", "static",
        "struct", "super", "suspend", "switch", "template", "then", "throw", "throws", "trait",
        "try", "type", "typedef", "typename", "union", "unless", "unsafe", "unsigned", "until",
        "use", "using", "val", "var", "virtual", "void", "volatile", "when", "where", "while",
        "with", "yield",
    ]

    /// Function words of German and English that are no keyword and rarely a name in code.
    private static let typicalWords: Set<String> = [
        // English
        "the", "you", "your", "we", "our", "they", "their", "he", "she", "his", "her", "please",
        "are", "was", "were", "has", "have", "had", "will", "would", "should", "could", "that",
        "these", "those", "there", "here", "been", "about", "because", "very", "what", "who",
        "why", "how", "again", "everyone", "today", "tomorrow", "yesterday",
        // German
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer",
        "und", "oder", "nicht", "ist", "sind", "war", "waren", "wird", "werden", "wurde", "hat",
        "haben", "kann", "kannst", "können", "muss", "müssen", "soll", "sollen", "bitte", "ich",
        "wir", "ihr", "sie", "mir", "dir", "mich", "dich", "uns", "euch", "mit", "für", "von",
        "vom", "zum", "zur", "auf", "aus", "bei", "beim", "auch", "noch", "nur", "schon", "wie",
        "wenn", "dass", "weil", "aber", "mal", "hier", "heute", "morgen", "gestern", "kein",
        "keine", "mein", "meine", "dein", "deine", "unser", "unsere", "nach", "vor", "über",
        "unter", "gibt", "sehr", "alle", "wieder", "im", "am", "so", "als", "es", "er",
    ]

    /// Greetings and sign-offs, which are too short to be recognised as a sentence.
    private static let salutations: Set<String> = [
        "hi", "hello", "hey", "dear", "thanks", "thank", "thx", "regards", "cheers", "sincerely",
        "bye", "hallo", "hoi", "salut", "servus", "moin", "liebe", "lieber", "guten", "danke",
        "dank", "merci", "gruss", "gruß", "grüsse", "grüße", "tschüss", "lg", "vg", "mfg",
        "please", "bitte",
    ]

    // MARK: - Text blocks

    /// Drops the text of documentation and multi-line strings, which are prose inside code.
    private static func removingTextBlocks(from lines: [String]) -> [String] {
        var result: [String] = []
        var blockEnd: String?
        for line in lines {
            let content = line.drop(while: \.isWhitespace)
            if let end = blockEnd {
                if content.contains(end) { blockEnd = nil }
                continue
            }
            if content.hasPrefix("<#") {
                if !content.contains("#>") { blockEnd = "#>" }
                continue
            }
            if let quotes = ["\"\"\"", "'''"].first(where: content.contains) {
                if content.components(separatedBy: quotes).count.isMultiple(of: 2) {
                    blockEnd = quotes
                }
                if content.hasPrefix(quotes) { continue }
            }
            result.append(line)
        }
        return result
    }

    private static func replacing(
        _ regex: NSRegularExpression, in text: String, with replacement: String = ""
    ) -> String {
        regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: replacement)
    }
}
