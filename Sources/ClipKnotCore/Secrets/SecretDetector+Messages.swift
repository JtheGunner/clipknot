import Foundation

/// What a message, a label or code holds that looks like a password but only stands for a value
/// or names a thing: format slots, technical terms, required-field marks and environment
/// variables.
extension SecretDetector {
    /// One value slot: `%%`, `%d`, `%1$s`, `%(user)s`, `%{count}`, `$DB_USER`, `${…}`, `$1`,
    /// `{name}`, `{{name}}`, `#{…}`, `\(…)` and the start of a command substitution: `$(cmd)`,
    /// or `$(hostname` in front of its arguments, which are judged as words of their own.
    private static let slot =
        #"(?:%%|%\{[A-Za-z0-9_.]{1,64}+\}"#
        + #"|%(?:[0-9]{1,2}\$|\([A-Za-z0-9_.]{1,64}+\))?+[-+#0-9.]{0,8}+(?:l{0,2}+[A-Za-z]|@)"#
        + #"|\$(?:\$?+(?:\{[^{}]{0,128}+\}|[A-Z_][A-Z0-9_]*+|[a-z_][a-z0-9_]*+)|[0-9]{1,2})"#
        + #"|\$\([a-z][a-z0-9_.\-]{0,64}+\)?+"#
        + #"|\{\{?+[A-Za-z0-9_.]{0,64}+\}\}?+|#\{[^{}]{0,128}+\}|\\\([^()]{0,128}+\))"#
    private static let wordStart = #"^[(\["'`]*+"#
    private static let wordEnd = #"[.,;:!?)\]}>"'`\\…]*+$"#

    /// A word of a phrase that holds nothing but slots: `%d/%d`, `$A@$B`, `{user}@{host}'s`,
    /// `%d-stellig`. Two `$` names need a separator, as `$ecure$ystem` is a word.
    private static let slotWord = try! NSRegularExpression(
        pattern: wordStart + slot + #"(?:(?:[@:/.,_=\-]++|(?=[%{]))"# + slot + ")*+"
            + #"(?:(?<=%d|%[0-9]\$d)-\p{L}++|(?<=\})'s)?+"# + wordEnd)
    /// Names of standards that hold a digit, also in a compound such as `OAuth2-Token`.
    private static let technicalTerm = try! NSRegularExpression(
        pattern: wordStart
            + #"(?:OAuth[12](?:\.0)?|2FA|Base64|SHA-?(?:1|256|512)|IPv[46]|S3)(?:-\p{L}++)?+"#
            + wordEnd)
    /// The label of a required field: `Password*`.
    private static let fieldLabel = try! NSRegularExpression(
        pattern: #"^(?:Password|Passwort|Kennwort|Passphrase)\*:?+$"#)
    /// A number with its unit as a whole value: `%d-stelliger`.
    private static let numberedFormat = try! NSRegularExpression(
        pattern: #"^%(?:[0-9]{1,2}\$)?+d-\p{L}++[.,;:!?]*+$"#)
    /// An environment variable in JavaScript, also with TypeScript's `!`.
    private static let environmentAccess = try! NSRegularExpression(
        pattern: #"^(?:process|import\.meta)\.env\.[A-Za-z_][A-Za-z0-9_]*+!?+[,;)\]}]*+$"#)
    /// The name of a configuration variable, `$DATABASE_USER`. A password of this shape is not
    /// expected; `$SUMMER` or `$Database_User` could be one.
    private static let constantName = try! NSRegularExpression(
        pattern: #"^\$\$?+[A-Z]++(?:_[A-Z]++)++[.,;:)\]}]*+$"#)

    /// Whether a value behind a key only names or formats something.
    static func isMessageOrCodeValue(_ value: Substring) -> Bool {
        if matches(fieldLabel, value) || matches(numberedFormat, value) { return true }
        // In quotes it is a string, not code.
        let before = value.base[..<value.startIndex].unicodeScalars.last
        return before != "\"" && before != "'" && matches(environmentAccess, value)
    }

    /// Whether a word of a phrase reads like part of a password: letters mixed with digits or
    /// symbols, and more than slots, a technical term or a field label.
    static func isPasswordLikeWord(_ word: Substring) -> Bool {
        if matches(slotWord, word) || matches(technicalTerm, word) || matches(fieldLabel, word) {
            return false
        }
        let trimmed = word.reversed().drop { trailingPunctuation.contains($0) }
        return trimmed.contains(where: \.isLetter)
            && trimmed.contains { $0.isNumber || "!@#$%^&*+=~".contains($0) }
    }

    /// Whether the first word of a phrase is a configuration variable rather than the start of a
    /// passphrase. In single quotes it is taken literally.
    static func isConfigurationVariable(_ word: Substring, of value: Substring) -> Bool {
        value.base[..<value.startIndex].unicodeScalars.last != "'" && matches(constantName, word)
    }
}
