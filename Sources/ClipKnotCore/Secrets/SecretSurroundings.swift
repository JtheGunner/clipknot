/// Looks at a finding together with the code around it. Many values that stand behind the name of
/// a credential only name one: a variable, a type, a symbol, a regular expression, the words of a
/// sentence. The quotes, the operator in front and what follows tell them from a value.
struct SecretSurroundings {
    typealias Value = Slice<UnsafeBufferPointer<UInt8>>

    let bytes: UnsafeBufferPointer<UInt8>

    private static let longestName = 512

    /// Whether what stands at `range` is code or a word instead of a credential. `isPassword` says
    /// that a sentence or a table calls it one.
    func isHarmless(_ range: Range<Int>, isPassword: Bool) -> Bool {
        let value = bytes[range]
        guard let first = value.first else { return true }
        // Names are short, and the work on each finding stays the same in a text of any size.
        guard value.count <= Self.longestName else { return false }
        if isOpenDefault(range) || isWithinBlock(range) || isReference(range) { return true }
        if let password = passwordOfURL(range) { return isPlaceholderInURL(password) }
        if isPlaceholderOfUser(range) { return true }
        if isBadge(range) || isInResourceName(range) || isConcatenation(value) { return true }
        if isShortParameter(value) || isEscaped(value) { return true }
        if isCamelName(value) || isCoordinate(value) || isAdvisory(value) { return true }
        if isStringOfCode(value) || !isQuoted(range) && isOtherName(value) { return true }
        if isAlternation(value) || Self.isPublicKey(value) { return true }
        if isTechnicalName(value) || isForeignWord(value) || isNumbering(value, at: range) {
            return true
        }
        if holdsSlots(value) { return true }
        if first == UInt8(ascii: "$") { return isVariable(range) }
        return isQuoted(range)
            ? isWords(range) || isProse(range) : isCode(range, isPassword: isPassword)
    }

    // MARK: - Around the value

    func byte(at index: Int) -> UInt8? {
        bytes.indices.contains(index) ? bytes[index] : nil
    }

    private func isQuoted(_ range: Range<Int>) -> Bool {
        guard let before = byte(at: range.lowerBound - 1) else { return false }
        return "\"'`".utf8.contains(before)
    }

    /// The next byte on the line that is no blank; nil at its end.
    private func following(_ range: Range<Int>) -> UInt8? {
        var index = range.upperBound
        while let byte = byte(at: index), byte == 0x20 || byte == 0x09 { index += 1 }
        return byte(at: index).flatMap { $0 == 0x0A || $0 == 0x0D ? nil : $0 }
    }

    /// Whether `= value;`, `: value,` or `(value)` stands there as a language writes it. In a
    /// connection string (`Password=…;Database=…`) no blank stands in front of the value, and
    /// the next name follows the `;` at once.
    private func isStatement(_ range: Range<Int>) -> Bool {
        guard let before = byte(at: range.lowerBound - 1), " \t(".utf8.contains(before),
            let next = byte(at: range.upperBound), ";,)".utf8.contains(next)
        else { return false }
        var index = range.lowerBound - 1
        while let byte = byte(at: index), byte == 0x20 || byte == 0x09 { index -= 1 }
        guard let sign = byte(at: index), "=:(,>?".utf8.contains(sign) else { return false }
        guard let behind = byte(at: range.upperBound + 1) else { return true }
        return !ASCIISet.alphanumeric.contains(behind)
    }

    /// Whether a word follows on the line, as in a sentence or behind a command.
    private func goesOnInWords(_ range: Range<Int>) -> Bool {
        guard let blank = byte(at: range.upperBound), blank == 0x20,
            let next = following(range)
        else { return false }
        return next >= 0x80 || ASCIISet.alphanumeric.contains(next) || "-`".utf8.contains(next)
    }

    /// The name the value is assigned to: the last word in front of the operator.
    func name(before start: Int) -> NameWords {
        var end = start
        let limit = max(0, start - 24)
        while end > limit, !ASCIISet.word.contains(bytes[end - 1]) { end -= 1 }
        var from = end
        while from > 0, end - from < 64, ASCIISet.word.contains(bytes[from - 1]) { from -= 1 }
        return NameWords(bytes[from..<end])
    }

    // MARK: - Names

