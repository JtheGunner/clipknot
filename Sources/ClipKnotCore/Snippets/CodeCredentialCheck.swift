import Foundation

/// Finds code that gives a literal value to a credential, such as `'password' => 'Ab3xyz9q'`,
/// `define('DB_PASSWORD', '…')` or `password: String = "…"`. `SecretDetector` does not know all
/// of these forms and leaves short and plain words alone, so the anonymiser would keep the value.
///
/// It only decides whether code is captured without asking. When in doubt it reports a value,
/// because leaving code out costs less than storing a password.
enum CodeCredentialCheck {
    private static let scheme = try! NSRegularExpression(
        pattern: #"^(?i:bearer|basic|token)(?:\s+|$)"#)

    /// Words that describe a field instead of filling it: types, casts and validation rules.
    private static let fieldWords: Set<String> = [
        "string", "str", "text", "hidden", "int", "integer", "float", "number", "numeric", "bool",
        "boolean", "array", "object", "json", "date", "datetime", "email", "url", "uuid", "ulid",
        "null", "undefined", "optional", "required", "nullable", "sometimes", "present", "filled",
        "bail", "prohibited", "confirmed", "current_password", "hashed", "encrypted", "ascii",
        "alpha_num", "alpha_dash", "min", "max", "size", "between", "same", "different", "unique",
        "exists", "in", "not_in", "required_with", "required_with_all", "required_without",
        "required_without_all", "required_if", "required_unless",
    ]
    /// The parameters of a rule are numbers or names: `min:8`, `unique:users,email`.
    private static let fieldRule = try! NSRegularExpression(
        pattern: #"^([a-z_]+)(?::(?:[0-9]+|[a-z_.]+)(?:,(?:[0-9]+|[a-z_.]+)){0,16})?$"#)
    /// The modes of the option `credentials` of `fetch`.
    private static let fetchModes: Set<String> = ["include", "omit", "same-origin"]
    /// A number is only a password when the name ends in one of these: `PASSWORD_LENGTH = 2048`
    /// is none.
    private static let passwordWords = [
        "password", "passwd", "pwd", "passphrase", "passwort", "kennwort",
    ]

    static func holdsLiteralValue(_ text: String) -> Bool {
        let whole = NSRange(text.startIndex..., in: text)
        return CodeCredentialPatterns.forms.contains { form in
            hasMatch(of: form, in: text, range: whole) { match in
                guard let name = Range(match.range(at: 1), in: text) else { return false }
                return holdsValue(match, name: name, in: text)
            }
        } || holdsAlternativeValue(text, range: whole)
    }

    /// `password = settings.read('db') ?? '…'`: the value stands behind an operator.
    private static func holdsAlternativeValue(_ text: String, range: NSRange) -> Bool {
        hasMatch(of: CodeCredentialPatterns.assignedExpression, in: text, range: range) { match in
            guard let name = Range(match.range(at: 1), in: text),
                let expression = Range(match.range(at: 2), in: text)
            else { return false }
            return hasMatch(
                of: CodeCredentialPatterns.alternative, in: text, range: match.range(at: 2)
            ) { alternative in
                // `'Token: ' . ($isValid ? 'yes' : 'no')` has the name in a string of its own.
                SecretDetector.openQuote(at: expression.lowerBound, in: text) == nil
                    && holdsValue(alternative, name: name, in: text)
            }
        }
    }

    private static func hasMatch(
        of regex: NSRegularExpression, in text: String, range: NSRange,
        where isValue: (NSTextCheckingResult) -> Bool
    ) -> Bool {
        var isFound = false
        // With transparent bounds a value is read to its end, also beyond the range.
        regex.enumerateMatches(in: text, options: .withTransparentBounds, range: range) {
            match, _, stop in
            guard let match, isValue(match) else { return }
            isFound = true
            stop.pointee = true
        }
        return isFound
    }

    /// Group 2 is the quote and group 3 the value of a string; without them it is a number.
    private static func holdsValue(
        _ match: NSTextCheckingResult, name: Range<String.Index>, in text: String
    ) -> Bool {
        guard let quote = Range(match.range(at: 2), in: text),
            let value = Range(match.range(at: 3), in: text)
        else {
            let name = text[name].lowercased()
            return passwordWords.contains { name.hasSuffix($0) }
        }
        guard let literal = literalValue(text[value], quote: quote, name: name, in: text) else {
            return false
        }
        return !isHarmless(literal, name: text[name])
    }

    /// The value as far as it lies in the string it starts in: `"password = '" + pw + "'"` holds
    /// none. Nil when the quote in front of it closes a string: `"Password: "`.
    private static func literalValue(
        _ value: Substring, quote: Range<String.Index>, name: Range<String.Index>, in text: String
    ) -> Substring? {
        guard let open = SecretDetector.openQuote(at: quote.lowerBound, in: text) else {
            return value
        }
        guard text.utf8[quote.lowerBound] == open else {
            return value.prefix { $0.utf8.first != open }
        }
        // A quoted name is a string of its own, so the quote behind it opens the next one. A letter
        // behind the quote means that an apostrophe in front only looked like an open string.
        let isNameQuoted =
            name.upperBound < text.endIndex && "\"'".contains(text[name.upperBound])
        let startsWithWord = value.first.map { $0.isLetter || $0.isNumber } ?? false
        return isNameQuoted || startsWithWord ? value : nil
    }

    private static func isHarmless(_ value: Substring, name: Substring) -> Bool {
        let content = withoutScheme(value)
        guard content.contains(where: { $0.isLetter || $0.isNumber }) else { return true }
        return SecretDetector.isPlaceholder(content)
            || SecretDetector.isComposedOfReferences(content) || SecretDetector.isMask(content)
            || isFieldDescription(content)
            // `case accessToken = "access_token"` tells no more than the name does.
            || letters(of: content) == letters(of: name)
            || (name.lowercased() == "credentials" && fetchModes.contains(String(content)))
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
            let rule = String(part)
            let word = String(rule.prefix { $0 != ":" })
            return fieldWords.contains(word) && SecretDetector.matches(fieldRule, part)
        }
    }

    private static func letters(of text: Substring) -> String {
        text.filter { !"_-.".contains($0) }.lowercased()
    }
}
