/// Random runs that are published on purpose or belong to something longer: the lines of an
/// encoded file, the parameters of a public key, fingerprints, versions, alphabets.
extension SecretSurroundings {
    /// Whether the random run at `range` opens nothing.
    func isPublished(_ range: Range<Int>) -> Bool {
        let run = bytes[range]
        if run.count <= 512, isDistinct(run) || isLabelled(run) || isVersion(run) || isAddress(run)
        {
            return true
        }
        return Self.isPublicKey(run) || isPasswordHash(range) || isDigest(range) || isFile(run)
            || isText(run) || isFingerprint(run) || isNameOfFile(range)
            || isPublicParameter(range) || isLineOfBlock(range)
            || isInPublicBlock(range)
    }

    /// `3B:C0:D1:D2:…`, also with `keyid:` in front.
    func isFingerprint(_ run: Value) -> Bool {
        let bytes = run.split(separator: UInt8(ascii: ":"))
        let pairs = bytes.filter { $0.count == 2 && $0.allSatisfy(ASCIISet.hex.contains) }
        return pairs.count >= 8 && bytes.count - pairs.count <= 1
    }

    private static let extensions = [
        ".js", ".css", ".chunk.", ".tar", ".tgz", ".zip", ".gz", ".trig", ".bin",
        ".mobileprovision", ".json", ".map", ".png", ".svg", ".html", ".min.",
    ]
    .map { Array($0.utf8) }

    /// `packs/application-e55f2aae30c07fb6d82a.js`: the file that a build or a cache wrote.
    private func isNameOfFile(_ range: Range<Int>) -> Bool {
        let rest = bytes[range.upperBound...]
        guard range.count <= 80,
            Self.extensions.contains(where: {
                rest.starts(with: $0)
                    && ($0.last == UInt8(ascii: ".")
                        || rest.dropFirst($0.count).first.map {
                            !ASCIISet.alphanumeric.contains($0)
                        } ?? true)
            })
        else { return false }
        var start = range.lowerBound
        while start > 0, range.lowerBound - start < 80, bytes[start - 1] > 0x20,
            !"\"'`(".utf8.contains(bytes[start - 1])
        {
            start -= 1
        }
        return bytes[start..<range.upperBound].contains(UInt8(ascii: "/"))
    }

    /// The header of a private key without the key, as code writes it to look for one.
    func isBareHeader(_ range: Range<Int>) -> Bool {
        // A header alone is a key that was copied in part.
        guard bytes.count > 200 else { return false }
        var length = 0
        for byte in bytes[range.lowerBound...].prefix(600) {
            length = ASCIISet.base64.contains(byte) ? length + 1 : 0
            if length >= 32 { return false }
        }
        return true
    }

    /// How a public key starts in Base64: the header names the algorithm and says it is public.
    private static let publicKeys = [
        "MIIBIjANBgkqhki", "MIICIjANBgkqhki", "MIIBojANBgkqhki", "MIGfMA0GCSqGSIb3",
        "MFkwEwYHKoZIzj0C", "MHYwEAYHKoZIzj0C", "MIGbMBAGByqGSM49", "MCowBQYDK2Vw", "MCowBQYDK2Vu",
        "MIGJAoGB", "MIIBCgKCAQE",
        // The same for SSH, where the name of the algorithm comes first.
        "AAAAB3NzaC1", "AAAAC3NzaC1", "AAAAE2VjZHNh", "AAAAIHNzaC1", "AAAAGnNrLX",
    ]
    .map { Array($0.utf8) }

    static func isPublicKey(_ value: Value) -> Bool {
        let key = value.lastIndex(of: UInt8(ascii: ":")).map { value[($0 + 1)...] } ?? value
        return publicKeys.contains(where: key.starts)
    }

    /// Every character only once: the alphabet of an encoder in any order. Those of 32 characters
    /// know one case only; a shorter mix of both cases is a key without a repeated character.
    private func isDistinct(_ run: Value) -> Bool {
        guard run.count >= 32 else { return false }
        if run.count < 50, run.contains(where: ASCIISet.lowercase.contains),
            run.contains(where: { (0x41...0x5A).contains($0) })
        {
            return false
        }
        var seen: Set<UInt8> = []
        return run.allSatisfy { seen.insert($0).inserted }
    }

