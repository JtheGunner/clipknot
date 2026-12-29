/// Values that are none: the next name of a list, the name of a user, an expression of a program.
extension SecretSurroundings {
    /// Whether the position of `range`, or its form in a program, shows that no value stands there.
    func isPartOfCode(_ range: Range<Int>, in document: SecretDocument) -> Bool {
        let value = bytes[range]
        guard !value.isEmpty, value.count <= 256 else { return false }
        if isNextEntry(range) || isNameOfUser(range) || isBehindVerb(range)
            || isVariableOfShell(range) || isMarkedName(value) || isFileName(value)
            || isNumber(value) || isNameAgain(range, in: document) || isMemberOfObject(value)
            || isCommand(range) || isLabel(range) || isScript(range) || isBudget(range)
            || isProofOfDomain(range) || isRequirement(value)
            || isOtherSetting(range) || isStartOfRecord(value) || isBehindKeyType(range)
            || isPlaceOfRecord(value) || isPattern(value) || isTemplate(value)
            || Self.isAlgorithmName(value)
        {
            return true
        }
        guard document.isLong, document.isCode || document.isManual else { return false }
        return isPlaceInList(range) || isNumberedConstant(value) || isPieceOfProgram(value)
            || isNameWithNumber(value)
            || isShortText(value) || Self.isCounted(value) || isChoice(value)
            || Self.holds(value, Self.emphasis)
    }

    /// The name on the line below an empty one: `password:` and then `host: ""`, or a comment.
    private func isNextEntry(_ range: Range<Int>) -> Bool {
        var start = range.lowerBound
        while start > 0, " \t".utf8.contains(bytes[start - 1]) { start -= 1 }
        guard start > 0, bytes[start - 1] == 0x0A else { return false }
        var end = start - 1
        while end > 0, " \t\r".utf8.contains(bytes[end - 1]) { end -= 1 }
        guard end > 0, ":=".utf8.contains(bytes[end - 1]) else { return false }
        let value = bytes[range]
        if value.first == UInt8(ascii: "#") { return true }
        guard value.allSatisfy({ ASCIISet.dotted.contains($0) }),
            let sign = byte(at: range.upperBound), sign == UInt8(ascii: ":")
        else { return false }
        return byte(at: range.upperBound + 1).map { $0 <= 0x20 } ?? true
    }

    /// `CREATE USER 'app'@'localhost'`
    private func isNameOfUser(_ range: Range<Int>) -> Bool {
        guard range.lowerBound > 5, let quote = byte(at: range.upperBound),
            "'`\"".utf8.contains(quote),
            bytes[range.lowerBound - 1] == quote,
            byte(at: range.upperBound + 1) == UInt8(ascii: "@")
        else { return false }
        let front = bytes[..<(range.lowerBound - 1)].suffix(5).map { $0 | 0x20 }
        return front == Array("user ".utf8) || front.suffix(3) == Array("to ".utf8)
    }

    /// "to join a server, pass `NODE_URL2` as well": what is passed, not a password.
    private func isBehindVerb(_ range: Range<Int>) -> Bool {
        let front = bytes[..<range.lowerBound].suffix(7)
        return front.count == 7 && front.dropFirst().elementsEqual("pass `".utf8)
            && front.first == 0x20
    }

    private static let environment = Array("env".utf8)

    /// `ENV.delete('KRB5CCNAME')`, `os.getenv("PGPASS2")`
    private func isVariableOfShell(_ range: Range<Int>) -> Bool {
        guard range.lowerBound > 1, "'\"".utf8.contains(bytes[range.lowerBound - 1]),
            "([".utf8.contains(bytes[range.lowerBound - 2]),
            bytes[range].allSatisfy({
                (0x41...0x5A).contains($0) || $0 == 0x5F || ASCIISet.decimal.contains($0)
            })
        else { return false }
        let front = bytes[..<range.lowerBound].suffix(16).map { $0 | 0x20 }
        return front.withUnsafeBufferPointer { Self.holds($0[...], [Self.environment]) }
    }