    /// Numbers that belong to the name of an algorithm, a type or a standard.
    private static let technicalNumbers = Set(
        ("1 2 3 4 8 16 20 32 64 128 160 192 224 256 384 448 512 521 1024 1305 2048 4096 25519 "
            + "509 2022 2019 3339 8601")
            .split(separator: " ").map { Array($0.utf8) })

    /// Whether letters and digits read as a name in code: words, with at most a small number or
    /// that of an algorithm in them.
    static func isCodeName(_ word: Value) -> Bool {
        var free = 0
        var groups = 0
        for group in word.split(whereSeparator: { !ASCIISet.decimal.contains($0) }) {
            groups += 1
            if !technicalNumbers.contains(Array(group)) { free += group.count }
        }
        guard free <= 2, groups <= 3 else { return false }
        // `pbkdf2`, `hmac256`
        if free == 0, groups == 1,
            algorithms.contains(word.filter(ASCIISet.letters.contains).map { $0 | 0x20 })
        {
            return true
        }
        let randomness = SecretRandomness(word)
        if randomness.letters <= 3 { return groups <= 1 }
        if randomness.pairs < 3 { return groups == 0 }
        return randomness.wordShare >= 0.5
    }

    /// `Ec2InstanceMetadata`, `V1SecretReference`: several words with a capital each and a small
    /// number between two of them.
    private func isCamelName(_ value: Value) -> Bool {
        let capitals = value.filter { (0x41...0x5A).contains($0) }.count
        guard value.count >= 14, (3...8).contains(capitals), let last = value.last,
            !ASCIISet.decimal.contains(last), value.allSatisfy(ASCIISet.alphanumeric.contains),
            value.contains(where: ASCIISet.decimal.contains), Self.isCodeName(value)
        else { return false }
        return zip(value, value.dropFirst()).allSatisfy { digit, next in
            !ASCIISet.decimal.contains(digit) || !ASCIISet.lowercase.contains(next)
        } && SecretRandomness(value).wordShare >= 0.65
    }

    /// `java-jwt:4.6.2`: a package and its version.
    private func isCoordinate(_ value: Value) -> Bool {
        guard let colon = value.lastIndex(of: UInt8(ascii: ":")) else { return false }
        let version = value[(colon + 1)...]
        return version.contains(UInt8(ascii: "."))
            && version.allSatisfy { ASCIISet.decimal.contains($0) || $0 == UInt8(ascii: ".") }
            && Self.holdsOnlyNames(value[..<colon])
    }

    private static let advisories = ["GHSA-", "CVE-", "CWE-"].map { Array($0.utf8) }

    private func isAdvisory(_ value: Value) -> Bool {
        value.count < 24 && Self.advisories.contains(where: value.starts)
    }

    private static let resourceName = Array("arn:".utf8)

    /// Whether the value is the rest of `arn:aws:secretsmanager:…`, the address of a resource.
    private func isInResourceName(_ range: Range<Int>) -> Bool {
        var start = range.lowerBound
        while start > 0, range.lowerBound - start < 64, bytes[start - 1] > 0x20,
            !"\"'`,=(".utf8.contains(bytes[start - 1])
        {
            start -= 1
        }
        return bytes[start..<range.upperBound].starts(with: Self.resourceName)
    }

    static func parts(_ value: Value) -> [Value] {
        value.split(whereSeparator: { !ASCIISet.alphanumeric.contains($0) })
    }

    /// Whether everything in `value` but its punctuation is a name.
    static func holdsOnlyNames(_ value: Value) -> Bool {
        let parts = parts(value)
        return !parts.isEmpty && parts.allSatisfy(isCodeName)
            && parts.contains { $0.count > 2 && $0.contains { !ASCIISet.decimal.contains($0) } }
    }

    static func holds(_ value: Value, _ marks: [[UInt8]]) -> Bool {
        value.indices.contains { index in
            marks.contains { value[index...].starts(with: $0) }
        }
    }

    // MARK: - Code

    private static let codeMarks = [
        "::", "->", "&.", "?.", "||", "&&", "=>", "){", "})", "}return",
    ]
    .map { Array($0.utf8) }
    private static let codeStarts = [
        "['", "[\"", "%w[", "%i[", "%w(", "%i(", "++", "--", "!!", "&", "*", "::<", "`$", "\\$",
    ]
    .map { Array($0.utf8) }