    /// `__wbindgen_cast_4625c577ab2ec9ee`, `0xbd8a5c13_e522_…`: words and hexadecimal
    /// numbers.
    private func isLabelled(_ run: Value) -> Bool {
        // `ComposerStaticInit0bf5c8a9…`: the name of a generated class.
        let name = run.prefix { ASCIISet.letters.contains($0) || $0 == UInt8(ascii: "_") }
        if name.count >= 12, [16, 32, 40].contains(run.count - name.count),
            run[name.endIndex...].allSatisfy(ASCIISet.hex.contains), Self.holdsOnlyNames(name)
        {
            return true
        }
        let parts = run.split(whereSeparator: { "_-".utf8.contains($0) })
        // Some services issue keys that are a word and such a number, but not with these starts.
        guard parts.count > 1, run.first == UInt8(ascii: "_") || run.starts(with: "0x".utf8) else {
            return false
        }
        return parts.allSatisfy { part in
            let digits = part.starts(with: "0x".utf8) ? part.dropFirst(2) : part
            return digits.allSatisfy(ASCIISet.hex.contains)
                || !part.contains(where: ASCIISet.decimal.contains) && part.count <= 16
                    && Self.isCodeName(part)
        }
    }

    /// `0-20190425235716-9e5f4b9a998d`: a version of Go made of a time and a commit.
    private func isVersion(_ run: Value) -> Bool {
        let parts = run.split(whereSeparator: { "-/.".utf8.contains($0) })
        return zip(parts, parts.dropFirst()).contains {
            $0.count == 14 && $0.allSatisfy(ASCIISet.decimal.contains) && $1.count == 12
                && $1.allSatisfy(ASCIISet.hex.contains)
        }
    }

    private static let hashMarks = [
        "$2a$", "$2b$", "$2y$", "$argon2", "$pbkdf2", "pbkdf2_sha", "$5$", "$6$", "$apr1$",
        "$scrypt$",
    ]
    .map { Array($0.utf8) }

    /// The salt or the digest of a hashed password, which stands behind its marker without a gap.
    private func isPasswordHash(_ range: Range<Int>) -> Bool {
        var start = range.lowerBound
        while start > 0, range.lowerBound - start < 96, bytes[start - 1] > 0x20,
            !"\"'`".utf8.contains(bytes[start - 1])
        {
            start -= 1
        }
        let head = bytes[start..<range.upperBound].prefix(range.lowerBound - start + 16)
        return Self.hashMarks.contains { mark in
            head.indices.contains { head[$0...].starts(with: mark) }
        }
    }

    // MARK: - Forms of their own

    private static let encrypted = ["GCM,data:", ",iv:", ",tag:"].map { Array($0.utf8) }
    private static let digests = [
        "sha1-", "sha256-", "sha384-", "sha512-", "md5-", "h1:", "sha1:", "sha256:", "sha384:",
        "sha512:", "md5:", "/commit/", "/commits/", "/blob/", "/tree/", "/compare/", "blake3:",
        "sha1/", "sha256/", "#/",
    ]
    .map { Array($0.utf8) }

    /// `sha512-…==` of a lock file, `h1:…=` of Go, `/commit/8d64e9f5…`: the start says that a
    /// checksum follows.
    private func isDigest(_ range: Range<Int>) -> Bool {
        let front = bytes[max(0, range.lowerBound - 10)..<range.lowerBound]
        // `ENC[AES256_GCM,data:…,iv:…,tag:…]` is what an encrypted file of settings holds.
        if Self.encrypted.contains(where: { front.suffix($0.count).elementsEqual($0) }) {
            return true
        }
        // The database of MySQL marks the hash of a password this way.
        if range.count == 40, front.last == UInt8(ascii: "*") {
            return bytes[range].allSatisfy(ASCIISet.hex.contains)
        }
        return Self.isBehindPath(bytes[range]) || Self.holdsDigest(bytes[range])
            || isRestOfDigest(range)
            || Self.digests.contains { digest in
                bytes[range].starts(with: digest)
                    || front.suffix(digest.count).elementsEqual(digest)
            }
    }

    /// The part behind a `+` or `/` of `sha512-…+…==`.
    private func isRestOfDigest(_ range: Range<Int>) -> Bool {
        guard range.lowerBound > 0, "+/".utf8.contains(bytes[range.lowerBound - 1]) else {
            return false
        }
        var start = range.lowerBound
        while start > 0, range.lowerBound - start < 100, ASCIISet.base64.contains(bytes[start - 1])
        {
            start -= 1
        }
        let front = bytes[max(0, start - 7)..<start]
        return Self.digests.contains { front.suffix($0.count).elementsEqual($0) }
    }

