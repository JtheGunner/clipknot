/// Random values that open nothing: the name in front says that they identify, sign or number
/// something, or everyone knows them because a specification prints them.
extension SecretSurroundings {
    /// Whether the value at `range` identifies something. `document` is the text around it.
    func isIdentifier(_ range: Range<Int>, in document: SecretDocument) -> Bool {
        let value = bytes[range]
        guard value.count <= 512 else { return false }
        if Self.isPrintedInSpecification(value) || isBadgeImage(range) || isAction(range) {
            return true
        }
        if isUnfinished(value) || isDrawing(value) || isNumberedType(value) { return true }
        if Self.isPasswordHash(value) || isTemplate(value) { return true }
        let name = plainName(before: range.lowerBound)
        if Self.identifiers.contains(name) { return true }
        guard !name.isEmpty, document.isLong || document.isCode else { return false }
        if Self.isUUID(value), Self.keysOfRecords.contains(name) { return true }
        return Self.endings.contains { name.count > $0.count && name.suffix($0.count) == $0[...] }
            && !Self.holds(any: Self.secretWords, in: name)
    }

    // MARK: - The name in front

    /// The name in front of `start` in small letters without `_` and `-`: `clienttoken` for
    /// `"clientToken": "`. Empty when no operator stands between them.
    private func plainName(before start: Int) -> [UInt8] {
        var end = start
        var isAssigned = false
        while end > 0, start - end < 16, "\"' \t:=>([\\,".utf8.contains(bytes[end - 1]) {
            if ":=(,".utf8.contains(bytes[end - 1]) { isAssigned = true }
            end -= 1
        }
        guard isAssigned else { return [] }
        var from = end
        while from > 0, end - from < 48, ASCIISet.url.contains(bytes[from - 1]) { from -= 1 }
        return bytes[from..<end].filter { $0 != 0x5F && $0 != 0x2D }.map {
            (0x41...0x5A).contains($0) ? $0 | 0x20 : $0
        }
    }

    /// Values that are made anew for every request, or that number a record. AWS calls the first
    /// ones tokens: they only keep a request from being carried out twice.
    private static let identifiers = NameWords.set(
        "clienttoken changetoken clientrequesttoken idempotencytoken idempotencykey requesttoken "
            + "targetingkey userkey anonymouskey nodeid authid node sum blob sha sha1 sha256 "
            + "sha512 md5 commit revision digest checksum integrity etag nonce state issuer "
            + "audience cursor fileid roletoassume xhubsignature passwordhash passwordhashed "
            + "hashedpassword tokenhash minisignkey publickey pubkey sshkey hostkey sitekey "
            + "integritysha contenthash filehash uses secure")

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

    /// The start and length of the values that OAuth 1.0 (RFC 5849), the documentation of Azurite
    /// and other specifications print. Half of the internet has copied them.
    private static let printed: [(start: [UInt8], count: Int)] = [
        ("dpf43f3p", 16), ("kd94hf93", 16), ("nnch734d", 16), ("pfkkdhi9", 16), ("hh5s93j4", 16),
        ("hdhd0244", 16), ("9djdj82h", 16), ("j49sk3j2", 12), ("kllo9940", 16), ("Eby8vdM0", 88),
    ]
    .map { (Array($0.0.utf8), $0.1) }

    static func isPrintedInSpecification(_ value: Value) -> Bool {
        let own = value.prefix { $0 != UInt8(ascii: "&") }
        return printed.contains { own.count <= $0.count && own.starts(with: $0.start) }
    }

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

    private static let pen = Set("MmLlHhVvCcSsQqTtAaZz0123456789.-, ".utf8)

    /// `9v3H9v1h1v6H5v-6h1v-1H5V9c0-2.21`: the outline of an icon.
    private func isDrawing(_ value: Value) -> Bool {
        value.count >= 16 && value.allSatisfy(Self.pen.contains)
            && value.contains(where: ASCIISet.letters.contains)
            // Hexadecimal digits hold some of the letters as well.
            && value.filter({ ".-".utf8.contains($0) }).count > 1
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

    /// `@ROOT_PASSWORD@`, `client-credential-${id}`, `<~/.config/credentials.json`.
    private func isTemplate(_ value: Value) -> Bool {
        guard let first = value.first, let last = value.last else { return false }
        if first == UInt8(ascii: "@"), last == first, value.count > 4 {
            return value.dropFirst().dropLast().allSatisfy {
                (0x41...0x5A).contains($0) || $0 == 0x5F || ASCIISet.decimal.contains($0)
            }
        }
        if value.starts(with: "<~/".utf8) { return true }
        // `sp=0x%016llx`
        if Self.holds(value, [Array("0x%".utf8)]) { return true }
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
