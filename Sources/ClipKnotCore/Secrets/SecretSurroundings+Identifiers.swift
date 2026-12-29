/// Random values that open nothing: the name in front says that they identify, sign or number
/// something.
extension SecretSurroundings {
    /// Whether the value at `range` identifies something. `document` is the text around it.
    func isIdentifier(_ range: Range<Int>, in document: SecretDocument) -> Bool {
        let value = bytes[range]
        guard value.count <= 512 else { return false }
        if isBadgeImage(range) || isAction(range) { return true }
        if value.starts(with: Self.certificate) || isNameOfVariable(value) { return true }
        if isSettingOfAnother(value) || isPublicForm(range) || isPath(range)
            || isBehindHost(range) || isOption(value)
        {
            return true
        }
        if isUnfinished(value) || isDrawing(value) || isNumberedType(value) { return true }
        if Self.isPasswordHash(value) || isPlaceToFill(value) { return true }
        let name = plainName(before: range.lowerBound)
        if Self.identifiers.contains(name) { return true }
        // AWS numbers a request with a `clientToken`; the `client_token` of Vault gives access.
        if name == Self.clientToken, !isBehindUnderscore(range.lowerBound) { return true }
        guard document.isLong || document.isCode else { return false }
        // In a short text it may be a password that begins with a variable.
        if isTemplate(value) { return true }
        guard !name.isEmpty else { return false }
        if Self.isUUID(value), Self.keysOfRecords.contains(name) { return true }
        return Self.endings.contains { name.count > $0.count && name.suffix($0.count) == $0[...] }
            && !Self.holds(any: Self.secretWords, in: name)
    }

    // MARK: - The name in front

    /// The name in front of `start` in small letters without `_` and `-`: `clienttoken` for
    /// `"clientToken": "`. Empty when no operator stands between them.
    func plainName(before start: Int) -> [UInt8] {
        var end = start
        var isAssigned = false
        while end > 0, start - end < 16, "\"' \t:=>([\\,".utf8.contains(bytes[end - 1]) {
            if ":=(,".utf8.contains(bytes[end - 1]) { isAssigned = true }
            end -= 1
        }
        guard isAssigned else { return [] }
        var from = end
        while from > 0, end - from < 48, ASCIISet.url.contains(bytes[from - 1]) { from -= 1 }
        // `accessToken.28=`
        if from < end, bytes[from..<end].allSatisfy(ASCIISet.decimal.contains) {
            while from > 0, end - from < 48, ASCIISet.dotted.contains(bytes[from - 1]) {
                from -= 1
            }
        }
        return bytes[from..<end].filter { $0 != 0x5F && $0 != 0x2D }.map {
            (0x41...0x5A).contains($0) ? $0 | 0x20 : $0
        }
    }

    private static let clientToken = Array("clienttoken".utf8)

    /// Whether the word in front of `start` follows an underscore.
    private func isBehindUnderscore(_ start: Int) -> Bool {
        let name = bytes[max(0, start - 24)..<start].reversed().drop {
            !ASCIISet.letters.contains($0)
        }
        return name.dropFirst(5).first == UInt8(ascii: "_")
    }

    /// Values that are made anew for every request, or that number a record. AWS calls the first
    /// ones tokens: they only keep a request from being carried out twice.
    private static let identifiers = NameWords.set(
        "changetoken clientrequesttoken idempotencytoken idempotencykey requesttoken "
            + "targetingkey userkey anonymouskey nodeid authid node sum blob sha sha1 sha256 "
            + "sha512 md5 commit revision digest checksum integrity etag nonce state issuer "
            + "audience cursor fileid roletoassume xhubsignature passwordhash passwordhashed "
            + "hashedpassword tokenhash minisignkey publickey pubkey sshkey hostkey sitekey "
            + "integritysha contenthash filehash uses secure "
            + "tokenid themetoken formbuildid publickeytoken oauthclientid xamzcredential")

    private static let endings = [
        "id", "ids", "uuid", "guid", "arn", "signature", "fingerprint", "digest", "checksum",
        "hash", "nonce", "etag", "issuer", "audience", "address", "sha", "sha256", "publickey",
    ]
    .map { Array($0.utf8) }

