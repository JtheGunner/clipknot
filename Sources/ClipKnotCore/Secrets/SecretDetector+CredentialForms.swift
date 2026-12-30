import Foundation

/// Rules for credentials that no key names: their position in a URL, command or statement marks
/// them. Each captures the value only. Where a form allows several ways of quoting, each has its
/// own capture group and the unquoted one comes last.
///
/// Quantifiers are bounded, and a command is only searched up to the next command of its name, so
/// text full of near misses stays linear.
extension SecretDetector {
    static let credentialFormRules: [Rule] = [
        // In quotes, only a space, `/` and that quote end a password. A URL that stands on its
        // own, at the start of a line or behind `=`, `:` or a quote, may hold `; & |`.
        // Elsewhere, as an argument of a command, these end it.
        urlRule(excluded: #"\s/""#, behind: #""(?:jdbc:)?"#),
        urlRule(excluded: #"\s/'"#, behind: "'(?:jdbc:)?"),
        urlRule(excluded: #"\s/"'<>`"#, behind: #"(?:\A|[\r\n="':])[ \t]{0,16}"#),
        urlRule(excluded: #"\s/"'<>`;&|"#),
        curlRule(short: "u", long: "user"),
        curlRule(short: "U", long: "proxy-user"),
        Rule(
            kind: .keyValueSecret, confidence: .medium,
            pattern: command(
                "(?:mysql|mariadb|mysqldump|mysqladmin|mysqlimport)",
                names: "(?:mysql|mariadb|mysqldump|mysqladmin|mysqlimport)",
                // `find -name mysql` and `docker run --name mysql` only name something.
                notBehind: #"(?:\A|[\s"'(\[,])--?i?name(?:=|[ \t]{1,4})"#)
                // Behind a space, --password takes no value: MySQL then asks for it.
                + "(?:-p" + notFindPrimary + "|" + optionDash + "password=)" + shellValue,
            groups: [1, 2, 3], check: .mysqlPassword, trimsLastGroup: true,
            wordRest: .shell,
            requiredLiterals: [["mysql", "mariadb"]]),
        Rule(
            kind: .keyValueSecret, confidence: .medium,
            // Only sshpass's own options may stand before -p: a later -p belongs to the
            // command it runs.
            pattern: #"(?<![A-Za-z0-9_.\-])sshpass(?:\.exe)?"# + space
                + #"(?:(?:-[vhV]{1,3}|-P(?:"# + space + ")?+" + promptValue + ")" + space
                + #"){0,4}+-[vhV]{0,3}p(?:"# + space + ")?+" + shellValue,
            groups: [1, 2, 3], check: .position, trimsLastGroup: true, wordRest: .shell,
            requiredLiterals: [["sshpass"]]),
        Rule(
            kind: .keyValueSecret, confidence: .medium,
            pattern: #"(?:(?<![A-Za-z0-9_\-])--|"# + emDash + ")password" + space
                // A quote followed by a space closes a string in code: "--password " + value.
                + #"(?:"(?!\s)((?:[^"\\\r\n]|\\.){1,512})"|'(?!\s)([^'\r\n]{1,512})'|"#
                + unquotedValue + ")",
            groups: [1, 2, 3], check: .passwordOption, trimsLastGroup: true,
            wordRest: .shell,
            requiredLiterals: [["--password", "—password"]]),
        Rule(
            kind: .keyValueSecret, confidence: .medium,
            pattern: #"(?i)(?<![A-Za-z0-9_])"# + identifiedByPattern
                + #"\s{1,16}(?:password\s{1,16})?"#
                + #"(?:'((?:[^'\\\r\n]|''|\\.){1,512})'|"((?:[^"\\\r\n]|""|\\.){1,512})")"#,
            groups: [1, 2], check: .position,
            requiredLiterals: identifiedLiterals),
        Rule(
            kind: .keyValueSecret, confidence: .medium,
            pattern: unquotedSQLPassword, groups: [1, 2], check: .position,
            requiredLiterals: identifiedLiterals),
    ]

    /// Assignments the key/value rule reads only in part or not at all. They come before it.
    static let assignmentRules: [Rule] = [
        // Quotes escaped inside a string, as in JSON held by JSON.
        Rule(
            kind: .keyValueSecret, confidence: .medium,
            pattern: #"(?i)"# + credentialNamePattern + #"(?:\\{1,3}+["'])?\s{0,8}"#
                + assignmentOperatorPattern + #"\s{0,8}\\{1,3}+""#
                + authorizationSchemePattern + #"(?!\s)((?:[^"\\\r\n]|\\[^"\r\n])"#
                + #"{\#(minimumValueLength),\#(maximumValueLength)}?)\\{1,3}+""#,
            groups: [1], check: .assignedOrPhrase, requiredLiterals: [["\\\""]],
            start: .escapedValue),
        // `Name=value` right behind the quote of a string or behind a `;` in it: the string or
        // the next `;` ends the value, not a blank.
        Rule(
            kind: .keyValueSecret, confidence: .medium,
            // A quote behind a word closes a string instead of opening one. The quote of a value
            // behind a key opens that value, which counts as a whole.
            pattern: #"(?i)(?<![A-Za-z0-9_])(["'])"#
                + #"(?<!(?:secret|token|passw(?:or)?d|passwort|kennwort)\s{0,8}[:=]\s{0,8}["'])"#
                + #"(?:[^"'\r\n]{0,256};[ \t]{0,8})?"#
                + credentialNamePattern
                // All of `==` is the operator, never the start of the value.
                + #"={1,3}+(?!\s)((?:(?![ \t][A-Za-z0-9_\-]{1,32}=)[^"'\r\n;\\])"#
                + #"{\#(minimumValueLength),\#(maximumValueLength)})(?=\1|;)"#,
            groups: [2], check: .stringAssignment, requiredLiterals: [["="], ["\"", "'"]],
            start: .string),
        // An env file takes `;` as part of the value, up to the end of the line.
        Rule(
            kind: .keyValueSecret, confidence: .medium,
            pattern: #"(?im)^[ \t]{0,16}+(?:export[ \t]{1,4}+)?"# + credentialNamePattern
                + #"={1,3}+([^\s"'`;]{0,512}+(?:(?!;[A-Za-z_][A-Za-z0-9_. ]{0,64}=);"#
                + #"[^\s"'`;]{0,512}+){1,8}+)(?<!;)(?=[ \t]{0,64}+$)"#,
            groups: [1], check: .assignmentLine, requiredLiterals: [["="], [";"]],
            start: .line),
    ]

    /// A shell assignment whose first part is too short for the key/value rule. It comes behind
    /// that rule: where a longer value holds such an assignment, the longer one counts.
    static let shortStartRule = Rule(
        kind: .keyValueSecret, confidence: .medium,
        pattern: #"(?i)"# + credentialNamePattern
            + #"={1,3}+(?:'([^'\r\n]{1,512})(?=')|"([^"\\\r\n]{1,512})(?=")"#
            + #"|([^\s"'`;,&|<>\\]{1,512}+)(?=["']))"#,
        groups: [1, 2, 3], check: .assigned, wordRest: .assigned, requiresWordRest: true,
        requiredLiterals: [["="], ["'", "\""]], start: .valueAtQuote)

    /// What follows `-p` in `-path`, `-perm`, `-print` and `-prune` of `find`, whose path may end
    /// in the name of a client: `find /var/lib/mysql -print`.
    private static let notFindPrimary = #"(?!(?:ath|erm|rint[0f]?|rune)(?![^\s;&|<>)"'`]))"#

    /// Ignoring case, `fi` also matches the ligature "ﬁ". The rest of the word is part of code more
    /// often: `identifier`, `independent`.
    private static let identifiedLiterals = [["dentified", "denti\u{FB01}ed"]]

    /// `IDENTIFIED BY`, also with the authentication plugin: `IDENTIFIED WITH <plugin> BY`.
    static let identifiedByPattern =
        #"identified\s{1,16}(?:with\s{1,16}(?:'\w{1,64}'|"\w{1,64}"|`\w{1,64}`|\w{1,64}+)"#
        + #"\s{1,16})?by"#

    /// A name in SQL, bare or quoted.
    private static let sqlName =
        #"(?:"[^"\r\n]{1,128}"|'[^'\r\n]{1,128}'|`[^`\r\n]{1,128}`|[\p{L}\p{N}_$#]{1,128}+)"#

    /// A character of a password without quotes.
    private static let sqlPasswordCharacter = #"[\p{L}\p{N}_$#]"#

    /// Letters as a word in a sentence has them: lowercase, capitalised or all capitals.
    private static let plainWord =
        #"(?-i:\p{Lu}?+\p{Ll}{1,128}+|\p{Lu}{1,128}+)(?!"# + sqlPasswordCharacter + ")"

    /// The name of a column, as a sentence about identifiers ends with it: `user_id`, `userId`.
    private static let columnName =
        #"(?-i:[a-z]{1,32}(?:_[a-z]{1,32}){0,3}?"#
        + #"(?:_(?:id|uuid|guid|name|number|email)|I[dD]|U[uU][iI][dD]|Name|Number|Email))(?!"#
        + sqlPasswordCharacter + ")"

    /// What only SQL puts behind a password.
    private static let sqlOnlyClause =
        #"(?:(?:default|temporary)\s{1,16}tablespace\b|quota\s{1,16}(?:unlimited\b|\d)"#
        + #"|password\s{1,16}expire\b|account\s{1,16}(?:un)?lock\b"#
        + #"|with\s{1,16}(?:grant|admin)\s{1,16}option\b|using\s{1,16}')"#

    /// Oracle's password without quotes. Prose says "identified by" too, so the statement has to
    /// name the user right in front of it and go on as SQL behind the password. A password that
    /// looks like a word or the name of a column needs `;` or a clause no sentence holds.
    private static let unquotedSQLPassword =
        #"(?i)(?<![A-Za-z0-9_])"#
        + #"(?:(?:create|alter)\s{1,16}(?:user|role)\s{1,16}(?:if\s{1,16}(?:not\s{1,16})?"#
        + #"exists\s{1,16})?|(?:grant\s[^;]{0,256}?\sto|connect\s{1,16}to)\s{1,16})"#
        + sqlName + #"(?:@(?:"# + sqlName + #"|[A-Za-z0-9_.%\-]{1,255}+))?"#
        + #"\s{1,16}identified\s{1,16}by\s{1,16}"#
        + "(?:(" + plainWord + "|" + columnName + ")"
        + #"(?=[ \t]{0,16};|\s{1,16}"# + sqlOnlyClause + ")"
        + "|(?!" + plainWord + "|" + columnName + ")(" + sqlPasswordCharacter + "{1,128}+)"
        // The end of the statement or line, a closing quote of code around it, or a clause.
        // A quote that opens a literal (`X'…'`) is none.
        + #"(?=["'`](?![\p{L}\p{N}"'`])|[ \t]{0,16}(?:;|--|/\*|[\r\n]|\z)"#
        + #"|\s{1,16}(?:"# + sqlOnlyClause
        + #"|(?:replace|profile|container|default\s{1,16}(?:role|collation)"#
        + #"|require|using|enable)\b)))"#

    /// Server and proxy credentials are searched on their own: one command may hold both.
    private static func curlRule(short: String, long: String) -> Rule {
        Rule(
            kind: .keyValueSecret, confidence: .medium,
            // Also behind flags without an argument (-sSu).
            pattern: curlPattern(
                option: "(?:-[sSkvLfgiIN#]{0,6}?" + short + "(?:" + space + ")?+|" + optionDash
                    + long + "(?:=|" + space + "))"),
            groups: [1, 2, 3, 4, 5, 6, 7], check: .position, trimsLastGroup: true,
            wordRest: .shell,
            requiredLiterals: [["curl"]])
    }

    private static func curlPattern(option: String) -> String {
        command("curl", names: "curl") + option + curlCredentials
    }

    /// `--`, or the `—` macOS put in its place while typing.
    private static let optionDash = "(?:--|—)"

    /// A `—` that may begin an option. One right behind a word belongs to a sentence.
    private static let emDash = #"(?<![\p{L}\p{M}\p{N}_\-])—"#

    /// Options with `—` and the value behind them, which is the group that takes part.
    private static let emDashOptions: [NSRegularExpression] = [
        emDash + "password(?:=|" + space + #")(?:\$?["'])?(\S)"#,
        curlPattern(option: "—user(?:=|" + space + ")"),
        curlPattern(option: "—proxy-user(?:=|" + space + ")"),
    ].map { try! NSRegularExpression(pattern: $0) }

    /// Where a finding directly behind such an option may start, ordered by position: at the value
    /// or at the quotes that open it. Whether a secret stands there is up to `detect`.
    static func valueStartsBehindEmDash(in text: String) -> [ClosedRange<String.Index>] {
        guard text.unicodeScalars.contains("—") else { return [] }
        let scalars = text.unicodeScalars
        let whole = NSRange(text.startIndex..., in: text)
        var starts: [ClosedRange<String.Index>] = []
        for match in emDashOptions.flatMap({ $0.matches(in: text, range: whole) }) {
            let groups = (1..<match.numberOfRanges).lazy.compactMap {
                indices(of: match.range(at: $0), in: text)
            }
            guard let value = groups.first else { continue }
            var start = value.lowerBound
            while start > scalars.startIndex,
                "\"'$".unicodeScalars.contains(scalars[scalars.index(before: start)])
            {
                start = scalars.index(before: start)
            }
            starts.append(start...value.lowerBound)
        }
        return starts.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// A value with spaces or `;` in quotes behind a key. It applies only where the key/value rule
    /// did not already match the start of the value.
    static let quotedPhraseRule = Rule(
        kind: .keyValueSecret, confidence: .medium,
        // A closing quote is not followed by a word; otherwise it is the opening quote of the
        // next string, as in `echo "Password: "; echo "…"`.
        pattern: keywordAssignmentPattern
            + #"(?:""# + authorizationSchemePattern
            + #"(?!\s)((?:[^"\\\r\n]|\\.){\#(minimumValueLength),\#(maximumValueLength)})""#
            + #"|\$?'"# + authorizationSchemePattern
            + #"(?!\s)([^'\r\n]{\#(minimumValueLength),\#(maximumValueLength)})')"#
            + #"(?![A-Za-z0-9_$])"#,
        groups: [1, 2], check: .quotedPhrase,
        // Punctuation only: ignoring case, the key words also match letters outside ASCII.
        requiredLiterals: [[":", "="], ["\"", "'"]], start: .phrase)

    /// Blank space between arguments, line continuations included.
    private static let space = #"(?:[ \t]|\\\r?\n){1,16}+"#

    /// The prompt text `sshpass -P` waits for.
    private static let promptValue = #"(?:"[^"\r\n]{0,128}"|'[^'\r\n]{0,128}'|[^\s"']{1,128})"#

    private static let unquotedValue = #"((?:[^\s"'`;&|<>\\]|\\[^\r\n]){1,512}+)"#
    /// A value in double quotes, in single quotes or unquoted.
    private static let shellValue =
        #"(?:"((?:[^"\\\r\n]|\\.){1,512})"|'([^'\r\n]{1,512})'|"# + unquotedValue + ")"

    /// `$env:` or `${env:NAME}` at the start of a user name, also behind a Windows domain, so that
    /// its colon is not read as the one in front of the password.
    private static let powerShellUser =
        #"(?:(?:(?:\$(?i:env):)?+[A-Za-z0-9_.\-]{1,64}+\\{1,2}+)?"#
        + #"(?:\$(?i:env):|\$\{(?i:env):[A-Za-z0-9_]{1,64}+\}))?+"#
    /// The same in a URL, where a password may follow a variable that is called `$env`:
    /// `$env:` only counts in front of a name and a further colon.
    private static let powerShellURLUser =
        #"(?:\$(?i:env):(?=[A-Za-z0-9_]{1,64}+:)|\$\{(?i:env):[A-Za-z0-9_]{1,64}+\})?+"#

    /// `user:password`, quoted as a whole, with a quoted password or unquoted. The user may be
    /// empty.
    private static let curlCredentials =
        #"(?:""# + powerShellUser + #"[^":\r\n]{0,128}:((?:[^"\\\r\n]|\\.){1,512})""#
        + #"|'[^':\r\n]{0,128}:([^'\r\n]{1,512})'"#
        + #"|\$'[^':\r\n]{0,128}:((?:[^'\\\r\n]|\\.){1,512})'"#
        + "|" + powerShellUser + #"[^\s:"'`;&|<>]{0,128}:"#
        + #"(?:"((?:[^"\\\r\n]|\\.){1,512})"|'([^'\r\n]{1,512})'|"#
        + #""((?:[^"\\\r\n]|\\.){1,512})|"# + unquotedValue + "))"

    /// `scheme://[user]:password@host`. The password reaches the last `@` before the host; one
    /// behind a `?` or `#` that follows an `@` belongs to the query.
    /// `behind` is what has to stand in front of the scheme.
    private static func urlRule(excluded: String, behind: String? = nil) -> Rule {
        let scheme = #"[A-Za-z][A-Za-z0-9+.\-]{0,31}://"#
        // Looked behind only once `://` was found: at every position of a long text it would
        // cost several times the rest of the scan.
        let position = behind.map { "(?<=" + $0 + scheme + ")" } ?? ""
        return Rule(
            kind: .keyValueSecret, confidence: .medium,
            pattern: #"(?<![A-Za-z0-9+.\-])"# + scheme + position
                + powerShellURLUser + #"[^\s/?#:\[\]"'<>`;&|]{0,256}+:"#
                + "([^\(excluded)@]{0,512}(?:@[^\(excluded)@?#]{0,128}(?=@)){0,4}+)"
                // `image:tag@sha256:…` names a digest, not a host.
                + #"@(?!sha\d{3}:)(?=[^\s/@"'])"#,
            groups: [1], check: .urlPassword, requiredLiterals: [["://"]], start: .address)
    }

    /// The command name and its arguments up to the option that follows. The arguments stay within
    /// one command: no line break without `\`, no `; & |` outside quotes. They also stop at the
    /// next command of the same name, which is searched on its own.
    private static func command(_ name: String, names: String, notBehind: String? = nil) -> String {
        (notBehind.map { "(?<!" + $0 + ")" } ?? "") + #"(?<![A-Za-z0-9_.\-])"# + name
            + #"(?:\.exe)?(?=[ \t]|\\\r?\n)"#
            + #"(?:[ \t]{1,64}+|\\\r?\n|\\[^\r\n]|[0-9]?+>&[0-9\-]"#
            + #"|(?!"# + names + #"[ \t])[^\s;&|"'\\>]{1,512}+|>(?!&)"#
            + #"|"(?:[^"\\]|\\[\s\S]){0,1024}+"|'[^']{0,1024}+'){0,256}?"#
            + #"(?<=\s)"#
    }
}
