import Foundation

/// Decides whether a captured value is a secret or only stands for one.
///
/// The values are slices of the scanned text. Some decisions also read what surrounds them: a
/// bracket placeholder with spaces in it, the user of a URL and the quote in front of a value.
extension SecretDetector {
    /// `your_…` stands for a value, unless one unseparated word behind it mixes upper case, lower
    /// case and digits: `your_Abc123X`. The digit of a technical term in front of plain words does
    /// not count: `your_S3SecretKey`.
    private static let wordPlaceholder = try! NSRegularExpression(
        pattern: #"^(?i:password|changeme|example|null|none"#
            + #"|your_(?!(?-i:(?!"# + technicalTermName
            + #"(?:[A-Z][a-z]{1,32}+){0,8}+(?![A-Za-z0-9_\-]))"#
            + #"(?=[a-z0-9]*[A-Z])(?=[A-Z0-9]*[a-z])(?=[A-Za-z]*[0-9]))"#
            + #"[a-z0-9]++(?![a-z0-9_\-]))[a-z0-9_\-]*)"#)
    /// `$NAME` in a single letter case (a mixed one reads like a password) or `$1`. Docker
    /// Compose and Makefiles write `$$NAME` for a variable the shell reads later.
    private static let variablePlaceholder = try! NSRegularExpression(
        pattern: #"^\$(?:\$?+(?:[A-Z_][A-Z0-9_]*|[a-z_][a-z0-9_]*)|[0-9]{1,2})"#)
    /// `$ummer2024`: one word without `_` and a number of three or more digits reads like a
    /// password, not like the name of a variable.
    private static let dollarAndNumber = try! NSRegularExpression(
        pattern: #"^\$\$?+[A-Za-z]{2,64}+[0-9]{3,64}+[.,;:!?)\]}>="'`\\]*+$"#)
    /// A variable of PowerShell (`$env:NAME`), Perl (`$ENV{'NAME'}`) or cmd (`%NAME%`, in a
    /// single letter case like `$NAME`).
    private static let environmentVariable = try! NSRegularExpression(
        pattern: #"^(?:\$(?i:env):[A-Za-z_][A-Za-z0-9_]*+"#
            + #"|\$ENV\{(["']?+)[A-Za-z_][A-Za-z0-9_]*+\1\}"#
            + #"|%(?:[A-Z_][A-Z0-9_]*+|[a-z_][a-z0-9_]*+)%)"#)
    /// `{name}`, `%s`, `%(name)s`, `%{name}`, `#{…}`, `\(…)` and PHP's `{$name['key']}`.
    private static let templateMarker = try! NSRegularExpression(
        pattern: #"^(?:\{[A-Za-z0-9_.]{0,64}+\}|%(?:\([A-Za-z0-9_.]{1,64}+\))?[sd]"#
            + #"|%\{[A-Za-z0-9_.]{1,64}+\}"#
            + #"|#\{[^{}]{0,128}+\}|\\\([^()]{0,128}+(?:\([^()]{0,128}+\)[^()]{0,64}+)?\)"#
            // `{config['password']}`, `{os.getenv("PW")}`.
            + #"|\{[A-Za-z_][A-Za-z0-9_.]{0,64}+[\[(][^{}]{0,128}(?<=[\])])\}"#
            + #"|\{\$[A-Za-z_][A-Za-z0-9_]*+"#
            + #"(?:->[A-Za-z_][A-Za-z0-9_]*+|\[[^\[\]{}]{0,64}+\]){0,16}+\})"#)
    /// A path below a variable: `${HOME}/.aws/credentials`, `$(pwd)/token`.
    private static let variablePath = try! NSRegularExpression(
        pattern: #"^\$\$?+(?:\{[^{}]{0,128}+\}|\([^()]{0,128}+\)"#
            + #"|[A-Z_][A-Z0-9_]*+|[a-z_][a-z0-9_]*+)/"#)
    /// A member or element of something: `a.b?.c`, `a[i]`, `a!.b`.
    private static let memberAccess = try! NSRegularExpression(
        pattern: #"^[A-Za-z_$@][A-Za-z0-9_$]{0,128}+"#
            + #"(?:[?!]?+\.?+\[[^\[\]()]{0,64}+\]"#
            + #"|(?:[?!]?+\.|::|->)[A-Za-z_$][A-Za-z0-9_$]{0,128}+){1,16}+"#
            + #"[?!]{0,4}+[)\]}.:]{0,8}+$"#)
    /// A quoted value that is the code between two strings, quotes of the other kind included:
    /// `'" + name + "'`.
    private static let nestedConcatenation = try! NSRegularExpression(
        pattern: #"^["']\s*+(?:\+|\.|\|\||&|,)[\s\S]*(?:\+|\.|\|\||&|,)\s*+["']$"#)
    /// How far back on its line the quotes in front of a value are counted.
    private static let quoteReach = 1024
    /// A port number followed by what can start a query or end a URL in code or markup, and one
    /// followed by a `name=` parameter.
    private static let port = try! NSRegularExpression(pattern: #"^\d{1,5}(?:[?#&;|]|</?[A-Za-z])"#)
    private static let portAndParameter = try! NSRegularExpression(
        pattern: #"^\d{1,5}[?&;][A-Za-z0-9_.\-\[\]]{1,64}="#)
    private static let mask = try! NSRegularExpression(
        pattern: #"^(?:\*+|[xX]{3,}|\.{3,}|…+|•+)$"#)
    /// A name that only begins like a placeholder: `passwordHash2`, `noneToken!`,
    /// `password_hash2`. A digit right behind the word (`password1234X`) makes it none.
    private static let placeholderName = try! NSRegularExpression(
        pattern: #"^(?i:passwords?|changeme|example|nullable|null|none)"#
            + #"(?=[A-Z]|[_.][A-Za-z])[A-Za-z0-9_.]*+[?!]*+[,;:)\]}]*+$"#)
    /// A capitalised word, a year and `!`, which a name in code hardly ends with:
    /// `passwordSommer2024!`, also in front of the bracket of `{password: passwordSommer2024!}`.
    private static let yearAndExclamation = try! NSRegularExpression(
        pattern: #"[A-Z][a-z]{2,}+(?:19|20)[0-9]{2}![,;:\]}]*+$"#)
    /// The name of a filter behind a placeholder: `${PW}|base64Decode`.
    private static let encodingFilter = try! NSRegularExpression(
        pattern: #"^\|(?:base(?:32|64)|sha(?:1|256|512)|md5)(?:[A-Z][a-z]{1,16}+){0,3}+$"#)
    /// A parameter of a query in front of its value: `?password=`, `&token=`.
    private static let queryParameter = try! NSRegularExpression(
        pattern: #"[?&][A-Za-z0-9_.\-]{1,96}+=$"#)
    /// A capitalised word and a year in braces, which a template field is hardly named like:
    /// `{Summer2024}`.
    private static let bracedPassword = try! NSRegularExpression(
        pattern: #"^\{[A-Z][a-z]{2,}+(?:19|20)[0-9]{2}\}"#)
    /// `;name=` as in a connection string, or a character reference such as `&nbsp;`.
    private static let parameterOrEntity = try! NSRegularExpression(
        pattern: #";[A-Za-z_][A-Za-z0-9_.\-]{0,64}="#
            + #"|&(?:amp|lt|gt|quot|apos|nbsp|szlig|[AOUaou]uml|#[0-9A-Fa-fx]{1,8});"#)
    /// A variable, substitution or placeholder inside a value.
    private static let reference = try! NSRegularExpression(
        pattern:
            #"\$\$?+\{[^{}]{0,128}+\}|\$\$?+\([^()]{0,128}+\)|\{\{[^{}]{0,128}+\}\}|<[^<>]{0,128}+>"#
            + #"|\$\$?+(?:[A-Z_][A-Z0-9_]*+|[a-z_][a-z0-9_]*+)(?![A-Za-z0-9_])"#)
    /// Two names without a separator: `$ecure$ystem`.
    private static let adjacentNames = try! NSRegularExpression(
        pattern: #"\$[A-Za-z0-9_]+\$\$?[A-Za-z_]"#)
    /// A call on something: `.name(`.
    private static let memberCall = try! NSRegularExpression(
        pattern: #"\.[A-Za-z_][A-Za-z0-9_]{0,128}+\("#)
    /// A `)` that runs straight into a word, which code does not write.
    private static let parenthesisInWord = try! NSRegularExpression(pattern: #"\)[A-Za-z0-9]"#)
    /// The start of a markup tag, up to the end of its name.
    private static let openingTag = try! NSRegularExpression(
        pattern: #"^<[A-Za-z][A-Za-z0-9:._\-]{0,64}+(?=>|\s)"#)
    /// How far on its line the closing tag of markup is looked for.
    private static let markupReach = 512
    /// What may follow a placeholder without being part of a value.
    static let trailingPunctuation: Set<Character> = [
        ".", ",", ";", ":", "!", "?", ")", "]", "}", ">", "\"", "'", "`", "\\",
    ]
    /// A rest behind a bracket placeholder that starts like this is the code around it.
    private static let restStarts: Set<Character> = ["&", "|", "<", ">", ")", "]", "}"]
    private static let brackets: [(open: String, close: Character, nesting: Character?)] = [
        ("${", "}", "{"), ("$${", "}", "{"), ("$(", ")", "("), ("$$(", ")", "("), ("{{", "}", "{"),
        ("<", ">", nil),
    ]
    /// How far a placeholder with spaces in it is followed on its line.
    private static let openPlaceholderReach = 256

    /// A key/value hint only counts when the value is not a placeholder, a call or an identifier.
    static func looksLikeSecretValue(_ value: Substring) -> Bool {
        if isPlaceholder(value) || looksLikeCode(value) && !isUnopenedInQuotes(value) {
            return false
        }
        if isMessageOrCodeValue(value) || isCodeShape(value) { return false }
        if isMemberAccess(value) || isVariablePath(value) { return false }
        if isPlaceholderName(value) || isComposedOfReferences(value) || isMarkup(value) {
            return false
        }
        let text = String(value)
        let mayBeIdentifier = text.utf8.allSatisfy {
            ASCIISet.dotted.contains($0) || $0 <= 0x20 || $0 >= 0x80
        }
        let isIdentifier =
            mayBeIdentifier
            && identifierLike.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
                != nil
        if isIdentifier, !value.contains(where: \.isNumber) { return false }
        // The length first: it reads twelve characters, the other tests the whole value.
        return !value.dropFirst(11).isEmpty || value.contains(where: \.isNumber)
            || value.contains(where: \.isUppercase)
    }

    /// Whether the bytes of `value` read like code, an address or a sequence.
    static func isCodeShape(_ value: Substring) -> Bool {
        let before = value.base.utf8[..<value.startIndex].last
        let isQuoted = before == UInt8(ascii: "\"") || before == UInt8(ascii: "'")
        return value.utf8.withContiguousStorageIfAvailable {
            SecretCodeShape.isCode($0[...], isQuoted: isQuoted)
        } ?? false
    }

    /// Whether the whole value stands for a secret instead of being one.
    static func isPlaceholder(_ value: Substring) -> Bool {
        if isSingleQuotedLiteral(value) || isDollarAndNumber(value) { return false }
        if let first = value.first, "$%".contains(first),
            let rest = rest(of: String(value), behind: environmentVariable),
            !isEmphasised(rest) && rest.allSatisfy(trailingPunctuation.contains)
                || isURLHost(rest, behind: value)
        {
            return true
        }
        // Only these characters start a word or variable placeholder.
        if let first = value.first, "$pPcCeEnNyY".contains(first) {
            let pattern = first == "$" ? variablePlaceholder : wordPlaceholder
            // All words but `your_…` have a fixed length, so the start of a long value will do.
            let head = "$yY".contains(first) ? value : value.prefix(16)
            if let behindHead = self.rest(of: String(head), behind: pattern) {
                let length = head.utf8.count - behindHead.utf8.count
                let rest = value[value.utf8.index(value.startIndex, offsetBy: length)...]
                // `$ecret123!` is as likely a password as a variable with punctuation.
                if !(first == "$" && isEmphasised(rest))
                    && rest.allSatisfy(trailingPunctuation.contains)
                    || isURLHost(rest, behind: value)
                {
                    return true
                }
            }
        }
        // Short markers start real passwords too, so less may follow them than a bracket.
        if let first = value.first, "{%#\\".contains(first),
            rest(of: String(value), behind: bracedPassword) == nil,
            let rest = rest(of: String(value), behind: templateMarker),
            rest.allSatisfy(trailingPunctuation.contains)
                || "&<".contains(rest.prefix(1)) && !isGluedPassword(rest, of: value)
                || isURLHost(rest, behind: value)
        {
            return true
        }
        guard let bracket = brackets.first(where: { value.hasPrefix($0.open) }) else {
            return false
        }
        var depth = 0
        var index = value.index(value.startIndex, offsetBy: bracket.open.count)
        while index < value.endIndex {
            let character = value[index]
            if character == bracket.nesting {
                depth += 1
            } else if character == bracket.close {
                if depth == 0 { break }
                depth -= 1
            }
            index = value.index(after: index)
        }
        guard index < value.endIndex else { return isOpenPlaceholder(value, bracket: bracket) }
        var rest = value[value.index(after: index)...]
        // `{{name}}` closes twice.
        if bracket.open == "{{" {
            guard rest.first == "}" else { return false }
            rest = rest.dropFirst()
        }
        return endsPlaceholder(rest, of: value)
    }

    private static func isDollarAndNumber(_ value: Substring) -> Bool {
        guard value.first == "$", rest(of: String(value), behind: dollarAndNumber) != nil else {
            return false
        }
        // Behind a quote and in front of a blank it begins a phrase, which is judged as a whole.
        let before = value.base[..<value.startIndex].unicodeScalars.last
        guard before == "\"" || before == "'", value.endIndex < value.base.endIndex else {
            return true
        }
        return !" \t".contains(value.base[value.endIndex])
    }

    private static func isEmphasised(_ rest: Substring) -> Bool {
        rest.contains { $0 == "!" || $0 == "?" }
    }

    /// Whether `rest`, behind a bracket or template placeholder, is not part of a value.
    private static func endsPlaceholder(_ rest: Substring, of value: Substring) -> Bool {
        if isURLHost(rest, behind: value) { return true }
        let remainder = rest.drop {
            trailingPunctuation.contains($0) && !restStarts.contains($0)
        }
        guard let next = remainder.first else { return true }
        return restStarts.contains(next) && !isGluedPassword(remainder, of: value)
    }

    /// `&Rest9abc` or `|Rest9abc` behind a placeholder: one word that mixes upper case, lower
    /// case and digits is the rest of a password, not the next parameter or command. In a query,
    /// `&` always starts the next parameter: `?password=<pw>&useTLSv1`.
    private static func isGluedPassword(_ rest: Substring, of value: Substring) -> Bool {
        guard let first = rest.first, "&|".contains(first) else { return false }
        let word = rest.dropFirst()
        return word.allSatisfy { $0.isLetter || $0.isNumber || "!?#*+-_@%^~".contains($0) }
            && word.contains(where: \.isUppercase) && word.contains(where: \.isLowercase)
            && word.contains(where: \.isNumber) && !matches(encodingFilter, rest)
            && !(first == "&" && isQueryParameter(value))
    }

    /// Whether `value` stands right behind the name of a query parameter.
    private static func isQueryParameter(_ value: Substring) -> Bool {
        let before = value.base[..<value.startIndex].unicodeScalars.suffix(100)
        return matches(queryParameter, Substring(String(String.UnicodeScalarView(before))))
    }

    /// Whether a string holds a `)` but no `(`, as in `"Sommer2024)"`: between quotes that is
    /// no code. Unquoted, it ends the arguments of a call, as it does between a quote that closes
    /// one string and one that opens the next: `"password="+userPwd)+"&a=1"`.
    private static func isUnopenedInQuotes(_ value: Substring) -> Bool {
        guard !value.contains("("), value.endIndex < value.base.endIndex,
            let quote = value.base[..<value.startIndex].last,
            value.base[value.endIndex] == quote
        else { return false }
        return closesString(inFrontOf: value) == false
    }

    /// A mask such as `***`, which hides a value instead of being one.
    static func isMask(_ value: Substring) -> Bool {
        let text = String(value)
        return mask.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Whether a name chain reads like code. Dots alone do not make it one: only an element
    /// (`a[i]`), an optional or forced step (`a?.b`, `a!.b`) or a forced result of a
    /// `password…` name.
    private static func isMemberAccess(_ value: Substring) -> Bool {
        // What a password could be as well counts as one: a value in quotes, one not named like
        // a variable (`Max.Power!`) or one with digits other than a small index.
        let before = value.base[..<value.startIndex].unicodeScalars.last
        guard value.utf8.contains(where: { "[!?".utf8.contains($0) }),
            let first = value.first, first.isLowercase || "_$@".contains(first),
            before != "\"", before != "'"
        else { return false }
        let text = String(value)
        let range = NSRange(text.startIndex..., in: text)
        guard memberAccess.firstMatch(in: text, range: range) != nil else { return false }
        let withoutIndices = text.replacingOccurrences(
            of: #"\[[0-9]{1,2}\]"#, with: "[]", options: .regularExpression)
        if withoutIndices.contains(where: \.isNumber) { return false }
        if ["[", "?.", "!."].contains(where: text.contains) { return true }
        // A final `!` ends many passwords (`iloveyou.Mom!`), so it marks code only on a name
        // that starts like the placeholder `password`: `passwordController.text!`.
        return text.hasPrefix("password") && text.contains(".")
            && text.reversed().drop { ")}]:".contains($0) }.first == "!"
    }

    /// Markup around a text, as in `<strong>required</strong>`: an opening tag whose closing tag
    /// follows on the same line.
    private static func isMarkup(_ value: Substring) -> Bool {
        guard value.first == "<",
            let match = rest(of: String(value.prefix(80)), behind: openingTag)
        else { return false }
        let name = value.prefix(80).dropLast(match.count).dropFirst()
        let line = value.base[value.startIndex...].prefix(markupReach).prefix { !$0.isNewline }
        return line.contains("</\(name)>")
    }

    private static func isVariablePath(_ value: Substring) -> Bool {
        // In single quotes `$ummer/2024` is a literal; `'$HOME/.config'` still reads as a path.
        if isSingleQuotedLiteral(value),
            value.dropFirst().prefix(while: { $0 != "/" }).contains(where: \.isLowercase)
        {
            return false
        }
        return value.first == "$" && rest(of: String(value), behind: variablePath) != nil
    }

    /// Whether a quoted value is code between two strings, as in `"mysql -p" + pw + " db"`: the
    /// quote in front of it closes a string and an operator or a space follows.
    static func isConcatenation(_ value: Substring) -> Bool {
        guard let first = value.first else { return false }
        if first == "\"" || first == "'" {
            let text = String(value)
            let range = NSRange(text.startIndex..., in: text)
            return nestedConcatenation.firstMatch(in: text, range: range) != nil
        }
        guard first.isWhitespace || "+.,&|".contains(first) else { return false }
        return closesString(inFrontOf: value) == true
    }

    /// Whether the quote right in front of `value` closes a string (true) or opens one (false);
    /// nil without such a quote or when its line starts out of reach.
    private static func closesString(inFrontOf value: Substring) -> Bool? {
        // Bytes, as a text full of such values reads this far for each of them.
        var before = value.base.utf8[..<value.startIndex].suffix(quoteReach)
        // Without the start of the line within reach, the parity of its quotes says nothing.
        var isLineStartSeen = before.startIndex == value.base.startIndex
        guard let quote = before.popLast(),
            quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'")
        else { return nil }
        var isOpen = false
        var isEscaped = false
        for byte in before {
            if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") {
                isOpen = false
                isLineStartSeen = true
            } else if byte == quote, !isEscaped {
                isOpen.toggle()
            }
            isEscaped = byte == UInt8(ascii: "\\") && !isEscaped
        }
        return isLineStartSeen ? isOpen : nil
    }

    /// A value with parentheses reads as code. It counts as a password only when a `)` runs
    /// straight into a letter or digit (`Ab3(x)Yz9kq`) and nothing else about it is a call or an
    /// expression.
    static func looksLikeCode(_ value: Substring) -> Bool {
        guard value.utf8.contains(where: { $0 == UInt8(ascii: "(") || $0 == UInt8(ascii: ")") })
        else { return false }
        // `(x)`, `\(x)`, `$(x)`, `[](x)`, `*(x)`.
        if value.drop(while: { "!&*+-~.[]\\$".contains($0) }).first == "(" { return true }
        let text = String(value)
        if holdsCall(text) { return true }
        let range = NSRange(text.startIndex..., in: text)
        return memberCall.firstMatch(in: text, range: range) != nil
            || parenthesisInWord.firstMatch(in: text, range: range) == nil
    }

    private static func holdsCall(_ text: String) -> Bool {
        // Next to characters outside ASCII, `(` may be a part of a longer character.
        guard text.utf8.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else {
            return ["()", "((", "func("].contains(where: text.contains)
        }
        // The latest bytes, of which the last five may be `func(`.
        var latest: UInt64 = 0
        for byte in text.utf8 {
            latest = latest << 8 | UInt64(byte)
            switch latest & 0xFFFF {
            case 0x2829, 0x2828: return true
            default: if latest & 0xFF_FFFF_FFFF == 0x66_756E_6328 { return true }
            }
        }
        return false
    }

    /// The part of the argument of `--password` that is judged. In quotes it is the whole value.
    /// Unquoted, the punctuation of help texts and prose does not count, and a path or a plain
    /// word (`PASSPHRASE`, `command-line`) is nothing to judge. With a digit, the punctuation is
    /// part of the value, as is the `!` behind a capitalised word (`Sommerzeit!`).
    static func passwordArgument(_ value: Substring) -> Substring {
        let before = value.base[..<value.startIndex].unicodeScalars.last
        if before == "\"" || before == "'" || isPlaceholder(value) { return value }
        var argument = value.drop { "([".contains($0) }
        while let last = argument.last, ".,;:!?)]}>…".contains(last) { argument.removeLast() }
        let isPath = ["/", "./", "../", "~/"].contains(where: argument.hasPrefix)
        let isWord = argument.allSatisfy { $0.isLetter || "-_/".contains($0) }
        let isExclaimed = value.last == "!" && argument.contains(where: \.isUppercase)
        if isPath || (isWord && !isExclaimed) { return argument.prefix(0) }
        let isPunctuated = isExclaimed || argument.contains(where: \.isNumber)
        guard isPunctuated else { return argument }
        let punctuation = value[argument.endIndex...].prefix { ".,;:!?…".contains($0) }
        return value[argument.startIndex..<punctuation.endIndex]
    }

    /// A quoted value is a string and an uppercase start is no identifier: `"PasswordSummer2024!"`
    /// and `Password.Welt2024!` are passwords, only `passwordHash2` reads as code.
    private static func isPlaceholderName(_ value: Substring) -> Bool {
        guard let first = value.first, "pcen".contains(first) else { return false }
        let before = value.base[..<value.startIndex].unicodeScalars.last
        if before == "\"" || before == "'" || before == "`" { return false }
        // Such a name holds nothing else. Most values do, which spares them the expressions.
        guard
            value.utf8.allSatisfy({
                ASCIISet.dotted.contains($0) || "?!,;:)]}".utf8.contains($0) || $0 <= 0x20
                    || $0 >= 0x80
            })
        else { return false }
        let text = String(value)
        return rest(of: text, behind: placeholderName) != nil
            && rest(of: text, behind: yearAndExclamation) == nil
    }

    /// Nothing but references and the separators between them: `${USER}:${PASS}`, `<id>/<key>`.
    static func isComposedOfReferences(_ value: Substring) -> Bool {
        guard let first = value.first, "$<{".contains(first), !isSingleQuotedLiteral(value),
            !isDollarAndNumber(value)
        else { return false }
        let text = String(value)
        // `$ecure$ystem` and `$$ecure$$ystem` are words, not two variables.
        if matches(adjacentNames, value) { return false }
        let between = reference.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        return between != text && between.allSatisfy { "-_.:/@,;+=|&\"'\\)]}".contains($0) }
    }

    /// At least one word of a quoted phrase mixes letters with digits or symbols, so prose such
    /// as a label or a hint does not count.
    static func looksLikeSecretPhrase(_ value: Substring) -> Bool {
        guard value.contains(where: \.isWhitespace), !isPlaceholder(value), !isVariablePath(value),
            !isMarkup(value)
        else { return false }
        let words = phraseWords(value)
        // The key/value rule would read a long first word as the whole value, so `$name` there
        // is as likely the start of a passphrase as a variable.
        if let first = words.first, startsWithName(first),
            !isConfigurationVariable(words, of: value),
            first.prefix(while: { !",;\"'".contains($0) }).count >= minimumValueLength
        {
            return true
        }
        return words.contains(where: isPasswordLikeWord)
    }

    /// Whether a quoted value holds `;` and looks like a secret as a whole: `"abc;defgh1234"`,
    /// which the key/value rule reads up to the `;` only. Lists of parameters and markup hold `;`
    /// as well.
    static func looksLikeValueWithSemicolon(_ value: Substring) -> Bool {
        value.utf8.contains(UInt8(ascii: ";")) && !value.contains(where: \.isWhitespace)
            && !matches(parameterOrEntity, value) && !isPlaceholder(value.prefix { $0 != ";" })
            && !isConcatenation(value) && looksLikeSecretValue(value)
    }

    /// `$name` or `$$name`, as opposed to `${…}`, `$(…)` and `$1`.
    private static func startsWithName(_ value: Substring) -> Bool {
        guard value.first == "$" else { return false }
        var name = value.dropFirst()
        if name.first == "$" { name = name.dropFirst() }
        return name.first.map { $0.isLetter || $0 == "_" } ?? false
    }

    /// An opening single quote with the user in front of a password: `'admin:`,
    /// `'postgres://admin:`.
    private static let quotedUser =
        #"'(?:[A-Za-z][A-Za-z0-9+.\-]{0,31}://)?[^\s'"/:]{0,128}:$"#

    /// Whether `value` is a `$name` in single quotes, which a shell takes literally: right behind
    /// the quote, or behind `'user:` or `'scheme://user:`. The character behind it tells an
    /// opening quote from one that closes a string in front of a variable, as in
    /// `'Bearer '$TOKEN`. Within double quotes the shell expands the name after all, as in
    /// `sh -c "mysql -p'$PW'"`. The quotes of `IDENTIFIED BY '…'` are SQL, not shell, so they
    /// say nothing.
    private static func isSingleQuotedLiteral(_ value: Substring) -> Bool {
        guard startsWithName(value), value.endIndex < value.base.endIndex,
            let last = value.base[..<value.startIndex].unicodeScalars.last
        else { return false }
        let following = value.base[value.endIndex]
        // Every `$` value comes here several times, so the two characters around it decide first:
        // the rest copies and searches what stands in front. `$` in `quotedUser` also matches in
        // front of a final line break.
        let isPossible =
            last == "'"
            ? "',;\"".contains(following)
            : (last == ":" || last.properties.isWhitespace) && "'@".contains(following)
        guard isPossible, !isInExpandingString(value) else { return false }
        var before = value.base[..<value.startIndex].unicodeScalars.suffix(256)[...]
        guard last == "'" else {
            let opening = String(String.UnicodeScalarView(before))
            guard let user = opening.range(of: quotedUser, options: .regularExpression) else {
                return false
            }
            // In a URL, the host follows the password.
            return following == "'" || (following == "@" && opening[user].contains("://"))
        }
        before.removeLast()
        let statement = String(String.UnicodeScalarView(before)).lowercased()
        return statement.range(
            of: identifiedByPattern + #"(?:\s+password)?\s*[\\']*$"#,
            options: .regularExpression) == nil
    }

    /// Whether the single quote in front of `value` stands within a string in double quotes.
    private static func isInExpandingString(_ value: Substring) -> Bool {
        let before = value.base.utf8[..<value.startIndex].suffix(256)
        guard let quote = before.lastIndex(of: UInt8(ascii: "'")) else { return false }
        return openQuote(at: quote, in: value.base) == UInt8(ascii: "\"")
    }

    private static func rest(of text: String, behind pattern: NSRegularExpression) -> Substring? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = pattern.firstMatch(in: text, range: range),
            let found = Range(match.range, in: text)
        else { return nil }
        return text[found.upperBound...]
    }

    /// `${VAR:-a b}`, `<your key>` and `$(cat file)` end at a space, before their closing bracket.
    private static func isOpenPlaceholder(
        _ value: Substring, bracket: (open: String, close: Character, nesting: Character?)
    ) -> Bool {
        let behind = value.base[value.endIndex...]
        if bracket.open == "<", behind.first != " ", behind.first != "\t" { return false }
        // Text full of open placeholders comes here often, and bytes are read much faster. In
        // front of a byte outside ASCII, a character may consist of more than one.
        var previous: UInt8 = 0
        for byte in behind.utf8.prefix(openPlaceholderReach) {
            if byte >= 0x80 {
                return behind.prefix(openPlaceholderReach).prefix { !$0.isNewline }
                    .contains(bracket.close)
            }
            if previous == bracket.close.asciiValue { return true }
            if (0x0A...0x0D).contains(byte) { return false }
            previous = byte
        }
        return behind.prefix(openPlaceholderReach).last == bracket.close
    }

    /// Whether `value` is the password of a URL and `rest` its `@host`, as in
    /// `https://x-access-token:${TOKEN}@github.com`, which the key/value rule reads as one value.
    private static func isURLHost(_ rest: Substring, behind value: Substring) -> Bool {
        rest.first == "@" && urlUser(before: value) != nil
    }

    /// Whether a URL password is a reference in quotes of its own, as in `"…:'${PASS}'@host"`,
    /// where the outer quotes let the shell expand it, or a command in backticks.
    static func isQuotedReference(_ value: Substring) -> Bool {
        guard let quote = value.first, "\"'`".contains(quote), value.count > 2, value.last == quote
        else { return false }
        if quote == "`" { return true }
        // A copy, so that the quotes around it do not make it a literal.
        let inner = Substring(String(value.dropFirst().dropLast()))
        return isPlaceholder(inner) || isComposedOfReferences(inner)
    }

    /// Whether a URL "password" is a port with a query or fragment behind a host:
    /// `https://example.com:443#team@b`, `https://host:8080?mail=a@b`. Without a host in front
    /// of the colon it cannot be one.
    static func isPortAndQuery(_ value: Substring) -> Bool {
        let text = String(value)
        guard rest(of: text, behind: port) != nil, let host = urlUser(before: value),
            !host.isEmpty
        else { return false }
        if rest(of: text, behind: portAndParameter) != nil { return true }
        return !host.contains("@") && (host.contains(".") || host.lowercased() == "localhost")
    }

    /// What stands between `://` and the `:` in front of `value`; nil outside a URL.
    private static func urlUser(before value: Substring) -> String? {
        var before = value.base[..<value.startIndex].unicodeScalars.suffix(256)[...]
        guard before.popLast() == ":" else { return nil }
        var user: [Unicode.Scalar] = []
        while let last = before.last, !"/ \t\n\"'".unicodeScalars.contains(last) {
            user.append(before.removeLast())
        }
        guard String(String.UnicodeScalarView(before.suffix(3))) == "://" else { return nil }
        return String(String.UnicodeScalarView(user.reversed()))
    }
}