    /// `secret_id` is a password in spite of its end.
    private static let secretWords = ["secret", "token", "pass", "access", "key", "auth", "role"]
        .map { Array($0.utf8) }

    private static let keysOfRecords = NameWords.set(
        "key id uid ref entity object item user parent")

    private static func holds(any words: [[UInt8]], in name: [UInt8]) -> Bool {
        name.withUnsafeBufferPointer { holds($0[...], words) }
    }

    static func isUUID(_ value: Value) -> Bool {
        guard value.count == 36 else { return false }
        return value.enumerated().allSatisfy { offset, byte in
            [8, 13, 18, 23].contains(offset)
                ? byte == UInt8(ascii: "-") : ASCIISet.hex.contains(byte)
        }
    }

    // MARK: - Around the value

    private static let publicPages = ["/blob/", "/tree/", "/commit/", "/shared_invite/"]
        .map { Array($0.utf8) }

    /// The address of a file or commit on a site that shows code, or an invitation.
    func isPublicPage(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        return (value.starts(with: "http".utf8) || value.starts(with: "com/".utf8))
            && Self.holds(value.prefix(200), Self.publicPages)
    }

    private static let imageMarks = [".svg?", "/badge", "badge.", "shield"].map { Array($0.utf8) }

    /// `….svg?style=shield&circle-token=…`: the token shows the state of a build and nothing else.
    private func isBadgeImage(_ range: Range<Int>) -> Bool {
        guard range.lowerBound > 0, bytes[range.lowerBound - 1] == UInt8(ascii: "=") else {
            return false
        }
        var start = range.lowerBound
        while start > 0, range.lowerBound - start < 200, bytes[start - 1] > 0x20,
            !"\"'(<".utf8.contains(bytes[start - 1])
        {
            start -= 1
        }
        return bytes[start...].starts(with: "http".utf8)
            && Self.holds(bytes[start..<range.lowerBound], Self.imageMarks)
    }

    /// `uses: actions/checkout@8e8c…`: a step of a workflow, fixed to a commit.
    private func isAction(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        guard let sign = value.lastIndex(of: UInt8(ascii: "@")), value.endIndex - sign == 41,
            value[(sign + 1)...].allSatisfy(ASCIISet.hex.contains)
        else { return false }
        return value[..<sign].contains(UInt8(ascii: "/"))
    }

    // MARK: - The value

    private static let hashStarts = [
        "$2a$", "$2b$", "$2y$", "$argon2", "$apr1$", "$5$", "$6$", "{bcrypt}", "{SSHA", "{SHA",
        "pbkdf2_sha", "pbkdf2:sha", "scrypt:",
    ]
    .map { Array($0.utf8) }

    private static func isPasswordHash(_ value: Value) -> Bool {
        value.count >= 28 && hashStarts.contains(where: value.starts)
    }

    /// `OAUTH2_CLIENT_ID=` in a list of variables, `from-app=` where a quote cut the value off, or
    /// `color="token.background"`.
    private func isUnfinished(_ value: Value) -> Bool {
        guard let sign = value.firstIndex(of: UInt8(ascii: "=")), sign > value.startIndex else {
            return false
        }
        let name = value[..<sign]
        let rest = value[(sign + 1)...]
        guard Self.holdsOnlyNames(name), name.contains(where: { "-_".utf8.contains($0) }),
            name.allSatisfy({ ASCIISet.word.contains($0) || $0 == UInt8(ascii: "-") })
        else { return false }
        if rest.isEmpty || rest.first == UInt8(ascii: "\"") { return true }
        // `CLIENT_SITE=http` is a setting of its own.
        return !name.contains(where: ASCIISet.lowercase.contains)
            && rest.allSatisfy(ASCIISet.letters.contains) && Self.isCodeName(rest)
    }

    // MARK: - Other things

    /// `-----BEGIN CERTIFICATE` in Base64: what a server shows to everyone.
    private static let certificate = Array("LS0tLS1CRUdJTiBDRVJUSUZJQ0FURS".utf8)