    private static let folders = ["/commit/", "/commits/", "/avatar/", "/blob/", "/tree/"]
        .map { Array($0.utf8) }

    /// `hub/project/commits/936f4a97…`, where the run began within an address.
    private static func isBehindPath(_ run: Value) -> Bool {
        guard run.count <= 200, let slash = run.lastIndex(of: UInt8(ascii: "/")),
            run[(slash + 1)...].allSatisfy(ASCIISet.hex.contains)
        else { return false }
        return folders.contains { run[...slash].suffix($0.count).elementsEqual($0) }
    }

    /// `4.12/2973d150…/junit-4`: a file in a cache that is sorted by the hash of what it holds.
    private static func holdsDigest(_ run: Value) -> Bool {
        guard run.count <= 400 else { return false }
        let parts: [Value] = run.split(separator: UInt8(ascii: "/"))
        let ids = [Array("ids".utf8), Array("id".utf8)]
        return zip(parts, parts.dropFirst().dropLast()).contains { front, part in
            ([40, 64].contains(part.count) || part.count == 32 && ids.contains(Array(front)))
                && part.allSatisfy(ASCIISet.hex.contains)
        }
    }

    /// Addresses of chains (`0x` and 20 bytes, `cosmos1…`), pointers and constants (`0x` and at
    /// most 8 bytes), names a database gives (`FK_46C8B806DF9183C9`). A private key has 32 bytes.
    private func isAddress(_ run: Value) -> Bool {
        if run.starts(with: "0x".utf8) {
            let number = run.dropFirst(2)
            return (number.count <= 16 || number.count == 40)
                && number.allSatisfy(ASCIISet.hex.contains)
        }
        return Self.constraints.contains {
            run.starts(with: $0) && 16...40 ~= run.dropFirst($0.count).count
                && run.dropFirst($0.count).allSatisfy(ASCIISet.hex.contains)
        }
    }

    private static let constraints = ["FK_", "PK_", "UQ_", "IX_", "DF_", "CK_", "IDX_", "UNIQ_"]
        .map { Array($0.utf8) }

    /// How images, fonts, documents and archives start in Base64.
    private static let files = [
        "iVBORw0KGgo", "/9j/4", "R0lGODlh", "R0lGODdh", "UklGR", "PHN2Zy", "PD94bWwg", "JVBERi0",
        "d09GR", "d09GMg", "AAEAAAA", "T1RUTw", "UEsDBB", "AAABAAEA", "AGFzbQ",
    ]
    .map { Array($0.utf8) }

    /// The names of the parts of a PNG with the start of the packed data, at each of the three
    /// places they can have within Base64.
    private static let parts = ["lEQVR4", "JREFUe", "SURBVH", "ElFTkSu", "SUkVORK"]
        .map { Array($0.utf8) }

    private func isFile(_ run: Value) -> Bool {
        Self.files.contains(where: run.starts)
            || run.count <= 512
                && run.indices.contains { index in
                    "lJSE".utf8.contains(run[index])
                        && Self.parts.contains(where: run[index...].starts)
                }
    }

    /// Base64 of a text with blanks in it, such as a piece of a source map. `user:password` and
    /// JSON hold a colon or a quote.
    private func isText(_ run: Value) -> Bool {
        var bits: UInt32 = 0
        var count = 0
        var blanks = 0
        for (offset, character) in run.prefix(256).enumerated() {
            guard character != UInt8(ascii: "="), let value = Self.sextet(character) else {
                if character == UInt8(ascii: "=") { break }
                return false
            }
            bits = bits << 6 | UInt32(value)
            guard offset % 4 != 0 else { continue }
            let shift = 6 - 2 * (offset % 4)
            let byte = UInt8(truncatingIfNeeded: bits >> UInt32(shift))
            guard (0x20..<0x7F).contains(byte) || (0x09...0x0D).contains(byte) else { return false }
            if ":\"".utf8.contains(byte) || count == 0 && byte == UInt8(ascii: "{") { return false }
            count += 1
            if byte == 0x20 { blanks += 1 }
        }
        return count >= 8 && blanks > 0
    }

    private static let embedded = Array("base64,".utf8)

    /// Whether the whole run around a finding is a file: after `data:image/png;base64,`, with the
    /// start of one, or a text such as SVG.
    private func isEncodedFile(_ run: Value, at start: Int) -> Bool {
        if bytes[max(0, start - 7)..<start].elementsEqual(Self.embedded) || isFile(run) {
            return true
        }
        guard run.count > 120 else { return false }
        return (0..<4).contains { Self.isPrintable(run.dropFirst($0).prefix(128)) }
    }