    private func isCode(_ range: Range<Int>, isPassword: Bool) -> Bool {
        let value = bytes[range]
        let first = value[value.startIndex]
        // The second colon of `Token::Name`, or a symbol of Ruby: `:tLBRACK`.
        if first == UInt8(ascii: ":"), isPath(value.dropFirst()),
            range.lowerBound > 0, bytes[range.lowerBound - 1] == first
        {
            return true
        }
        if first == UInt8(ascii: ":"), let next = value.dropFirst().first,
            ASCIISet.word.contains(next) || next == UInt8(ascii: "@")
        {
            return Self.isCodeName(value) || Self.holdsOnlyNames(value)
        }
        // `Aes256Gcm` behind two colons is part of a path, however its letters read.
        if range.lowerBound > 1, bytes[range.lowerBound - 1] == UInt8(ascii: ":"),
            bytes[range.lowerBound - 2] == UInt8(ascii: ":"), isPath(value)
        {
            return true
        }
        if isRegularExpression(value) || isStringLiteral(value) { return true }
        if isLiteral(value) || isMember(value, at: range) || isAddressInCode(value) { return true }
        if Self.codeStarts.contains(where: value.starts), Self.holdsOnlyNames(value) { return true }
        if first == UInt8(ascii: "!"), Self.holdsOnlyNames(value) {
            return isStatement(range) || value.contains(UInt8(ascii: "."))
                || following(range).map { "&|?".utf8.contains($0) } ?? false
        }
        if Self.holds(value, Self.codeMarks), Self.holdsOnlyNames(value) { return true }
        return isType(range) || isIdentifier(range, isPassword: isPassword) || isProse(range)
            || isUnion(value)
    }

    /// The rest of `Name::Other`.
    private func isPath(_ value: Value) -> Bool {
        guard let first = value.first, ASCIISet.letters.contains(first), value.count <= 64 else {
            return false
        }
        return value.allSatisfy { ASCIISet.word.contains($0) || $0 == UInt8(ascii: ":") }
            && SecretRandomness(value).digits <= 4
    }

    /// The start of a list: `[]string{"1234"}`, `[...]string{`, `{root:[[/…/`, `Token![=]`.
    private func isLiteral(_ value: Value) -> Bool {
        if value.starts(with: "[]".utf8) || value.starts(with: "[...]".utf8) {
            let type = value.drop { "[].*".utf8.contains($0) }
            let name = type.prefix { ASCIISet.dotted.contains($0) }
            return name.isEmpty || Self.isCodeName(name) || Self.holdsOnlyNames(name)
        }
        if value.first == UInt8(ascii: "{") {
            let name = value.dropFirst().prefix { ASCIISet.word.contains($0) }
            return name.count > 1 && value.dropFirst(name.count + 1).starts(with: ":[".utf8)
        }
        let name = value.prefix { ASCIISet.word.contains($0) }
        return name.count > 1 && value.dropFirst(name.count).starts(with: "![".utf8)
            && Self.isCodeName(name)
    }

    private static let selves = ["this.", "self.", "@"].map { Array($0.utf8) }

    /// `config.secret!`, `normalized.present?`, `info$client_secret`, `this.#link.token}`: a
    /// member of something else, with the mark some languages put behind it.
    private func isMember(_ value: Value, at range: Range<Int>) -> Bool {
        let name = value.reversed().drop { "!?})".utf8.contains($0) }.reversed()
        let own = value.prefix(name.count)
        guard !own.isEmpty, Self.holdsOnlyNames(own) else { return false }
        let isMarked = own.count < value.count
        if own.contains(UInt8(ascii: "$")), !own.contains(where: ASCIISet.decimal.contains),
            own.allSatisfy({ ASCIISet.word.contains($0) || $0 == UInt8(ascii: "$") })
        {
            return isStatement(range)
        }
        guard own.allSatisfy({ ASCIISet.dotted.contains($0) || "#@".utf8.contains($0) }) else {
            return false
        }
        if isMarked {
            // `Hallo.Welt!` is a password.
            return own.contains(UInt8(ascii: "_"))
                || own.contains(UInt8(ascii: "."))
                    && (value.last != UInt8(ascii: "!") || isStatement(range)
                        || NameWords(own).speakOfCredential)
                || value.last == UInt8(ascii: "?") && following(range) == UInt8(ascii: "&")
        }
        if Self.selves.contains(where: own.starts) { return true }
        // `pw->params.sha512_pbkdf2.salt,`
        return own.filter { $0 == UInt8(ascii: ".") }.count >= 2
            && (!own.contains(where: ASCIISet.decimal.contains)
                || own.contains(UInt8(ascii: "_"))
                    && byte(at: range.upperBound).map {
                        ",;)".utf8.contains($0)
                    } ?? false)
    }

