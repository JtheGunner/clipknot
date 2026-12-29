import Foundation

/// The forms in which code gives a credential a value, for `CodeCredentialCheck`. Every repetition
/// has an upper bound, so that the time grows in line with the length of the text.
enum CodeCredentialPatterns {
    /// Each captures the name, the quote and the value of a string, or a number instead.
    static let forms: [NSRegularExpression] = {
        let call: String = definingCall + name + argumentGap
        // `#define DB_PASSWORD "…"` and the parameter of a PowerShell command: `-Password '…'`.
        let start = #"(?:#[ \t]{0,8}define[ \t]{1,8}|(?<!\S)(?=-))"#
        let directive: String = start + name + #"[ \t]{1,64}+"#
        let assigned: String = name + "(?:" + assignment + "|" + fallback + ")"
        return [assigned, call, directive].map { compile($0 + literal) }
    }()

    /// A name with the expression assigned to it, which may hold a value behind an operator:
    /// `password = settings.read('db') ?? '…'`. Captures the name and the expression.
    static let assignedExpression: NSRegularExpression = {
        let equals = #"(?:=>|(?:\|\||\?\?|:)?=(?![=~>])|"# + accessors + #")\s{0,64}+"#
        let colon = #"[?!]?:(?![:=])[ \t]{0,64}+"#
        return compile(
            name + keyEnd + #"\s{0,64}+(?:"# + equals + "|" + colon + ")(?=(" + expression + "))")
    }()

    /// A value behind an operator that chooses between values. The groups are those of `forms`.
    static let alternative: NSRegularExpression = {
        let word = #"(?<![A-Za-z0-9_$])(?:or|else)(?![A-Za-z0-9_])"#
        // A blank in front tells the colon of `a ? b : c` from that of a label or a type, and
        // `include?` is a method of Ruby.
        let sign = #"\|\||\?\?|\?:|(?<![A-Za-z_])\?|(?<=\s):"#
        return compile("(" + sign + "|" + word + #")\s{0,64}+"# + literal)
    }()

    private static func compile(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants covered by tests, so a failure is a programmer error.
        try! NSRegularExpression(pattern: "(?i)" + pattern)
    }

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
    /// string, as in `input("Password: ")`. Or a whole number of four or more digits.
    private static let literal: String = {
        let start = #"(?:(?:String::from|new\s{1,4}String)\s{0,4})?(?:\(\s{0,64}+)?"#
        let string =
            #"[A-Za-z$@]{0,3}#{0,3}("""|'''|["'`])(?=((?:\\[\s\S]|(?!\2)[^\\]){0,512}+))"#
        let number = #"([0-9]{4,64}+)[lu]{0,2}(?![A-Za-z0-9_]|\.[0-9])"#
        return start + "(?:" + string + "|" + number + ")"
    }()

    /// The rest of the key: `'password']`, `password[]`.
    private static let keyEnd = #"["']?(?:\s{0,4}\])?(?:\[[^\[\]\r\n]{0,64}\])?"#

    /// The accessors of a C# property with an initial value: `{ get; set; } =`.
    private static let accessors = #"\{[^{}]{0,256}+\}\s{0,64}+=(?![=>])"#

    /// The end of the key, then an assignment, `=>`, a type with `=` (`: String =`, Go's
    /// ` string =`), accessors or the brace of C++.
    private static let assignment: String = {
        let equals = #"(?:\|\||\?\?|[.+?])?"# + SecretDetector.assignmentOperatorPattern
        // The body of a property: `{ get => "…"; }`, `: String { return "…" }`, `by lazy { "…" }`.
        let getter = #"get\s{0,8}(?:=>|\{)\s{0,64}+"#
        let result = #"(?:return\s{1,8}+)?"#
        let typeEnd =
            #"(?:=(?![=>])|\{\s{0,64}+(?:"# + getter + ")?" + result
            + #"|(?<=\S)\s{1,64}+get\(\)\s{0,4}=)"#
        let typed = #"[?!]?:[ \t]{0,8}"# + type + typeEnd
        let body = #"\{\s{0,64}+"# + getter + result + #"|by\s{1,4}lazy\s{0,4}\{"#
        let options: [String] = [
            "=>", equals, typed, #"(?<=\s)string[ \t]{0,8}="#, accessors, body,
        ]
        return keyEnd + #"(?:\s{0,64}+(?:"# + options.joined(separator: "|") + #")\s{0,64}+|\{)"#
    }()

    /// A type. A comma only counts inside `<…>`, or it would separate parameters.
    private static let type: String =
        #"[A-Za-z_&*](?:[A-Za-z0-9_.<>|?!&:*' \t]|,(?=[^=():;{}\r\n]{0,64}>)|"#
        + nested("[", "]") + "){0,64}?"

    /// The brackets behind the name and an operator that names the value to fall back to:
    /// `getenv('DB_PASSWORD') ?: '…'`, `ENV.fetch('DB_PASSWORD') { '…' }`.
    private static let fallback: String = {
        let end = #"["']?(?:\s{0,4}+[\])]){0,3}+"#
        let sign = #"\s{0,64}+(?:\|\||\?\?|\?:)"#
        let word = #"\s{1,64}+or(?=[\s("'])"#
        let method =
            #"\s{0,64}+\.(?:unwrap_or(?:_else)?|orElse)\(\s{0,4}(?:\|[a-z_]{0,16}\|)?"#
        let block = #"["']\s{0,4}\)\s{0,4}\{"#
        return "(?:" + end + "(?:" + sign + "|" + word + "|" + method + ")|" + block
            + #")\s{0,64}+"#
    }()

    /// Calls that define a constant or variable, or name a fallback for one. Other calls with a
    /// name and a text (`input('password', 'x')`) say nothing about a value.
    private static let definingCall =
        #"(?<![A-Za-z0-9_])(?:define|const_set|setenv|setProperty|getProperty|getOrDefault|env"#
        + #"|getenv|environ\.(?:get|setdefault)|ENV\.fetch)\s{0,4}\(\s{0,64}+["':]"#
    private static let argumentGap =
        #"["']?\s{0,8},\s{0,64}+(?:default\s{0,4}[=:]\s{0,4})?"#

    /// The rest of a statement or argument. It goes on in the next line only next to an operator.
    private static let expression: String = {
        let continuation = #"\r?\n[ \t]{0,64}+(?=\?|\|\||:)|(?<=\|\||\?\?|\?:)\r?\n"#
        return #"(?:[^()\[\],;{}\r\n]|"# + nested("(", ")") + "|" + nested("[", "]") + "|"
            + continuation + "){0,256}+"
    }()

    /// Brackets on one line with up to two more levels of the same kind inside.
    private static func nested(_ open: String, _ close: String) -> String {
        let start = #"\"# + open
        let end = #"\"# + close
        let plain = "[^" + start + end + #"\r\n]"#
        let innermost = start + plain + "{0,128}+" + end
        return (0..<2).reduce(innermost) { inner, _ in
            start + "(?:" + plain + "|" + inner + "){0,128}+" + end
        }
    }
}