    /// Whether Base64 holds text with blanks in it, but neither a private key nor JSON from its
    /// start on, as the key of an account comes in.
    private static func isPrintable(_ run: Value) -> Bool {
        var bits: UInt32 = 0
        var text: [UInt8] = []
        for (offset, character) in run.enumerated() {
            guard let value = sextet(character) else { return false }
            bits = bits << 6 | UInt32(value)
            guard offset % 4 != 0 else { continue }
            let byte = UInt8(truncatingIfNeeded: bits >> UInt32(6 - 2 * (offset % 4)))
            guard (0x20..<0x7F).contains(byte) || (0x09...0x0D).contains(byte) else { return false }
            text.append(byte)
        }
        return text.contains(0x20) && text.first != UInt8(ascii: "{")
            && !text.starts(with: "-----".utf8)
    }

    static func sextet(_ character: UInt8) -> UInt8? {
        switch character {
        case 0x41...0x5A: character - 0x41
        case 0x61...0x7A: character - 0x61 + 26
        case 0x30...0x39: character - 0x30 + 52
        case UInt8(ascii: "+"): 62
        case UInt8(ascii: "/"): 63
        default: nil
        }
    }

    // MARK: - Names in front

    /// Names of values everyone may read: the public numbers of a key, its identifier, a
    /// signature or challenge that is of use once.
    private static let publicNames = Set(
        ("n x y kid x5c x5t id nonce challenge signature fingerprint sub azp signaturevalue "
            + "x509certificate digestvalue certificate cert publickey clientid nodeid state uuid "
            + "versionid xamzid taskid datatarget ariacontrols secwebsocketkey postmantoken")
            .split(separator: " ").map { Array($0.utf8) })
    private static let publicMarks = ["SHA256:", "NodeID-", "nonce-", "_acme-challenge", "MD5:"]
        .map { Array($0.utf8) }

    func isPublicParameter(_ range: Range<Int>) -> Bool {
        var end = range.lowerBound
        let quote = Array("&quot;".utf8)
        while end > 0, range.lowerBound - end < 24 {
            if bytes[..<end].suffix(quote.count).elementsEqual(quote) {
                end -= quote.count
            } else if "\"' :=>[\\#".utf8.contains(bytes[end - 1]), range.lowerBound - end < 16 {
                end -= 1
            } else {
                break
            }
        }
        if bytes[end..<range.lowerBound].contains(where: { "=:".utf8.contains($0) }) {
            var start = end
            while start > 0, end - start < 40, ASCIISet.url.contains(bytes[start - 1]) {
                start -= 1
            }
            let name = bytes[start..<end].filter { $0 != 0x5F && $0 != 0x2D }.map {
                (0x41...0x5A).contains($0) ? $0 | 0x20 : $0
            }
            // `&signature=` opens the link it belongs to.
            let isParameter = start > 0 && "?&".utf8.contains(bytes[start - 1])
            // `"x": "…"` is part of a public key, `let x = "…"` any value.
            let isVariable =
                name.count == 1 && !bytes[end..<range.lowerBound].contains(UInt8(ascii: ":"))
                && !bytes[end..<range.lowerBound].contains(UInt8(ascii: ">"))
            if !isParameter, !isVariable,
                Self.publicNames.contains(name) || name.suffix(9) == Array("signature".utf8)
            {
                return true
            }
        }
        var line = range.lowerBound
        while line > 0, range.lowerBound - line < 96, bytes[line - 1] != 0x0A { line -= 1 }
        let front = bytes[line..<min(bytes.count, range.lowerBound + 8)]
        return Self.publicMarks.contains { mark in
            front.indices.contains { front[$0...].starts(with: mark) }
        }
    }

    // MARK: - Blocks

    /// How much may stand between two lines of a block: quotes, an operator and the indentation.
    private static let gap = 64
    /// Longer than any key on one line: a file that was encoded.
    private static let longestKey = 700

    /// Whether the value starts in the middle of a line of an encoded file.
    func isWithinBlock(_ range: Range<Int>) -> Bool {
        range.lowerBound > 1 && ASCIISet.alphanumeric.contains(bytes[range.lowerBound - 2])
            && "+/".utf8.contains(bytes[range.lowerBound - 1]) && isLineOfBlock(range)
    }