    /// `@CF_API_TOKEN` stands for a variable, `jwa.A128CBC_HS256` is a constant of a package.
    private func isNameOfVariable(_ value: Value) -> Bool {
        func isCapital(_ name: Value) -> Bool {
            name.count > 4 && name.contains(0x5F)
                && name.allSatisfy {
                    (0x41...0x5A).contains($0) || $0 == 0x5F || ASCIISet.decimal.contains($0)
                }
        }
        if value.first == UInt8(ascii: "@") {
            return isCapital(value.dropFirst())
                && !value.contains(where: ASCIISet.decimal.contains)
        }
        guard let dot = value.firstIndex(of: UInt8(ascii: ".")) else { return false }
        return 2...12 ~= dot - value.startIndex && isCapital(value[(dot + 1)...])
            && value[..<dot].allSatisfy(ASCIISet.lowercase.contains)
    }

    /// `REDIS_HOST=127.0.0.1` in a list of variables: a setting whose name does not speak of a
    /// credential.
    private func isSettingOfAnother(_ value: Value) -> Bool {
        let name = value.prefix { (0x41...0x5A).contains($0) || $0 == 0x5F }
        return name.count > 5 && name.contains(0x5F)
            && value.dropFirst(name.count).first == UInt8(ascii: "=")
            && NameWords(name).strength() == .none
            && value.dropFirst(name.count + 1).allSatisfy {
                ASCIISet.dotted.contains($0) || ":'\"".utf8.contains($0)
            }
            && (value.count < name.count + 24
                // `anlaufstelle.settings.prod`; one long run may be random.
                || value.contains(UInt8(ascii: "."))
                    && Self.holdsOnlyNames(value.dropFirst(name.count + 1)))
    }

    private static let payments = ["EC-", "EC%2d", "PAY-", "PAYID-"].map { Array($0.utf8) }
    private static let publicForms = ["public.", "pid.", "sid.", "lid."].map { Array($0.utf8) }

    /// `k4.pid.…` and `v4.public.…` of PASETO: an identifier, a public key or signed text. The
    /// address of an account or contract, `0x` and 20 bytes, is known to everyone as well.
    private func isPublicForm(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        // The run may begin behind the last dot.
        let front = bytes[max(0, range.lowerBound - 10)..<range.lowerBound]
        if Self.publicForms.contains(where: { form in
            guard front.count >= form.count + 3, front.suffix(form.count).elementsEqual(form) else {
                return false
            }
            let mark = front.dropLast(form.count).suffix(3)
            return "kv".utf8.contains(mark[mark.startIndex])
                && ASCIISet.decimal.contains(mark[mark.startIndex + 1])
                && mark.last == UInt8(ascii: ".")
        }) {
            return true
        }
        if value.count == 42, value.starts(with: "0x".utf8) {
            return value.dropFirst(2).allSatisfy(ASCIISet.hex.contains)
        }
        // The number of a payment or checkout at PayPal.
        for start in Self.payments where value.starts(with: start) {
            let number = value.dropFirst(start.count).prefix { $0 != UInt8(ascii: "&") }
            return 17...24 ~= number.count
                && number.allSatisfy {
                    (0x41...0x5A).contains($0) || ASCIISet.decimal.contains($0)
                }
        }
        guard value.count > 20, let first = value.first, "kv".utf8.contains(first) else {
            return false
        }
        let rest = value.dropFirst()
        return rest.first.map(ASCIISet.decimal.contains) ?? false
            && rest.dropFirst().first == UInt8(ascii: ".")
            && Self.publicForms.contains(where: rest.dropFirst(2).starts)
    }

    /// `/data/.secret/api-key`: where the credential lies.
    private func isPath(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        guard value.first == UInt8(ascii: "/"), value.count <= 200,
            value.allSatisfy({ ASCIISet.dotted.contains($0) || $0 == UInt8(ascii: "/") })
        else { return false }
        let parts = value.split(separator: UInt8(ascii: "/"))
        return parts.count >= 3
            && (!value.contains(where: ASCIISet.decimal.contains)
                && value.allSatisfy { !(0x41...0x5A).contains($0) }
                || Self.holdsOnlyNames(value) && SecretRandomness(value).wordShare >= 0.6)
    }

    private static let publicMark = Array("public".utf8)