    /// `*MISSING_VALUE*`, `|token_22|`, `!CHECK_ME!`: a name between two marks is filled in later.
    /// `X-Forwarded-*` stands for many names.
    private func isMarkedName(_ value: Value) -> Bool {
        guard value.count > 4, let first = value.first, let last = value.last else { return false }
        let inner = value.dropFirst().dropLast()
        if first == last, "*!#|%".utf8.contains(first), inner.contains(UInt8(ascii: "_")) {
            return inner.allSatisfy(ASCIISet.word.contains) && Self.holdsOnlyNames(inner)
        }
        return value.suffix(2).elementsEqual("-*".utf8)
            && value.dropLast().allSatisfy { ASCIISet.letters.contains($0) || $0 == 0x2D }
            && Self.holdsOnlyNames(value)
    }

    private static let fileEndings = [
        ".key", ".txt", ".json", ".pem", ".crt", ".cer", ".yaml", ".yml", ".conf", ".cfg", ".ini",
        ".toml", ".env", ".pub", ".gpg", ".asc", ".enc", ".zip", ".png", ".svg", ".html", ".xml",
        ".exe", ".msi", ".dmg", ".tar", ".tgz", ".gz", ".nupkg", ".sha512", ".sha256", ".pfx",
        ".p12", ".jks", ".csv", ".log", ".md", ".sh", ".ts", ".js", ".py", ".go",
    ]
    .map { Array($0.utf8) }

    /// `c:\\run\\aes.key`, `Data.Key.RSA.Encrypted.txt`: where the credential lies.
    private func isFileName(_ value: Value) -> Bool {
        guard value.count > 5, value.count <= 200 else { return false }
        // `icon.png?v8`
        let value = value.prefix { $0 != UInt8(ascii: "?") }
        guard let end = Self.fileEndings.first(where: { value.suffix($0.count).elementsEqual($0) })
        else { return false }
        let name = value.dropLast(end.count)
        return name.allSatisfy { ASCIISet.dotted.contains($0) || "/\\:~".utf8.contains($0) }
            && Self.parts(name).contains { $0.count > 2 && Self.isCodeName($0) }
    }

    /// `&core.Secret{`
    private func isStartOfRecord(_ value: Value) -> Bool {
        guard value.first == UInt8(ascii: "&"), value.last == UInt8(ascii: "{") else {
            return false
        }
        return value.dropFirst().dropLast().allSatisfy(ASCIISet.dotted.contains)
    }

    private static let keyTypes = ["ssh-rsa ", "ssh-ed25519 ", "ssh-dss ", "ecdsa-sha2-nistp256 "]
        .map { Array($0.utf8) }

    /// What OpenSSH puts into a file of keys that may log in.
    private func isBehindKeyType(_ range: Range<Int>) -> Bool {
        guard bytes[range].starts(with: "AAAA".utf8) else { return false }
        let front = bytes[..<range.lowerBound].suffix(20)
        return Self.keyTypes.contains { front.suffix($0.count).elementsEqual($0) }
    }

    /// `component/<UUID>/399`: the place of a record.
    private func isPlaceOfRecord(_ value: Value) -> Bool {
        guard value.count > 40, value.contains(UInt8(ascii: "/")) else { return false }
        let parts = value.split(separator: UInt8(ascii: "/"))
        return parts.contains(where: Self.isUUID)
            && parts.allSatisfy {
                Self.isUUID($0) || $0.allSatisfy(ASCIISet.decimal.contains) || Self.isCodeName($0)
            }
    }

