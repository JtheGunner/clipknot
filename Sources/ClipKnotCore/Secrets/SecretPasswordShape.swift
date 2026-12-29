/// Whether a word in a sentence or table looks like a password or key rather than like a word, a
/// name, a number or an address. The words around it have already announced a credential.
enum SecretPasswordShape {
    typealias Value = Slice<UnsafeBufferPointer<UInt8>>

    /// How clearly the text in front of the word announces a credential.
    enum Cue {
        /// `Passwort ist …`: what follows is the password.
        case password
        /// `Login: anna / …`: a password may follow, or anything else.
        case login
        /// `The API key is …`: long and random, or a hash that would mean nothing elsewhere.
        case key
        /// `PIN`: the header of a column of short numbers.
        case code
    }

    static func fits(_ value: Value, _ cue: Cue) -> Bool {
        if cue == .code { return (4...8).contains(value.count) && isNumber(value) }
        guard value.count >= 8, value.count <= 256 else { return false }
        let randomness = SecretRandomness(value)
        guard randomness.longestRepeat < 6, randomness.letters > 0 else { return false }
        if cue != .key, isUnspellable(value, randomness, inCode: cue == .login) { return true }
        // What the word looks like is read faster than what else it could be.
        return hasShape(value, randomness, cue) && !isOrdinary(value)
    }

    /// `R=T_7uWqkZBB4$m`, `TqRGWBNzJ`: so far from any word that it does not matter which code it
    /// would be. Only what holds a random part for good reason is left out.
    static func isUnspellable(_ value: Value, inCode: Bool) -> Bool {
        let randomness = SecretRandomness(value)
        return randomness.longestRepeat < 6 && isUnspellable(value, randomness, inCode: inCode)
    }

    /// Whether the value is one even though no word ties it to the name: letters nobody spells, or
    /// words with symbols between them. `VPN-Gateway2`, `team/csv2sql` and `mode=$1` are not.
    static func isUnmistakable(_ value: Value) -> Bool {
        guard value.count >= 8, value.count <= 256 else { return false }
        let randomness = SecretRandomness(value)
        guard randomness.longestRepeat < 6,
            value.lazy.filter({ $0 == UInt8(ascii: "$") }).count < 2 || randomness.digits < 6
        else { return false }
        return isUnspellable(value, randomness, inCode: true)
            || isMarkedPassword(value, randomness) && !isOrdinary(value)
    }

    private static func isUnspellable(
        _ value: Value, _ randomness: SecretRandomness, inCode: Bool
    ) -> Bool {
        guard !randomness.isHex, SecretSpelling(value).isRandom(inCode: inCode) else {
            return false
        }
        if randomness.digits < 2, NameWords(value).speakOfCredential { return false }
        return !isReference(value) && !isFileOrHost(value, isRandom: true)
            && !isMailAddress(value) && !isNumbered(value)
            && !SecretCodeShape.isSequence(value) && !isJoinedNames(value)
    }

    /// `VPN-Gateway2`, `exports.ZMQ_IPV6`: abbreviations have no spelling, so what surprises in
    /// them says nothing.
    private static func isJoinedNames(_ value: Value) -> Bool {
        let parts = value.split(omittingEmptySubsequences: false) { "-_.".utf8.contains($0) }
        return parts.count > 1
            && parts.allSatisfy { part in
                let name = part.prefix(while: ASCIISet.letters.contains)
                guard part[name.endIndex...].allSatisfy(ASCIISet.decimal.contains) else {
                    return false
                }
                let capitals = name.filter { $0 < 0x61 }.count
                return capitals == name.count && capitals < 7
                    || name.count > 2 && capitals == (name.first.map { $0 < 0x61 } == true ? 1 : 0)
            }
    }