    /// An address between backticks, whose password is looked at on its own.
    private func isAddressInCode(_ value: Value) -> Bool {
        value.first == UInt8(ascii: "`") && Self.holds(value, [Array("://".utf8)])
    }

    /// `/^[a-z]+$/`, also only its start, where the value was cut at a quote.
    private func isRegularExpression(_ value: Value) -> Bool {
        value.first == UInt8(ascii: "/")
            && value.dropFirst().contains { "[\\^(*{|".utf8.contains($0) }
    }

    /// The start of a string with a prefix, whose parts are references: `f"bearer {token}"`.
    private func isStringLiteral(_ value: Value) -> Bool {
        let prefix = value.prefix { "fFbBrRuU".utf8.contains($0) }
        guard (1...2).contains(prefix.count), let quote = value.dropFirst(prefix.count).first,
            "\"'".utf8.contains(quote)
        else { return false }
        return value.contains(UInt8(ascii: "{"))
    }

    /// `Type<Other>`, `Name['key']`, `pkg.Type{`, `Token![type]`, also cut off at a comma.
    private func isType(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        let head = value.prefix { ASCIISet.dotted.contains($0) || $0 == UInt8(ascii: "$") }
        guard head.count > 1, head.count < value.count, !head.contains(UInt8(ascii: "-")),
            Self.holdsOnlyNames(head)
        else { return false }
        let tail = value.dropFirst(head.count).drop { "!?".utf8.contains($0) }
        guard let bracket = tail.first, "[<{(".utf8.contains(bracket),
            tail.allSatisfy({
                ASCIISet.dotted.contains($0) || "[]<>{}()!?&*:'\"$|+".utf8.contains($0)
            })
        else { return false }
        let inner = Self.parts(tail)
        guard inner.allSatisfy(Self.isCodeName) else { return false }
        // `Geheim[Welt]` on its own is as likely a password.
        return inner.count != 1 || isStatement(range)
            || tail.contains { "<{('\"&*".utf8.contains($0) } || tail.last != UInt8(ascii: "]")
    }

    /// `refresh_token_2`, `goodSecret3`: a name that speaks of a credential itself, that stands
    /// where code has a variable, or that the text uses elsewhere as well.
    private func isIdentifier(_ range: Range<Int>, isPassword: Bool) -> Bool {
        let value = bytes[range]
        guard !ASCIISet.decimal.contains(value[value.startIndex]),
            value.allSatisfy({ ASCIISet.word.contains($0) || $0 == UInt8(ascii: ".") }),
            Self.holdsOnlyNames(value)
        else { return false }
        if isConstant(value) { return true }
        let isLabelled =
            isPassword || value.count >= 6 && name(before: range.lowerBound).namesPassword
        if isLabelled, isWordWithNumber(value) { return false }
        return isStatement(range) || isUsedElsewhere(range)
    }

    /// `garten42`: what people choose for a password. The name of a variable speaks of the
    /// credential it holds: `token2`, `dbPassword12`. `Passwort12` is a password itself.
    private func isWordWithNumber(_ value: Value) -> Bool {
        let digits = value.lazy.filter(ASCIISet.decimal.contains).count
        guard digits > 0 else { return false }
        let words = NameWords(value)
        return !words.speakOfCredential || digits > 1 && words.count == 1
    }

    /// `CONCEPT2_CLIENT_SECRET`
    func isConstant(_ value: Value) -> Bool {
        value.contains(UInt8(ascii: "_")) && !value.contains(where: ASCIISet.lowercase.contains)
            && NameWords(value).speakOfCredential
    }