    /// `1.25e-07`
    private func isNumber(_ value: Value) -> Bool {
        let digits = value.first.map { "+-".utf8.contains($0) } ?? false ? value.dropFirst() : value
        guard let first = digits.first, ASCIISet.decimal.contains(first), digits.count <= 32 else {
            return false
        }
        let whole = digits.drop(while: ASCIISet.decimal.contains)
        let rest =
            whole.first == UInt8(ascii: ".")
            ? whole.dropFirst().drop(while: ASCIISet.decimal.contains) : whole
        if rest.isEmpty { return !whole.isEmpty }
        guard rest.first.map({ $0 | 0x20 }) == UInt8(ascii: "e") else { return false }
        let power = rest.dropFirst()
        let exponent =
            power.first.map { "+-".utf8.contains($0) } ?? false ? power.dropFirst() : power
        // `12345678e9` may be the start of a hash.
        return 1...3 ~= exponent.count && exponent.allSatisfy(ASCIISet.decimal.contains)
            && (exponent.count < power.count || whole.count > rest.count)
    }

    /// `KEYSTORE_PASSWORD="KeystorePassword1"`: the name again, with at most a small number.
    /// `Passwort: Passwort12` in a note is a password all the same.
    private func isNameAgain(_ range: Range<Int>, in document: SecretDocument) -> Bool {
        let value = bytes[range]
        guard value.count >= 8, value.count <= 48 else { return false }
        let word = value.reversed().drop { ASCIISet.decimal.contains($0) || $0 == 0x21 }.reversed()
        guard value.count - word.count <= 3,
            word.allSatisfy({ ASCIISet.letters.contains($0) || "_-".utf8.contains($0) })
        else { return false }
        let plain = word.filter { !"_-".utf8.contains($0) }.map {
            (0x41...0x5A).contains($0) ? $0 | 0x20 : $0
        }
        guard plain.count >= 8 else { return false }
        // `APEX_LISTENER_PASSWORD="ApexPassword1"` leaves a word out.
        let words = NameWords(value.prefix(word.count))
        if words.count == 1, word.count < value.count, !document.isLong, !document.isCode {
            return false
        }
        return plain == plainName(before: range.lowerBound)
            || words.count > 1 && words.speakOfCredential
                && words.areAll(in: name(before: range.lowerBound))
    }

    /// `$wpdb->dbpassword`
    private func isMemberOfObject(_ value: Value) -> Bool {
        guard value.first == UInt8(ascii: "$"), Self.holds(value, [Array("->".utf8)]) else {
            return false
        }
        let name = value.dropFirst()
        return name.first.map(ASCIISet.letters.contains) ?? false
            && name.allSatisfy { ASCIISet.word.contains($0) || "->".utf8.contains($0) }
    }

    /// `$password = Read-Host "Password"`: a command of PowerShell and its arguments.
    private func isCommand(_ range: Range<Int>) -> Bool {
        let parts = bytes[range].split(separator: UInt8(ascii: "-"))
        guard parts.count == 2, byte(at: range.upperBound) == 0x20,
            byte(at: range.upperBound + 1).map({ "\"'-$(".utf8.contains($0) }) ?? false
        else { return false }
        return parts.allSatisfy { part in
            part.allSatisfy(ASCIISet.letters.contains) && part.count > 2
                && (0x41...0x5A).contains(part[part.startIndex]) && Self.isCodeName(part)
        }
    }

    /// `"settings.messenger.password": "Palavra-passe"`: what a program shows next to a field.
    private func isLabel(_ range: Range<Int>) -> Bool {
        guard range.lowerBound > 4, bytes[range.lowerBound - 1] == UInt8(ascii: "\""),
            byte(at: range.upperBound) == UInt8(ascii: "\""),
            bytes[range].allSatisfy({
                $0 >= 0x80 || ASCIISet.letters.contains($0) || "-' ".utf8.contains($0)
            })
        else { return false }
        var end = range.lowerBound - 1
        while end > 0, range.lowerBound - end < 5, " :".utf8.contains(bytes[end - 1]) { end -= 1 }
        guard end > 0, bytes[end - 1] == UInt8(ascii: "\"") else { return false }
        let name = bytes[..<(end - 1)].suffix(96).reversed().prefix { ASCIISet.dotted.contains($0) }
        return name.filter { $0 == UInt8(ascii: ".") }.count >= 2
    }

