import Foundation

/// Finds code that gives a literal value to a credential, such as `'password' => 'Ab3xyz9q'`,
/// `define('DB_PASSWORD', '…')` or `password: String = "…"`. `SecretDetector` does not know all
/// of these forms and leaves short and plain words alone, so the anonymiser would keep the value.
///
/// It only decides whether code is captured without asking. When in doubt it reports a value,
/// because leaving code out costs less than storing a password.
enum CodeCredentialCheck {
    /// The names of the secret detection and those that only count here, because they are too
    /// common outside code. `pass` and `pw` have to be words of their own: `DB_PASS`, `dbPass`.
    private static let name: String = {
        let additionalWords =
            "|pwd|passphrase|dbpass|(?:private|access|auth|encryption|signing)[_-]?key"
            + "|(?-i:(?:(?<![A-Za-z])p(?:ass|w)|P(?:ass|w)|(?<![A-Z])P(?:ASS|W)(?![A-Z]))(?![a-z]))"
        let pattern = SecretDetector.credentialNamePattern(
            holding: SecretDetector.credentialKeyWords + additionalWords)
        return "(" + pattern + ")"
    }()

    /// A string literal: its prefix (`f"`, `@"`, `r#"`), its quote and its value. The value is
    /// only looked at, so that the search goes on right behind the quote: that quote may close a
    /// string, as in `input("Password: ")`.
    private static let literal =
        #"(?:(?:String::from|new\s{1,4}String)\s{0,4})?(?:\(\s{0,64}+)?[A-Za-z$@]{0,3}#{0,3}"#
        + #"("""|'''|["'`])(?=((?:\\[\s\S]|(?!\2)[^\\]){0,512}+))"#

    /// The rest of the key (`'password']`, `password[]`), then an assignment, `=>`, a type with
    /// `=` (`: String =`, Go's ` string =`) or the brace of C++.
    private static let assignment =
        #"["']?(?:\s{0,4}\])?(?:\[[^\[\]\r\n]{0,16}\])?(?:\s{0,64}+(?:=>|(?:\|\||\?\?|[.+?])?"#
        + SecretDetector.assignmentOperatorPattern
        + #"|[?!]?:[ \t]{0,8}[A-Za-z_&*][A-Za-z0-9_.<>\[\]|?!&:*' \t]{0,64}?=(?![=>])"#
        + #"|(?<=\s)string[ \t]{0,8}=)\s{0,64}+|\{)"#

    /// Calls that define a constant or variable, or name a fallback for one. Other calls with a
    /// name and a text (`input('password', 'x')`) say nothing about a value.
    private static let definingCall =
        #"(?<![A-Za-z0-9_])(?:define|const_set|setenv|setProperty|env|getenv)\s{0,4}\("#
        + #"\s{0,64}+["':]"#

    /// Each captures the name, the quote and the value.
    private static let forms: [NSRegularExpression] = {
        let call: String = definingCall + name + #"["']?\s{0,8},\s{0,64}+"#
        // `#define DB_PASSWORD "…"` and the parameter of a PowerShell command: `-Password '…'`.
        let start = #"(?:#[ \t]{0,8}define[ \t]{1,8}|(?<!\S)(?=-))"#
        let directive: String = start + name + #"[ \t]{1,64}+"#
        return [name + assignment, call, directive].map {
            // The patterns are constants covered by tests, so a failure is a programmer error.
            try! NSRegularExpression(pattern: "(?i)" + $0 + literal)
        }
    }()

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

    static func holdsLiteralValue(_ text: String) -> Bool {
        let whole = NSRange(text.startIndex..., in: text)
        return forms.contains { form in
            var isFound = false
            form.enumerateMatches(in: text, range: whole) { match, _, stop in
                guard let match, let name = Range(match.range(at: 1), in: text),
                    let quote = Range(match.range(at: 2), in: text),
                    let value = Range(match.range(at: 3), in: text),
                    let literal = literalValue(text[value], quote: quote, name: name, in: text),
                    !isHarmless(literal, name: text[name])
                else { return }
                isFound = true
                stop.pointee = true
            }
            return isFound
        }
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