    /// Whether the run goes on in the line in front or behind, as an encoded file does.
    private func isLineOfBlock(_ range: Range<Int>) -> Bool {
        // A signed token broken into lines starts with its header and a dot, which no file does.
        if bytes[range].starts(with: "eyJ".utf8), bytes[range].contains(UInt8(ascii: ".")) {
            return false
        }
        var start = range.lowerBound
        while start > 0, ASCIISet.base64.contains(bytes[start - 1]), range.lowerBound - start < 800
        {
            start -= 1
        }
        var end = range.upperBound
        while end < bytes.count, ASCIISet.base64.contains(bytes[end]), end - range.upperBound < 800
        {
            end += 1
        }
        // The login of a registry is a long run as well, but it stands behind its name.
        let isNamed = name(before: start).strength() != .none
        if !isNamed, isEncodedFile(bytes[start..<end], at: start) { return true }
        // A file whose start was cut off. Without a rest it is a token that was copied alone.
        if end - start > 300, start == 0, end < bytes.count { return true }
        // A long run that the text cuts off, or longer than any token.
        if !isNamed, end - start > Self.longestKey,
            start == 0 || end == bytes.count || end - start > 1_200
        {
            return true
        }
        if SecretContext.isListOfKeys(start..<end, in: bytes) { return false }
        let isLong = end - start >= 40
        return hasLine(before: start, first: bytes[start], minimum: isLong ? 40 : 56)
            || isLong && !isNamed
                && hasLine(behind: end, minimum: 40)
    }

    private func hasLine(before start: Int, first: UInt8, minimum: Int) -> Bool {
        var index = start - 1
        // The `n` of `\n` counts as a character of the run.
        var isWrapped =
            first == UInt8(ascii: "n") && index >= 0 && bytes[index] == UInt8(ascii: "\\")
        while index >= 0, start - index <= Self.gap,
            !ASCIISet.base64.contains(bytes[index])
                || bytes[index] == UInt8(ascii: "+") && bytes[index + 1] <= 0x20
                || isPrefix(at: index) || isBreak(at: index)
        {
            if bytes[index] == 0x0A || isBreak(at: index) { isWrapped = true }
            index -= 1
        }
        guard isWrapped else { return false }
        var length = 0
        while index >= 0, length < minimum, ASCIISet.base64.contains(bytes[index]) {
            index -= 1
            length += 1
        }
        return length >= minimum
    }

    private func hasLine(behind end: Int, minimum: Int) -> Bool {
        var index = end
        var isWrapped = false
        while index < bytes.count, index - end <= Self.gap,
            !ASCIISet.base64.contains(bytes[index])
                || bytes[index] == UInt8(ascii: "+") && index > 0 && bytes[index - 1] <= 0x20
                || isPrefix(at: index) || isBreak(at: index)
        {
            if bytes[index] == 0x0A || isBreak(at: index) { isWrapped = true }
            index += 1
        }
        guard isWrapped else { return false }
        var length = 0
        while index < bytes.count, length < minimum, ASCIISet.base64.contains(bytes[index]) {
            index += 1
            length += 1
        }
        return length >= minimum
    }

    /// The `n` of `\n`.
    private func isBreak(at index: Int) -> Bool {
        index > 0 && bytes[index] == UInt8(ascii: "n") && bytes[index - 1] == UInt8(ascii: "\\")
    }

    /// The `b` of `b"…"`.
    private func isPrefix(at index: Int) -> Bool {
        index > 0 && index + 1 < bytes.count && "bru".utf8.contains(bytes[index])
            && "\"'".utf8.contains(bytes[index + 1]) && bytes[index - 1] <= 0x20
    }

    private static let begin = Array("-----BEGIN ".utf8)
    private static let publicBlocks = [
        "CERTIFICATE", "PUBLIC KEY", "RSA PUBLIC", "PGP SIG", "PGP PUB", "PGP MES", "PKCS7",
        "SSH SIG",
        "TRUSTED CERT", "X509",
    ]
    .map { Array($0.utf8) }

    /// Whether the latest `-----BEGIN …` opens a certificate, a public key or a signature.
    private func isInPublicBlock(_ range: Range<Int>) -> Bool {
        var index = min(range.upperBound, bytes.count) - Self.begin.count
        let limit = max(0, range.lowerBound - 4_096)
        while index >= limit {
            if bytes[index] == UInt8(ascii: "-"), bytes[index...].starts(with: Self.begin) {
                let rest = bytes[(index + Self.begin.count)...]
                return Self.publicBlocks.contains { rest.starts(with: $0) }
            }
            index -= 1
        }
        return false
    }
}