    /// `^[a-f0-9]{32}$`: the form of a value.
    private func isPattern(_ value: Value) -> Bool {
        guard value.contains(UInt8(ascii: "[")) else { return false }
        return value.indices.dropLast(3).contains { index in
            bytes[index] == UInt8(ascii: "]") && bytes[index + 1] == UInt8(ascii: "{")
                && ASCIISet.decimal.contains(bytes[index + 2])
                && value[(index + 2)...].first { !ASCIISet.decimal.contains($0) && $0 != 0x2C }
                    == UInt8(ascii: "}")
        }
    }

    /// `Router - ${user}`: words around the name of a variable.
    private func isTemplate(_ value: Value) -> Bool {
        guard value.contains(0x20) || value.first == UInt8(ascii: "`"),
            let sign = value.firstIndex(of: UInt8(ascii: "$")),
            byte(at: sign + 1) == UInt8(ascii: "{")
        else { return false }
        let name = value[(sign + 1)...].dropFirst().prefix { ASCIISet.dotted.contains($0) }
        return !name.isEmpty && byte(at: name.endIndex) == UInt8(ascii: "}")
    }

    private static let runners = ["npm ", "run ", "yarn "].map { Array($0.utf8) }

    /// `pnpm secrets:migrate-env`: the name of a script.
    private func isScript(_ range: Range<Int>) -> Bool {
        guard range.lowerBound > 0, bytes[range.lowerBound - 1] == UInt8(ascii: ":"),
            bytes[range].allSatisfy({ ASCIISet.lowercase.contains($0) || ":-".utf8.contains($0) })
        else { return false }
        var start = range.lowerBound - 1
        while start > 0, range.lowerBound - start < 40, ASCIISet.url.contains(bytes[start - 1]) {
            start -= 1
        }
        let front = bytes[..<start].suffix(5)
        return Self.runners.contains { front.suffix($0.count).elementsEqual($0) }
    }

    private static let limits = NameWords.set(
        "max min count limit output input prompt completion usage cost total")
    private static let modelTokens = NameWords.set("tokens")

    /// `maxOutputTokens: "…"` speaks of the tokens a model reads and writes.
    private func isBudget(_ range: Range<Int>) -> Bool {
        // A long random value is a key even there.
        guard bytes[range].allSatisfy({ $0 == 0x2D || ASCIISet.word.contains($0) }),
            bytes[range].filter(ASCIISet.decimal.contains).count <= 4
        else { return false }
        let name = name(before: range.lowerBound)
        return name.ends(in: Self.modelTokens) && name.holds(any: Self.limits)
    }

    private static let proofs = ["verification", "verify=", "-code:"].map { Array($0.utf8) }

    /// `google-site-verification=…` in the records of a domain, where everyone can read it.
    private func isProofOfDomain(_ range: Range<Int>) -> Bool {
        var start = range.lowerBound
        while start > 0, range.lowerBound - start < 80, bytes[start - 1] > 0x20,
            !"\"'`".utf8.contains(bytes[start - 1])
        {
            start -= 1
        }
        let head = bytes[range].prefix(40).prefix {
            ASCIISet.alphanumeric.contains($0) || "-_=:".utf8.contains($0)
        }
        let sign = head.firstIndex { "=:".utf8.contains($0) } ?? range.lowerBound
        guard start < range.lowerBound || sign > range.lowerBound else { return false }
        let front = bytes[start..<max(sign + (sign > range.lowerBound ? 1 : 0), range.lowerBound)]
        guard front.contains(UInt8(ascii: "-")), front.contains(where: { "=:".utf8.contains($0) })
        else { return false }
        return Self.holds(front, Self.proofs)
    }

    /// `mlflow[auth]>=3.16.0`: a package and the versions that will do.
    private func isRequirement(_ value: Value) -> Bool {
        guard let sign = value.firstIndex(where: { "<>=~!".utf8.contains($0) }),
            value.count <= 80
        else { return false }
        let version = value[sign...].drop { "<>=~!".utf8.contains($0) }
        guard version.startIndex - sign == 2, let first = version.first,
            ASCIISet.decimal.contains(first), version.contains(UInt8(ascii: "."))
        else { return false }
        return version.allSatisfy { ASCIISet.dotted.contains($0) || "*,<>=".utf8.contains($0) }
            && value[..<sign].allSatisfy {
                ASCIISet.dotted.contains($0) || "[],".utf8.contains($0)
            }
    }

