import Foundation

/// What `CodeCredentialCheck` takes for the name of a credential, and which strings near one are no
/// value.
enum CodeLiteralJudgement {
    /// The words of the secret detection and those that only count here, because they are too common
    /// outside code. `pass` and `pw` have to be words of their own: `DB_PASS`, `dbPass`.
    private static let credentialWords =
        SecretDetector.credentialKeyWords
        + "|pwd|passphrase|dbpass|(?:private|access|auth|encryption|signing)[_-]?key"
        + "|(?-i:(?:(?<![A-Za-z])p(?:ass|w)|P(?:ass|w)|(?<![A-Z])P(?:ASS|W)(?![A-Z]))(?![a-z]))"

    static let credentialName = try! NSRegularExpression(
        pattern: "(?i)" + SecretDetector.credentialNamePattern(holding: credentialWords))

    /// One of the words as a part of its own in a name: `remember_token`, `accessToken`. In
    /// `supersecret` it is none, so that one may be a password.
    private static let separateWord = try! NSRegularExpression(
        pattern: "(?:(?<![A-Za-z])|(?<=[a-z])(?=[A-Z]))(?i:" + credentialWords
            + ")s?(?:(?![A-Za-z])|(?<=[a-z])(?=[A-Z]))")

    /// A number is only a password when the name ends in one of these: `PASSWORD_LENGTH = 2048`
    /// is none.
    private static let passwordWords = [
        "password", "passwd", "pwd", "passphrase", "passwort", "kennwort",
    ]

    private static let scheme = try! NSRegularExpression(
        pattern: #"^(?i:bearer|basic|token)(?:\s+|$)"#)

    /// Words that describe a field instead of filling it: types, casts, validation rules and the
    /// modes of the option `credentials` of `fetch`.
    private static let fieldWords: Set<String> = [
        "string", "str", "text", "hidden", "int", "integer", "float", "number", "numeric", "bool",
        "boolean", "array", "object", "json", "date", "datetime", "email", "url", "uuid", "ulid",
        "null", "undefined", "optional", "required", "nullable", "sometimes", "present", "filled",
        "bail", "prohibited", "confirmed", "current_password", "hashed", "encrypted", "ascii",
        "alpha_num", "alpha_dash", "min", "max", "size", "between", "same", "different", "unique",
        "exists", "in", "not_in", "required_with", "required_with_all", "required_without",
        "required_without_all", "required_if", "required_unless", "include", "omit", "same-origin",
    ]
    /// The parameters of a rule are numbers or names: `min:8`, `unique:users,email`.
    private static let fieldRule = try! NSRegularExpression(
        pattern: #"^[a-z_-]+(?::(?:[0-9]+|[a-z_.]+)(?:,(?:[0-9]+|[a-z_.]+)){0,16})?$"#)

    static func isPasswordName(_ name: Substring) -> Bool {
        let name = name.lowercased()
        return passwordWords.contains { name.hasSuffix($0) }
    }

    /// - Parameter isReference: whether the string stands where code refers to a credential by its
    ///   name. Anywhere else, `'secret'` may be the value.
    static func isHarmless(_ value: Substring, isReference: Bool) -> Bool {
        guard holdsLetterOrDigit(value) else { return true }
        // Nothing this long is a placeholder or a name.
        guard value.utf8.count <= SecretDetector.maximumValueLength else { return false }
        let content = withoutScheme(trimmed(value, of: \.isWhitespace))
        if isFieldDescription(content) { return true }
        // In front of the placeholders, because `password` and `Password!` are among them. The
        // punctuation behind a name may only make it a value: `'Secret!'` is no reference.
        let word = trimmed(content, of: SecretDetector.trailingPunctuation.contains)
        if isCredentialName(word) { return isReference && isCredentialName(content) }
        return !holdsLetterOrDigit(content) || SecretDetector.isPlaceholder(content)
            || SecretDetector.isComposedOfReferences(content) || SecretDetector.isMask(content)
    }

    /// The letters and digits of a name, to compare `accessToken` with `access_token`.
    /// The colon of the label `"Token: "` does not matter either.
    static func letters(of text: Substring) -> String {
        trimmed(text, of: isAroundName).filter { !"_-.".contains($0) }.lowercased()
    }

    /// The letter of an escape such as `\n` is none.
    private static func holdsLetterOrDigit(_ value: Substring) -> Bool {
        var isEscaped = false
        for character in value {
            if isEscaped, "nrt0".contains(character) {
                isEscaped = false
                continue
            }
            if character.isLetter || character.isNumber { return true }
            isEscaped = character == "\\" && !isEscaped
        }
        return false
    }

    /// `Bearer $token` is judged without its scheme.
    private static func withoutScheme(_ value: Substring) -> Substring {
        let start = String(value.prefix(32))
        guard
            let match = scheme.firstMatch(
                in: start, range: NSRange(start.startIndex..., in: start)),
            let range = Range(match.range, in: start)
        else { return value }
        return value.dropFirst(start[range].count)
    }

    /// `required|string|min:8`, `hashed`: every part is a type or a rule.
    private static func isFieldDescription(_ value: Substring) -> Bool {
        value.split(separator: "|", omittingEmptySubsequences: false).allSatisfy { part in
            fieldWords.contains(String(part.prefix { $0 != ":" }))
                && SecretDetector.matches(fieldRule, part)
        }
    }

    /// `remember_token`, `Password: `: a name or label. A digit, a blank or a hyphen inside makes
    /// it a possible password.
    private static func isCredentialName(_ value: Substring) -> Bool {
        let name = trimmed(value, of: isAroundName)
        return name.allSatisfy { $0.isASCII && $0.isLetter || $0 == "_" || $0 == "." }
            && name.last != "." && SecretDetector.matches(separateWord, name)
    }

    private static func isAroundName(_ character: Character) -> Bool {
        character.isWhitespace || character == ":"
    }

    private static func trimmed(
        _ value: Substring, of isAround: (Character) -> Bool
    ) -> Substring {
        var value = value.drop(while: isAround)
        while let last = value.last, isAround(last) { value.removeLast() }
        return value
    }
}