    /// `Type|null`, `void|x86_fp80|index`.
    private func isUnion(_ value: Value) -> Bool {
        let parts = value.prefix { !"}>),".utf8.contains($0) }.split(separator: UInt8(ascii: "|"))
        return parts.count > 1 && parts.allSatisfy { $0.allSatisfy(ASCIISet.word.contains) }
            && parts.allSatisfy(Self.isCodeName)
    }

    private static let stringStarts = [".$", "String.raw`", ".*", "{\"", "[{", "[null", "ENC["]
        .map { Array($0.utf8) }

    /// `db-password:` in a list of settings, or `#API_KEY=` of a line that is commented out.
    private func isOtherName(_ value: Value) -> Bool {
        guard let last = value.last else { return false }
        if last == UInt8(ascii: ":") {
            return !value.contains(where: ASCIISet.decimal.contains)
                && value.dropLast().allSatisfy(ASCIISet.dotted.contains)
                && Self.holdsOnlyNames(value)
        }
        guard value.first == UInt8(ascii: "#") else { return false }
        let name = value.dropFirst().prefix {
            (0x41...0x5A).contains($0) || ASCIISet.decimal.contains($0) || $0 == 0x5F
        }
        return name.count > 4 && value.dropFirst(name.count + 1).first == UInt8(ascii: "=")
    }

    /// What follows the end of a string (`'Bearer '.$tokens[`), a raw string, or words with a line
    /// break between them.
    private func isStringOfCode(_ value: Value) -> Bool {
        if Self.stringStarts.contains(where: value.starts) { return true }
        return Self.holds(value, [Array("\\n".utf8)]) && Self.holdsOnlyNames(value)
            && !value.contains(where: ASCIISet.decimal.contains)
    }

    /// Three short words or more with a bar between them, as in a regular expression.
    private func isAlternation(_ value: Value) -> Bool {
        let parts = value.split(separator: UInt8(ascii: "|"))
        return parts.count > 2
            && parts.allSatisfy {
                $0.count <= 16 && ASCIISet.lowercase.contains($0[$0.startIndex])
                    && $0.allSatisfy(ASCIISet.word.contains)
            }
    }

    /// The end of one string and the start of the next: `` ` + secret + ` ``, `demo-again-` + id`.
    private func isConcatenation(_ value: Value) -> Bool {
        guard let first = value.first, let last = value.last else { return false }
        let inner = value.dropFirst().dropLast()
        if last == UInt8(ascii: "`"), first != last { return Self.holdsOnlyNames(value) }
        return "`\"'".utf8.contains(first) && first == last && inner.first == 0x20
            && inner.contains(UInt8(ascii: "+"))
    }

    /// The first word of a sentence or command: `App-level token`, `New-Object Net.…`.
    private func isProse(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        var index = range.lowerBound - 1
        while let byte = byte(at: index), " \"'".utf8.contains(byte) { index -= 1 }
        // On a command line the value stands right behind its option instead.
        guard index < range.lowerBound - 1, let sign = byte(at: index), "=:".utf8.contains(sign),
            value.contains(UInt8(ascii: "-"))
        else { return false }
        return goesOnInWords(range)
            && value.allSatisfy { ASCIISet.alphanumeric.contains($0) || $0 == UInt8(ascii: "-") }
            && !value.contains(where: ASCIISet.decimal.contains) && Self.holdsOnlyNames(value)
    }

    /// Whether the name at `range` stands in the text around it a second time.
    private func isUsedElsewhere(_ range: Range<Int>) -> Bool {
        let name = bytes[range]
        let from = max(0, range.lowerBound - Self.reach)
        let limit = min(bytes.count, range.upperBound + Self.reach) - name.count
        guard name.count > 3, from < limit,
            !SecretPasswordShape.isUnspellable(name, inCode: true)
        else { return false }
        // What a person or a generator chose may stand there twice without being a name.
        let mayRepeat =
            name.contains(where: ASCIISet.decimal.contains) && !NameWords(name).speakOfCredential
        let isMixed = mayRepeat && name.count >= 8 && SecretRandomness(name).digitChanges > 1
        for start in from...limit where bytes[start] == name[name.startIndex] {
            guard start != range.lowerBound,
                bytes[start..<(start + name.count)].elementsEqual(name)
            else { continue }
            let other = start..<(start + name.count)
            if mayRepeat, isSameLine(other, range) || isSetting(other, range) { continue }
            // `password2: …` repeats a password and uses no name.
            if isMixed, isRepeatedValue(other) { continue }
            let isWord =
                byte(at: start - 1).map { !ASCIISet.word.contains($0) } ?? true
                && byte(at: start + name.count).map { !ASCIISet.word.contains($0) } ?? true
            if isWord { return true }
        }
        return false
    }