    /// `"nextPageToken": "…"` marks a place in a list. Only in code and manuals: a short text may
    /// hold the token of somebody's list.
    private func isPlaceInList(_ range: Range<Int>) -> Bool {
        name(before: range.lowerBound).isPageToken
    }

    /// `routers.credentials-http.middlewares=redirect-to-https`: the last part of the name says
    /// what the value is, and that is no credential.
    private func isOtherSetting(_ range: Range<Int>) -> Bool {
        guard range.lowerBound > 0, "=:".utf8.contains(bytes[range.lowerBound - 1]),
            !bytes[range].contains(where: ASCIISet.decimal.contains),
            bytes[range].allSatisfy({ ASCIISet.letters.contains($0) || "-_".utf8.contains($0) }),
            Self.holdsOnlyNames(bytes[range])
        else { return false }
        let end = range.lowerBound - 1
        var start = end
        while start > 0, end - start < 80, bytes[start - 1] != UInt8(ascii: "."),
            ASCIISet.dotted.contains(bytes[start - 1])
        {
            start -= 1
        }
        guard start > 0, bytes[start - 1] == UInt8(ascii: ".") else { return false }
        let last = NameWords(bytes[start..<end])
        return last.count > 0 && last.strength() == .none
    }

    private static let count = [Array("1234567890".utf8), Array("abcdefghij".utf8)]

    /// `acme_1234567890`: nobody generates such a row.
    private static func isCounted(_ value: Value) -> Bool {
        value.count <= 40 && holds(value, count)
    }

    /// `3:a.shiftKey?2:4`, cut out of a longer choice.
    private func isChoice(_ value: Value) -> Bool {
        guard value.contains(UInt8(ascii: ":")), value.count <= 60,
            value.contains(UInt8(ascii: "?")) && value.contains(UInt8(ascii: "."))
                || value.filter({ $0 == UInt8(ascii: ".") }).count > 1
        else { return false }
        return value.allSatisfy { ASCIISet.word.contains($0) || "?:.!=()+".utf8.contains($0) }
            && Self.parts(value).contains { $0.count > 3 && Self.isCodeName($0) }
    }

    private static let algorithmWords = NameWords.set(
        "pkcs des aes rsa dsa sha hmac ecdsa ecdh eddsa ed x p secp gcm cbc ctr ccm siv kw ecb cfb "
            + "ofb oaep pss pbkdf scrypt bcrypt argon hkdf chacha poly salsa blowfish camellia "
            + "blake md rc rs es ps hs hex utf base crc keccak shake ripemd whirlpool curve prime "
            + "brainpool sk tls ssl dh kem xts gmac cmac with id insecure rsaes rsassa ede ietf")

    /// `pkcs8/3des`, `aes-256-gcm`, `RSA-OAEP-256`, `hmac_sha512`
    private static func isAlgorithmName(_ value: Value) -> Bool {
        guard value.count <= 40, value.filter(ASCIISet.decimal.contains).count <= 8,
            value.allSatisfy({ ASCIISet.dotted.contains($0) || $0 == UInt8(ascii: "/") })
        else { return false }
        var letters = 0
        for word in value.split(whereSeparator: { !ASCIISet.letters.contains($0) }) {
            guard algorithmWords.contains(word.map { $0 | 0x20 }) else { return false }
            letters += word.count
        }
        return letters >= 2
    }

    /// `my-token-123`, `hf_token_4`, `repoToken12`: a program that calls a value a token made it
    /// up.
    private func isNameWithNumber(_ value: Value) -> Bool {
        guard value.count <= 32, NameWords(value).speakOfCredential,
            value.allSatisfy({ ASCIISet.word.contains($0) || $0 == 0x2D })
        else { return false }
        let numbers = value.split { !ASCIISet.decimal.contains($0) }
        return numbers.count <= 1 && numbers.allSatisfy { $0.count <= 4 }
            && Self.parts(value).allSatisfy { part in
                let name = part.prefix(while: ASCIISet.letters.contains)
                return name.count <= 3 || SecretRandomness(name).wordShare >= 0.5
            }
    }