    /// `"cache.example.org-1:6NCH…="`: the public key of a cache of Nix with the name of its host.
    private func isBehindHost(_ range: Range<Int>) -> Bool {
        guard range.count == 44, range.lowerBound > 8, bytes[range.upperBound - 1] == 0x3D,
            bytes[range.lowerBound - 1] == UInt8(ascii: ":")
        else { return false }
        let front = bytes[max(0, range.lowerBound - 64)..<(range.lowerBound - 1)]
        let host = front.reversed().prefix { ASCIISet.dotted.contains($0) }.reversed()
        return host.contains(UInt8(ascii: "."))
    }

    /// `--module-type=none`, `HelmDeploy@0`
    private func isOption(_ value: Value) -> Bool {
        if value.starts(with: "--".utf8), let sign = value.firstIndex(of: UInt8(ascii: "=")) {
            return Self.holdsOnlyNames(value[..<sign]) && Self.isWeak(value[(sign + 1)...])
                && NameWords(value[..<sign]).strength() == .none
        }
        guard let sign = value.firstIndex(of: UInt8(ascii: "@")), value.endIndex - sign == 2,
            ASCIISet.decimal.contains(value[sign + 1])
        else { return false }
        let name = value[..<sign]
        return name.count > 5 && name.allSatisfy(ASCIISet.letters.contains)
            && name.filter { $0 < 0x61 }.count > 1 && Self.isCodeName(name)
    }

    private static let pen = Set("MmLlHhVvCcSsQqTtAaZz0123456789.-, ".utf8)

    /// `9v3H9v1h1v6H5v-6h1v-1H5V9c0-2.21`: the outline of an icon.
    private func isDrawing(_ value: Value) -> Bool {
        value.count >= 16 && value.allSatisfy(Self.pen.contains)
            && value.contains(where: ASCIISet.letters.contains)
            // An outline uses several commands.
            && Set(value.filter(ASCIISet.letters.contains).map { $0 | 0x20 }).count > 2
            // Hexadecimal digits hold some of the letters as well.
            && value.filter({ "HhVvMmLlZzSsQqTt".utf8.contains($0) }).count > 3
            && value.filter(ASCIISet.letters.contains).count * 3 < value.count * 2
            && !zip(value, value.dropFirst()).contains {
                ASCIISet.letters.contains($0) && ASCIISet.letters.contains($1) && $0 | 0x20 != 0x7A
            }
    }

    /// `SparkNotebookCredentialV2`
    private func isNumberedType(_ value: Value) -> Bool {
        guard value.count >= 16, let first = value.first, (0x41...0x5A).contains(first) else {
            return false
        }
        let name = value.reversed().drop(while: ASCIISet.decimal.contains).reversed()
        return value.count - name.count == 1 && name.last == UInt8(ascii: "V")
            && name.allSatisfy(ASCIISet.letters.contains)
            && Self.isCodeName(value.prefix(name.count - 1))
            && SecretRandomness(value.prefix(name.count - 1)).wordShare >= 0.65
    }

    /// `@ROOT_PASSWORD@`, `<~/.config/credentials.json`.
    private func isPlaceToFill(_ value: Value) -> Bool {
        guard let first = value.first, let last = value.last else { return false }
        if first == UInt8(ascii: "@"), last == first, value.count > 4 {
            return value.dropFirst().dropLast().allSatisfy {
                (0x41...0x5A).contains($0) || $0 == 0x5F || ASCIISet.decimal.contains($0)
            }
        }
        if value.starts(with: "<~/".utf8) { return true }
        // `sp=0x%016llx`
        if Self.holds(value, [Array("0x%".utf8)]) { return true }
        return false
    }

    /// `client-credential-${id}`
    private func isTemplate(_ value: Value) -> Bool {
        let marks = ["${", "$("].map { Array($0.utf8) }
        guard
            let open = value.indices.first(where: { index in
                marks.contains { value[index...].starts(with: $0) }
            })
        else { return false }
        // What stands in front of the slot is made of words; behind it anything may be cut off.
        let front = value[..<open]
        return front.isEmpty
            || !front.contains(where: ASCIISet.decimal.contains)
                && Self.parts(front).allSatisfy(Self.isCodeName)
    }
}
