import Foundation

/// What a message, a label or code holds that looks like a password but only stands for a value
/// or names a thing: format slots, technical terms, required-field marks and environment
/// variables.
extension SecretDetector {
    /// One value slot with a `$name` of the given shape: `%%`, `%d`, `%1$s`, `%(user)s`,
    /// `%{count}`, `$name`, `${…}`, `{name}`, `{{name}}`, `#{…}` and `\(…)`.
    private static func slot(name: String) -> String {
        #"(?:%%|%\{[A-Za-z0-9_.]{1,64}+\}"#
            + #"|%(?:[0-9]{1,2}\$|\([A-Za-z0-9_.]{1,64}+\))?+[-+#0-9.]{0,8}+(?:l{0,2}+[A-Za-z]|@)"#
            + #"|\$(?:\$?+(?:\{[^{}]{0,128}+\}|"# + name + "))"
            + #"|\{\{?+[A-Za-z0-9_.]{0,64}+\}\}?+|#\{[^{}]{0,128}+\}|\\\([^()]{0,128}+\))"#
    }
    /// A slot on its own may also be any `$name`, `$1` or `$(cmd)`.
    private static let singleSlot =
        "(?:" + slot(name: #"[A-Z_][A-Z0-9_]*+|[a-z_][a-z0-9_]*+"#)
        + #"|\$[0-9]{1,2}|\$\([a-z][a-z0-9_.\-]{0,64}+\))"#
    /// In a chain of slots a `$name` has to be in capitals without digits, as `$open@$sesame`
    /// or `$pass1@$word2` could be a password.
    private static let chainedSlot = slot(name: #"[A-Z_]++(?![a-z0-9])"#)
    private static let wordStart = #"^[(\["'`]*+"#
    private static let wordEnd = #"[.,;:!?)\]}>"'`\\…]*+$"#

    /// A word of a phrase that holds nothing but slots: `%d/%d`, `$A@$B`, `{user}@{host}'s`,
    /// `%d-stellig`. Two `$` names need a separator, as `$ecure$ystem` is a word.
    private static let slotWord = try! NSRegularExpression(
        pattern: wordStart + "(?:" + chainedSlot + #"(?:(?:[@:/.,_=\-]++|(?=[%{]))"#
            + chainedSlot + ")++|" + singleSlot + ")"
            + #"(?:(?<=%d|%[0-9]\$d)-\p{L}++|(?<=\})'s)?+"# + wordEnd)
    /// The opening of a substitution whose arguments follow, `$(hostname -s)`: only with its
    /// closing parenthesis. The arguments are judged as words of their own.
    private static let substitutionStart = try! NSRegularExpression(
        pattern: #"\$\([a-z][a-z0-9_.\-]{0,64}+(?=[ \t][^()\n]{0,128}+\))"#)
    /// Names of standards that hold a digit.
    static let technicalTermName =
        #"(?:OAuth[12](?:\.0)?|2FA|Base64|SHA-?(?:1|256|512)|IPv[46]|S3)"#
    /// Such a name as a word, also in a compound such as `OAuth2-Token`.
    private static let technicalTerm = try! NSRegularExpression(
        pattern: wordStart + technicalTermName + #"(?:-\p{L}++)?+"# + wordEnd)
    /// The label of a required field: `Password*`.
    private static let fieldLabel = try! NSRegularExpression(
        pattern: #"^(?:Password|Passwort|Kennwort|Passphrase)\*:?+$"#)
    /// A number with its unit as a whole value: `%d-stelliger`.
    private static let numberedFormat = try! NSRegularExpression(
        pattern: #"^%(?:[0-9]{1,2}\$)?+d-\p{L}++[.,;:!?]*+$"#)
    /// Placeholders joined as in an address: `{user}@{host}`.
    private static let placeholderChain = try! NSRegularExpression(
        pattern: #"^\{[A-Za-z_]{1,64}+\}(?:[@:/]\{[A-Za-z_]{1,64}+\})++[.,;:!?)]*+$"#)
    /// A word as a sentence writes it: no digit, symbol or capital inside.
    private static let proseWord = try! NSRegularExpression(
        pattern: #"^[(\["']*+\p{L}\p{Ll}*+(?:[\-'’]\p{L}?+\p{Ll}*+)*+[.,;:!?)\]}"'…]*+$"#)
    /// How far on its line the text behind a value is read.
    private static let proseReach = 256
    /// An environment variable in JavaScript, also with TypeScript's `!`.
    private static let environmentAccess = try! NSRegularExpression(
        pattern: #"^(?:process|import\.meta)\.env\.[A-Za-z_][A-Za-z0-9_]*+!?+[,;)\]}]*+$"#)
    /// The name of a configuration variable, `$DATABASE_USER`, also with single digits as in
    /// `$OAUTH2_SECRET`. A password of this shape is not expected; `$SUMMER`, `$SUMMER2024_PW` or
    /// `$Database_User` could be one.
    private static let constantName = try! NSRegularExpression(
        pattern: #"^\$\$?+[A-Z]++[0-9]?+(?:_[A-Z]++[0-9]?+)++[.,;:)\]}]*+$"#)
    /// Words of a sentence about a setting, which a passphrase of random words rarely holds.
    private static let sentenceWords: Set<String> = [
        "is", "are", "was", "not", "must", "cannot", "missing", "required", "invalid", "empty",
        "ist", "nicht", "darf", "muss", "fehlt", "leer", "ungültig", "erforderlich", "kein",
        "keine",
    ]

    /// Whether a value behind a key only names or formats something. Each of these forms could be
    /// a password too, so what follows it decides.
    static func isMessageOrCodeValue(_ value: Substring) -> Bool {
        // Only these characters start such a value. Every value behind a key comes here, so the
        // others are spared the regexes and the copies these need.
        guard let first = value.first, "PK%{pi".contains(first) else { return false }
        let mayName =
            switch first {
            case "%": matches(numberedFormat, value)
            case "{": matches(placeholderChain, value)
            // The longest label with its `*:` and a line break has 14 bytes.
            default: value.utf8.count <= 16 && matches(fieldLabel, value)
            }
        if mayName { return isFollowedByProse(value) }
        guard first == "p" || first == "i",
            value.utf8.starts(with: "process.env.".utf8)
                || value.utf8.starts(with: "import.meta.env.".utf8)
        else { return false }
        // In quotes it is a string, not code.
        let before = value.base[..<value.startIndex].unicodeScalars.last
        return before != "\"" && before != "'" && matches(environmentAccess, value)
            && endsStatement(value)
    }

    /// Whether only words of a sentence follow, up to the closing quote or the end of the line.
    /// Behind `=` without quotes a shell reads such words as a command.
    private static func isFollowedByProse(_ value: Substring) -> Bool {
        guard let before = value.base[..<value.startIndex].unicodeScalars.last,
            before == "\"" || before == "'" || before.properties.isWhitespace,
            var rest = lineRest(behind: value)
        else { return false }
        // `{user}@{host}'s password`.
        if rest.hasPrefix("'s") { rest = rest.dropFirst(2) }
        guard rest.first == " " || rest.first == "\t" else { return false }
        if before == "\"" || before == "'" {
            rest = rest.prefix { $0 != Character(before) }
        }
        let words = rest.split(whereSeparator: \.isWhitespace)
        return !words.isEmpty && words.allSatisfy { matches(proseWord, $0) }
    }

    /// Whether nothing but punctuation is glued to the value and no word further on the line
    /// looks like a password.
    private static func endsStatement(_ value: Substring) -> Bool {
        guard let rest = lineRest(behind: value) else { return false }
        return rest.prefix { !$0.isWhitespace }.allSatisfy(",;)]}\"'`".contains)
            && !rest.split(whereSeparator: \.isWhitespace).contains(where: isPasswordLikeWord)
    }

    /// The rest of the line behind a value; nil when it is too long to be judged.
    private static func lineRest(behind value: Substring) -> Substring? {
        let line = value.base[value.endIndex...].prefix(proseReach + 1).prefix { !$0.isNewline }
        return line.count > proseReach ? nil : line
    }

    /// The words of a phrase, without the opening of a substitution that is closed further on.
    static func phraseWords(_ value: Substring) -> [Substring] {
        guard value.contains("$(") else { return value.split(whereSeparator: \.isWhitespace) }
        let text = String(value)
        let judged = substitutionStart.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        return judged[...].split(whereSeparator: \.isWhitespace)
    }

    /// Whether a word of a phrase reads like part of a password: letters mixed with digits or
    /// symbols, and more than slots, a technical term or a field label.
    static func isPasswordLikeWord(_ word: Substring) -> Bool {
        let trimmed = word.reversed().drop { trailingPunctuation.contains($0) }
        // The regexes can only rule a word out, so the other words are spared them.
        guard trimmed.contains(where: \.isLetter),
            trimmed.contains(where: { $0.isNumber || "!@#$%^&*+=~".contains($0) })
        else { return false }
        return !matches(slotWord, word) && !matches(technicalTerm, word)
            && !matches(fieldLabel, word)
    }

    /// Whether the first word of a phrase is a configuration variable in front of a sentence
    /// rather than the start of a passphrase. In single quotes it is taken literally.
    static func isConfigurationVariable(_ words: [Substring], of value: Substring) -> Bool {
        guard let first = words.first, matches(constantName, first),
            value.base[..<value.startIndex].unicodeScalars.last != "'"
        else { return false }
        return words.dropFirst().contains {
            sentenceWords.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters))
        }
    }
}