    /// Whether the value stands alone behind another name of a credential, as whoever sets a
    /// password writes it twice.
    private func isRepeatedValue(_ range: Range<Int>) -> Bool {
        (byte(at: range.upperBound).map { $0 <= 0x20 || "\"',".utf8.contains($0) } ?? true)
            && name(before: range.lowerBound).endsWithPassword
    }

    /// `DB_USER=garten42` above `DB_PASSWORD=garten42`: settings may share a value, and neither
    /// uses the other.
    private func isSetting(_ other: Range<Int>, _ range: Range<Int>) -> Bool {
        guard range.count >= 6,
            byte(at: other.upperBound).map({ $0 <= 0x20 || "\"'".utf8.contains($0) }) ?? true
        else { return false }
        var index = other.lowerBound - 1
        while let byte = byte(at: index), " \t\"'".utf8.contains(byte) { index -= 1 }
        guard let sign = byte(at: index), "=:".utf8.contains(sign) else { return false }
        let name = name(before: range.lowerBound)
        return name.namesPassword || name.speakOfCredential
    }

    /// Whether the same text stands in front of both values on their lines, as when a setting or a
    /// message was copied twice.
    private func isSameLine(_ one: Range<Int>, _ other: Range<Int>) -> Bool {
        var distance = 1
        while distance <= 80 {
            let first = byte(at: one.lowerBound - distance)
            guard first == byte(at: other.lowerBound - distance) else { return false }
            if first == nil || first == 0x0A { return distance > 4 }
            distance += 1
        }
        return true
    }

    /// How far around a name its other uses are looked for.
    private static let reach = 4_096

    // MARK: - Variables

    /// `$accessToken`, `$this->token`, `$user,$key&format=json`. A password may start with `$` as
    /// well (`$ecret`), so the name has to speak of a credential, belong to a header or an
    /// assignment of code, or stand in the text a second time.
    private func isVariable(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        let name = value.dropFirst().prefix { ASCIISet.word.contains($0) }
        // Words with blanks between them are a passphrase, whatever the first one starts with.
        guard name.count > 1, !value.contains(0x20),
            Self.isCodeName(name) || Self.holdsOnlyNames(name)
        else {
            return false
        }
        let rest = value.dropFirst(name.count + 1)
        let isPlainRest = !rest.contains(where: ASCIISet.alphanumeric.contains)
        guard isPlainRest || Self.holdsOnlyNames(rest) else { return false }
        if rest.starts(with: "->".utf8) || rest.starts(with: "::".utf8) { return true }
        if SecretRandomness(name).digits < 3, NameWords(name).speakOfCredential { return true }
        if isBehindScheme(range.lowerBound) || isAssignedToVariable(range) { return true }
        return isUsedElsewhere(range.lowerBound..<(range.lowerBound + 1 + name.count))
    }

    private static let schemes = ["bearer", "basic", "token"].map { Array($0.utf8) }

    /// Whether `Bearer ` or another scheme of a header stands in front.
    private func isBehindScheme(_ start: Int) -> Bool {
        guard byte(at: start - 1) == 0x20 else { return false }
        let front = bytes[max(0, start - 7)..<(start - 1)].map { $0 | 0x20 }
        return Self.schemes.contains { front.suffix($0.count).elementsEqual($0) }
    }

    /// `$this->token = $value;`, `$user.Password = $value`.
    private func isAssignedToVariable(_ range: Range<Int>) -> Bool {
        var index = range.lowerBound - 1
        while let byte = byte(at: index), " \t=.".utf8.contains(byte) { index -= 1 }
        guard index < range.lowerBound - 1 else { return false }
        while let byte = byte(at: index), ASCIISet.word.contains(byte) || ".:->".utf8.contains(byte)
        {
            index -= 1
        }
        return byte(at: index) == UInt8(ascii: "$")
    }