    /// `https://…`, `/path`, `{{ … }}`, `$(…)`, `docs/x.md#…`: an address or a slot.
    private static func isReference(_ value: Value) -> Bool {
        guard let first = value.first else { return false }
        if "/{<~@".utf8.contains(first) { return true }
        // `MYSQL_DB=mysql`: the next setting.
        let name = value.prefix { $0 != UInt8(ascii: "=") }
        if name.count > 2, name.count < value.count,
            name.allSatisfy({ $0 >= 0x41 && $0 <= 0x5A || $0 == UInt8(ascii: "_") })
                || name.allSatisfy({ $0 >= 0x61 && $0 <= 0x7A || $0 == UInt8(ascii: "_") })
        {
            return true
        }
        // `&useTLSv1`: the next parameter of a link.
        if "&?".utf8.contains(first), value.dropFirst().allSatisfy(ASCIISet.word.contains) {
            return true
        }
        // `$VPN_USER`: a variable is written in one letter case.
        if first == UInt8(ascii: "$"), value.dropFirst().allSatisfy(ASCIISet.word.contains) {
            let hasLower = value.contains { $0 >= 0x61 && $0 <= 0x7A }
            let hasUpper = value.contains { $0 >= 0x41 && $0 <= 0x5A }
            if !hasLower || !hasUpper || !value.contains(where: ASCIISet.decimal.contains) {
                return true
            }
        }
        if value.contains(UInt8(ascii: "/")),
            !value.contains(where: { "!$%^&*".utf8.contains($0) })
        {
            return true
        }
        // `$pbkdf2-sha256$6400$…`: how a hash of a password is stored.
        if value.lazy.filter({ $0 == UInt8(ascii: "$") }).count > 2 { return true }
        var previous: UInt8 = 0
        for byte in value {
            if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "("),
                "$#%{(\\?!".utf8.contains(previous) || ASCIISet.letters.contains(previous)
            {
                return true
            }
            if byte == UInt8(ascii: "/"), previous == byte { return true }
            // `method=$1`
            if byte == UInt8(ascii: "$"), previous == UInt8(ascii: "=") { return true }
            previous = byte
        }
        return false
    }

    private static func hasShape(
        _ value: Value, _ randomness: SecretRandomness, _ cue: Cue
    ) -> Bool {
        switch cue {
        case .password:
            return isKey(value, randomness) || isWordsWithSymbols(value, randomness)
                || isRandom(randomness) || isWordChain(value, randomness)
        case .login:
            return isWordsWithSymbols(value, randomness)
                || !randomness.isHex && isRandom(randomness) && randomness.bitsPerCharacter >= 3.2
                    && !isTechnicalTerm(value)
        case .key:
            // Nobody issues a key with these; a password may hold them.
            return !value.contains(where: { "?#^\\".utf8.contains($0) }) && isKey(value, randomness)
        case .code:
            return false
        }
    }

    // MARK: - What a password looks like

    private static func isKey(_ value: Value, _ randomness: SecretRandomness) -> Bool {
        if randomness.isHex {
            return value.count >= 32 && randomness.digits > 3 && randomness.letters > 3
        }
        return value.count >= 16 && randomness.digits > 1 && randomness.bits >= 60
            && randomness.bitsPerCharacter >= 3.1
    }

    /// `kTd4WzF6hR3v`, `WXbNtHGGQZuK`: nothing a language would spell.
    private static func isRandom(_ randomness: SecretRandomness) -> Bool {
        if randomness.digits == 0 {
            let isMixed = randomness.upper > 1 && randomness.lower > 1
            return randomness.bitsPerCharacter >= (isMixed ? 3.2 : 3.5) && randomness.bits >= 34
        }
        return randomness.bits >= 34 && randomness.bitsPerCharacter >= 3
    }

    private static let passwordSymbols = ASCIISet("!#$%^&*+=~?@")

    /// `Saddle#Orbit2959!`, `Pickle2025-Garden27`: words made strong with symbols and digits.
    static func isWordsWithSymbols(_ value: Value, _ randomness: SecretRandomness) -> Bool {
        guard randomness.letters >= 4, randomness.digits >= 2 else { return false }
        if hasSymbolWithin(value) { return randomness.bits >= 26 }
        // `Winter-Tasse88!`: the mark behind a number is part of the password.
        let isMarked = value.last == UInt8(ascii: "!")
        return randomness.upper > 0 && randomness.lower > 0 && value.count >= 12
            && randomness.bits >= (isMarked ? 26 : 34) && !isTechnicalTerm(value)
    }

    /// A symbol people add to a password, not just the mark that ends a sentence.
    private static func hasSymbolWithin(_ value: Value) -> Bool {
        value.dropLast().contains(where: passwordSymbols.contains)
            || value.last.map { "#$%*&+=".utf8.contains($0) } ?? false
    }

    /// `Garden=Regen#423` as a value a name is assigned to in code or a file, where a call, an
    /// option or a link may stand just as well.
    static func isMarkedPassword(_ value: Value) -> Bool {
        isMarkedPassword(value, SecretRandomness(value))
    }

    static func isMarkedPassword(_ value: Value, _ randomness: SecretRandomness) -> Bool {
        guard value.count >= 8, isWordsWithSymbols(value, randomness), hasSymbolWithin(value),
            !value.contains(where: { "/:,;(){}[]".utf8.contains($0) })
        else { return false }
        // `public_exponent=65537`, `user@host2`.
        let name = value.prefix { ASCIISet.dotted.contains($0) }
        let rest = value[name.endIndex...]
        guard let symbol = rest.first, "=@".utf8.contains(symbol) else { return true }
        return rest.dropFirst().contains(where: passwordSymbols.contains)
    }

    // MARK: - Short passwords

    /// `Test123`, `Ab12`, `4821`: too short to tell from a word by its look, so a clear label
    /// has to stand in front of it.
    static func isLabelled(_ value: Value) -> Bool {
        guard value.count >= 4, value.count <= 64 else { return false }
        if value.contains(UInt8(ascii: ")")) { return false }
        if isNumber(value) { return value.count <= 12 && !isYear(value) }
        // `type="password" data-value="…"`: the next attribute.
        if value.last == UInt8(ascii: "=") { return false }
        let randomness = SecretRandomness(value)
        guard randomness.letters > 0, randomness.longestRepeat < 6, !isTechnicalTerm(value) else {
            return false
        }
        // `!vault` is a tag, `user?.name` code.
        let isStrong =
            randomness.digits > 0
            || value.dropFirst().contains(where: { "!#$%^&*+=~@".utf8.contains($0) })
                && hasSymbolWithin(value.dropFirst())
        return isStrong && (isTwoWordsWithNumber(value) || !isOrdinary(value))
    }

    /// `tiger.Regen12`: a member of a variable has no number of two digits at its end.
    private static func isTwoWordsWithNumber(_ value: Value) -> Bool {
        let parts = value.split(omittingEmptySubsequences: false) { "-_.".utf8.contains($0) }
        guard parts.count == 2, parts[0].count > 2, parts[0].allSatisfy(ASCIISet.letters.contains)
        else {
            return false
        }
        let word = parts[1].prefix(while: ASCIISet.letters.contains)
        let number = parts[1][word.endIndex...]
        return word.count > 2 && (2...4).contains(number.count) && isNumber(number)
            && !NameWords(value).speakOfCredential
    }

    /// Whether brackets around a short value make it code or markup, as for any value behind a
    /// key: `login(password: Ab12)`, `<b>Ab12</b>`. The name itself may be the tag: `<Pass>Ab12`.
    static func isInCode(
        _ value: Range<Int>, behind nameEnd: Int, in bytes: UnsafeBufferPointer<UInt8>
    ) -> Bool {
        func isEnd(_ byte: UInt8) -> Bool { byte <= 0x20 || "\"',;".utf8.contains(byte) }
        var start = value.lowerBound
        while start > nameEnd, value.lowerBound - start < 64, !isEnd(bytes[start - 1]) {
            start -= 1
        }
        var end = value.upperBound
        while end < bytes.count, end - value.upperBound < 64, !isEnd(bytes[end]) { end += 1 }
        if bytes[start] == UInt8(ascii: "<") { return true }
        let around = bytes[start..<end]
        guard around.contains(where: { $0 == UInt8(ascii: "(") || $0 == UInt8(ascii: ")") }) else {
            return false
        }
        // `if (pin: 4821) {`
        if bytes[end...].prefix(3).contains(UInt8(ascii: "{")) { return true }
        // `Karte (PIN: 4821)`: the brackets hold label and value, and no name calls them.
        return around.contains(UInt8(ascii: "("))
            || bytes[value.upperBound..<end].contains { $0 != UInt8(ascii: ")") && $0 != 0x2E }
            || !opensRemark(before: nameEnd, in: bytes)
    }

    /// Whether the text in front of `end` holds a `(` behind a blank, not behind a name.
    private static func opensRemark(before end: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        var index = end
        while index > 0, end - index < 80 {
            index -= 1
            let byte = bytes[index]
            if byte == 0x0A || byte == UInt8(ascii: ")") { return false }
            if byte == UInt8(ascii: "(") {
                return index == 0 || bytes[index - 1] <= 0x20
            }
        }
        return false
    }

    static func isNumber(_ value: Value) -> Bool { value.allSatisfy(ASCIISet.decimal.contains) }

    static func isYear(_ value: Value) -> Bool {
        value.count == 4 && (value.starts(with: "19".utf8) || value.starts(with: "20".utf8))
    }

    /// What stands in front of the digits in the names of methods, types and variables.
    private static let termStems = NameWords.set(
        "sha md hash base oauth utf pbkdf argon http ipv win x aes hs rs es ps ed int uint float "
            + "varchar char nvarchar web pkcs latin iso tls ssl ntlmv wpa fido k s ec v p h level "
            + "version type string str arg param value step line col page field bcrypt scrypt "
            + "min max rsa ecdsa curve des rc hmac totp hotp saml ldap port key auth fa")
    /// What a number counts: `8-stellig`, `12chars`, `90days`.
    private static let units = NameWords.set(
        "stellig stellige stelliges zeichen chars characters character char digits digit min max "
            + "days day tage tagen h hours stunden mal bit bits byte bytes x px rem em ms s kb mb "
            + "th st nd rd fa minutes minuten months")

    /// `SHA256`, `OAuth2-Token`, `8-stellig`: only words and numbers that belong to them.
    private static func isTechnicalTerm(_ value: Value) -> Bool {
        let parts = value.split(whereSeparator: { !ASCIISet.alphanumeric.contains($0) })
        guard value.allSatisfy({ ASCIISet.dotted.contains($0) || "+|:".utf8.contains($0) }) else {
            return false
        }
        return parts.contains { part in
            let stem = part.prefix(while: ASCIISet.letters.contains)
            if !stem.isEmpty {
                let rest = part.dropFirst(stem.count)
                // `k0ala` is not the letter of a unit with a number.
                return !rest.isEmpty && (stem.count > 1 || isNumber(rest))
                    && termStems.contains(lower(stem))
            }
            let number = part.prefix { ASCIISet.decimal.contains($0) }
            let unit = part.dropFirst(number.count)
            if !unit.isEmpty { return units.contains(lower(unit)) }
            return parts.contains { units.contains(lower($0)) }
        }
    }

    static func isUnit(_ word: Value) -> Bool { units.contains(lower(word)) }

    private static func lower(_ word: Value) -> [UInt8] { word.map { $0 | 0x20 } }

    /// `garden-quartz-rocket-93`: three words or more and a number.
    private static func isWordChain(_ value: Value, _ randomness: SecretRandomness) -> Bool {
        let parts = value.split(whereSeparator: { "-_.".utf8.contains($0) })
        guard parts.count >= 4, let last = parts.last, last.count >= 2,
            last.allSatisfy(ASCIISet.decimal.contains)
        else { return false }
        return parts.dropLast().allSatisfy {
            $0.count >= 4 && $0.allSatisfy(ASCIISet.letters.contains)
        }
    }

    // MARK: - What it does not look like

    private static func isOrdinary(_ value: Value) -> Bool {
        SecretValueReader.standsForValue(value, inProse: true)
            || SecretCodeShape.isCode(value, isQuoted: false)
                && SecretRandomness(value).bitsPerCharacter < 3.4
            || value.last == UInt8(ascii: "}") && !value.contains(UInt8(ascii: "{"))
            // `${DB_PASS:-}@host`: the end of a variable.
            || value.starts(with: "-}".utf8)
            || isNameOfCredential(value) || value.first == UInt8(ascii: "+")
            || value.starts(with: "0x".utf8) || isAnchor(value)
            || isDottedNameOrOption(value) || isNumbered(value) || isVersionOrDate(value)
            || isFileOrHost(value)
            || isMailAddress(value)
    }

    /// `passwordHash2`, `refresh_token_2!`: a variable, while `Password123` is a password.
    private static func isNameOfCredential(_ value: Value) -> Bool {
        let name = value.last.map { "!?*".utf8.contains($0) } == true ? value.dropLast() : value
        guard name.allSatisfy(ASCIISet.word.contains) else { return false }
        let words = NameWords(name)
        return words.speakOfCredential
            && (words.count > 1 || !name.dropFirst().contains(where: ASCIISet.decimal.contains))
    }

    /// `Settings.tokens.duration.30-days`, `hash=hashlib.sha512`: names tied together.
    private static func isDottedNameOrOption(_ value: Value) -> Bool {
        let name = value.prefix { ASCIISet.dotted.contains($0) }
        if name.count == value.count {
            let parts = value.split(whereSeparator: { !ASCIISet.alphanumeric.contains($0) })
            return value.filter { $0 == UInt8(ascii: ".") }.count > 1
                && parts.allSatisfy { $0.count < 4 && isNumber($0) || SecretCodeShape.isName($0) }
        }
        return value[name.endIndex] == UInt8(ascii: "=") && name.count > 2
            && name.allSatisfy { $0 >= 0x61 && $0 <= 0x7A || $0 == UInt8(ascii: "_") }
            && SecretRandomness(value).bitsPerCharacter < 3.2
    }

    /// `docs/API.md#change_password`, `user_passwords#edit`: a place in a page or a method.
    private static func isAnchor(_ value: Value) -> Bool {
        guard let hash = value.firstIndex(of: UInt8(ascii: "#")) else { return false }
        if value[..<hash].contains(UInt8(ascii: "/")) { return true }
        return hash - value.startIndex > 2 && value.endIndex - hash > 3
            && value.allSatisfy { $0 >= 0x61 && $0 <= 0x7A || "_#".utf8.contains($0) }
    }

    /// `owner/project#2119`: an issue.
    static func isIssue(_ value: Value) -> Bool {
        let name = value.prefix { $0 != UInt8(ascii: "#") }
        return name.count < value.count - 1 && isNumber(value[name.endIndex...].dropFirst())
            && name.allSatisfy { $0 >= 0x61 && $0 <= 0x7A || "-_.".utf8.contains($0) }
    }

    /// `CLIPK-247`, `RE-2024-00123`, `DE8937040044…`: capitals and then only digits.
    private static func isNumbered(_ value: Value) -> Bool {
        let rest = value.drop { $0 >= 0x41 && $0 <= 0x5A || $0 == UInt8(ascii: "#") }
        return rest.allSatisfy { ASCIISet.decimal.contains($0) || "-_/.:#".utf8.contains($0) }
    }

    /// `v2.4.1-beta.3`, `2026-02-07T18:22:41Z`, `10.0.4.17:8080`.
    private static func isVersionOrDate(_ value: Value) -> Bool {
        let body = value.first == UInt8(ascii: "v") ? value.dropFirst() : value
        let digits = body.prefix { ASCIISet.decimal.contains($0) }
        guard !digits.isEmpty, digits.count <= 4 else { return false }
        let rest = body.dropFirst(digits.count)
        guard let separator = rest.first, ".-:/".utf8.contains(separator) else { return false }
        let next = rest.dropFirst().prefix { ASCIISet.decimal.contains($0) }
        let behind = rest.dropFirst(1 + next.count).first
        return !next.isEmpty && (behind.map { ".-:/+".utf8.contains($0) } ?? true)
    }

    /// `backup-2024.tar`, `db-prod-02.intern.example`: ends in a dot and a short word.
    private static func isFileOrHost(_ value: Value, isRandom: Bool = false) -> Bool {
        guard let dot = value.lastIndex(of: UInt8(ascii: ".")),
            value.allSatisfy({ ASCIISet.dotted.contains($0) || "/:".utf8.contains($0) })
        else { return false }
        let ending = value[(dot + 1)...].prefix { $0 != UInt8(ascii: ":") }
        guard (2...7).contains(ending.count), ending.allSatisfy({ $0 >= 0x61 && $0 <= 0x7A })
        else { return false }
        return isRandom && fileEndings.contains(Array(ending))
            || SecretRandomness(value).bitsPerCharacter < 3.4
    }

    /// What a file with a generated name ends in.
    private static let fileEndings = NameWords.set(
        "png jpg jpeg gif svg webp pdf zip tgz gz tar html js mjs css map json yml yaml xml txt "
            + "log md py rb go rs swift com net org io dev local internal")

    private static func isMailAddress(_ value: Value) -> Bool {
        guard let at = value.firstIndex(of: UInt8(ascii: "@")), at > value.startIndex else {
            return false
        }
        let domain = value[(at + 1)...]
        guard let dot = domain.lastIndex(of: UInt8(ascii: ".")),
            domain.allSatisfy(ASCIISet.dotted.contains)
        else { return false }
        let ending = domain[(dot + 1)...]
        return ending.count >= 2 && ending.allSatisfy(ASCIISet.letters.contains)
    }
}