    /// `16 bytes AES-128`
    private func isShortText(_ value: Value) -> Bool {
        let words = value.split(separator: 0x20)
        return words.count >= 3
            && words.allSatisfy {
                $0.allSatisfy(ASCIISet.decimal.contains) || Self.isCodeName($0)
                    || Self.isAlgorithmName($0)
            }
    }

    /// The end of a cell of a table in a manual, with the stars of bold text.
    private static let emphasis = ["**|", "|**"].map { Array($0.utf8) }

    /// `K8S_TOKEN`, `RKE2_URL`: words in capitals with a small number in them.
    private func isNumberedConstant(_ value: Value) -> Bool {
        guard value.contains(UInt8(ascii: "_")), let first = value.first,
            ASCIISet.letters.contains(first)
        else { return false }
        var digits = 0
        var letters = 0
        for byte in value {
            if ASCIISet.decimal.contains(byte) {
                digits += 1
            } else if (0x41...0x5A).contains(byte) {
                letters += 1
            } else if byte != UInt8(ascii: "_") {
                return false
            }
        }
        let words = value.split(separator: UInt8(ascii: "_"))
        return digits <= 3 && letters >= 5 && letters >= digits * 3
            && words.contains { word in
                word.count >= 3 && word.allSatisfy(ASCIISet.letters.contains)
                    && SecretRandomness(word).wordShare >= 0.5
            }
    }

    private static let marks = [
        "){", ")return", "}{", "?o.", "=function", "=>", "{content:", "&&", "||", "===", "!==",
    ]
    .map { Array($0.utf8) }

    /// `cfg[key77]`, `list[~models.Item`, `:$emptyTokens`, `t)return{type:t`, `app.Cfg.Key`.
    private func isPieceOfProgram(_ value: Value) -> Bool {
        guard value.count <= 100 else { return false }
        if value.starts(with: "this.".utf8) || value.starts(with: "self.".utf8) {
            return value.allSatisfy { ASCIISet.word.contains($0) || $0 == UInt8(ascii: ".") }
        }
        if value.first == UInt8(ascii: "~"), value.contains(UInt8(ascii: ".")) {
            return Self.holdsOnlyNames(value)
        }
        if value.starts(with: ":$".utf8) { return Self.holdsOnlyNames(value.dropFirst(2)) }
        if Self.holds(value, Self.marks), value.contains(where: ASCIISet.letters.contains),
            Self.parts(value).allSatisfy({ $0.count <= 2 || Self.isCodeName($0) })
        {
            return true
        }
        let head = value.prefix { ASCIISet.dotted.contains($0) && $0 != UInt8(ascii: "-") }
        guard head.count > 1, let first = head.first, ASCIISet.letters.contains(first) else {
            return false
        }
        if head.count == value.count {
            let parts = value.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
            return parts.count >= 3 && value.allSatisfy { !ASCIISet.decimal.contains($0) }
                && parts.allSatisfy { !$0.isEmpty }
                && parts.contains { $0.count > 2 && Self.isCodeName($0) }
        }
        let rest = value.dropFirst(head.count)
        guard rest.first == UInt8(ascii: "["), rest.count > 2 else { return false }
        let inner = rest.dropFirst().filter { $0 != UInt8(ascii: "]") }
        return inner.allSatisfy { ASCIISet.dotted.contains($0) || "~'\"[]*".utf8.contains($0) }
            && Self.parts(rest).allSatisfy {
                $0.allSatisfy(ASCIISet.letters.contains) || Self.isCodeName($0)
                    || SecretNumberedNames.isNumbered($0)
            } && (Self.isCodeName(head) || Self.holdsOnlyNames(head))
    }
}