    // MARK: - Words

    /// Quoted words that name a thing: `keyword.tag-structure`, `user-to-server`, `:http-version`.
    /// Behind the name of a password they may be a passphrase.
    private func isWords(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        let digits = value.filter(ASCIISet.decimal.contains).count
        guard digits <= 1,
            value.allSatisfy({
                ASCIISet.lowercase.contains($0) || ASCIISet.decimal.contains($0)
                    || ".:/@-_#+$".utf8.contains($0)
            }), Self.holdsOnlyNames(value)
        else { return false }
        // `keyword.tag-$1` holds a group of the expression it belongs to.
        if digits == 1, !value.contains(where: { ".:".utf8.contains($0) }) { return false }
        // `cafebabe:deadbeef` is a login.
        let isHex = value.allSatisfy { ASCIISet.hex.contains($0) || $0 == UInt8(ascii: ":") }
        if isHex { return false }
        if value.contains(where: { ".:/@#+".utf8.contains($0) }) { return true }
        return (2...3).contains(Self.parts(value).count)
            && !name(before: range.lowerBound).holds(any: Self.phrases)
    }

    private static let passwords = NameWords.set(
        "password passwd passwort kennwort passphrase pass pwd pw passcode")
    private static let phrases = NameWords.set(
        "password passwd passwort kennwort passphrase pass pwd secret pw passcode")

    /// A word with letters outside ASCII and nothing a password adds to it.
    private func isForeignWord(_ value: Value) -> Bool {
        let value = value.last == UInt8(ascii: ":") ? value.dropLast() : value
        let foreign = value.filter { $0 >= 0x80 }.count
        // A sentence may hold a small number: `6到20个字符`.
        if foreign * 2 > value.count, value.filter(ASCIISet.decimal.contains).count <= 6 {
            return true
        }
        return foreign > 0
            && value.allSatisfy { $0 >= 0x80 || ASCIISet.letters.contains($0) || $0 == 0x20 }
    }

    /// `aes128gcm`, `ecdsa-sha2-nistp256`, `HmacSHA384`, `A128CBC-HS256`.
    private static let algorithms = Set(
        ("a aes sha hmac rsa ecdsa ed x hs rs es ps gcm cbc ctr ccm kw gcmkw hmacsha hmacwithsha ecdh "
            + "ec p nistp curve ssh dss poly chacha pbes pbkdf xchacha sntrup openssh cert com v "
            + "rsassa pkcs oaep mgf siv wrap key jwk jws jwe md blake scrypt bcrypt argon id i d ripemd "
            + "secp r k t c aws sigv crypt pnb sect with and curvesha libssh org hkdf sm")
            .split(separator: " ").map { Array($0.utf8) })

    private func isTechnicalName(_ value: Value) -> Bool {
        if value.count <= 64, value.starts(with: "PBKDF2With".utf8) { return true }
        guard value.count <= 48,
            value.allSatisfy({ ASCIISet.dotted.contains($0) || "/@+".utf8.contains($0) })
        else { return false }
        var words = 0
        for word in value.split(whereSeparator: { !ASCIISet.letters.contains($0) }) {
            guard Self.algorithms.contains(word.map { $0 | 0x20 }) else { return false }
            words += word.count
        }
        return words >= 2
            && value.split(whereSeparator: { !ASCIISet.decimal.contains($0) })
                .allSatisfy { Self.technicalNumbers.contains(Array($0)) }
    }

    /// Object identifiers, versions, times and error codes: digits with dots or colons, or a
    /// number without quotes behind a name that does not speak of a password.
    private func isNumbering(_ value: Value, at range: Range<Int>) -> Bool {
        guard value.allSatisfy({ ASCIISet.decimal.contains($0) || ".:-TZ^|+".utf8.contains($0) })
        else { return false }
        if value.contains(where: { ".:|".utf8.contains($0) }) { return true }
        if value.count > 8, isSequence(value),
            !name(before: range.lowerBound).holds(any: Self.passwords)
        {
            return true
        }
        // Longer ones than a time in milliseconds are the keys of some services.
        guard !isQuoted(range), value.count <= 13, value.allSatisfy(ASCIISet.decimal.contains)
        else { return false }
        // A PIN is a number as well.
        let name = name(before: range.lowerBound)
        return name.speakOfCredential && !name.holds(any: Self.phrases)
    }

    /// `987654321`
    private func isSequence(_ value: Value) -> Bool {
        zip(value, value.dropFirst()).allSatisfy { first, second in
            abs(Int(first) - Int(second)) == 1
        }
    }

    // MARK: - Parameters and slots

    /// `foo&code=bar`: the parameter ends at the `&`, and what stands in front of it is too short
    /// or too plain for a value.
    private func isShortParameter(_ value: Value) -> Bool {
        guard let end = value.firstIndex(of: UInt8(ascii: "&")), end + 2 < value.endIndex else {
            return false
        }
        let rest = value[(end + 1)...]
        let name = rest.prefix { ASCIISet.word.contains($0) }
        guard !name.isEmpty, value.dropFirst(end + 1 - value.startIndex + name.count).first == 0x3D
        else { return false }
        let own = value[..<end]
        return own.count < 8
            || !own.contains(where: ASCIISet.decimal.contains)
                && Self.holdsOnlyNames(own)
    }

    /// Bytes written as escapes: `\x1b[04m`, `\u001d`.
    private func isEscaped(_ value: Value) -> Bool {
        var escapes = 0
        for index in value.indices.dropLast(2)
        where value[index] == UInt8(ascii: "\\") && "xu".utf8.contains(value[index + 1]) {
            escapes += 1
        }
        return escapes > 1 && escapes * 10 >= value.count
    }

    /// `{base}/connect`, `test-%d`, `${client}/auto/storage`: slots with only words between.
    private func holdsSlots(_ value: Value) -> Bool {
        var slots = 0
        var isCertain = value.contains { "/:=".utf8.contains($0) }
        var words: [UInt8] = []
        var index = value.startIndex
        while index < value.endIndex {
            let byte = value[index]
            if byte == UInt8(ascii: "{"),
                let close = value[index...].prefix(96).firstIndex(of: UInt8(ascii: "}")),
                let start = value[(index + 1)...close].first,
                ASCIISet.letters.contains(start) || "$_}".utf8.contains(start)
            {
                slots += 1
                // `{Summer2024}!` is a password, `{base}/x`, `{0}` and `{user.name}` are slots.
                let name = value[(index + 1)..<close]
                if name.isEmpty || name.contains(where: { "._$[(:".utf8.contains($0) }) {
                    isCertain = true
                }
                if let last = words.last, "$#".utf8.contains(last) { words.removeLast() }
                words.append(0x20)
                index = close + 1
            } else if let end = endOfReference(value, from: index) {
                slots += 1
                isCertain = isCertain || value.contains { "-_.".utf8.contains($0) }
                words.append(0x20)
                index = end
            } else if byte == UInt8(ascii: "%"), index + 1 < value.endIndex,
                "sdv@".utf8.contains(value[index + 1]),
                index + 2 == value.endIndex || !ASCIISet.alphanumeric.contains(value[index + 2])
            {
                slots += 1
                isCertain = true
                words.append(0x20)
                index += 2
            } else {
                words.append(byte)
                index += 1
            }
        }
        guard slots > 0, isCertain else { return false }
        return words.withUnsafeBufferPointer { words in
            !words.contains(where: ASCIISet.decimal.contains)
                && Self.parts(words[...]).allSatisfy(Self.isCodeName)
        }
    }

    /// Behind `%NAME%`, or behind `$NAME` between the parts of a value: `test-$RANDOM-password`.
    private func endOfReference(_ value: Value, from index: Int) -> Int? {
        let mark = value[index]
        guard mark == UInt8(ascii: "%") || mark == UInt8(ascii: "$") else { return nil }
        let name = value[(index + 1)...].prefix {
            (0x41...0x5A).contains($0) || $0 == UInt8(ascii: "_")
        }
        guard name.count > 2 else { return nil }
        let next = name.endIndex < value.endIndex ? value[name.endIndex] : nil
        if mark == UInt8(ascii: "%") { return next == mark ? name.endIndex + 1 : nil }
        let isApart = index == value.startIndex || !ASCIISet.alphanumeric.contains(value[index - 1])
        return isApart && next != 0x20 && next.map(ASCIISet.alphanumeric.contains) != true
            ? name.endIndex : nil
    }
}
