/// Tells the code that stands where a value could be from a value: a type, a member, a call, an
/// address without a secret in it, the name of something.
struct SecretCodeShape {
    typealias Value = Slice<UnsafeBufferPointer<UInt8>>

    /// Whether `value` is code or a name. In quotes only what no password looks like counts.
    static func isCode(_ value: Value, isQuoted: Bool) -> Bool {
        guard let first = value.first else { return true }
        if SecretValueReader.isEncodedKey(value) { return false }
        if isPlainAddress(value) || isMaskedOut(value) || isSequence(value) { return true }
        if isNumberLiteral(value) || isPlaceholderPhrase(value) { return true }
        if isListOfRules(value) { return true }
        if isQuoted { return isDottedName(value) }
        // `Token::Name`: the first colon was read as the operator.
        if first == UInt8(ascii: ":"), value.count > 1 {
            return isChain(value.dropFirst())
        }
        // The name of the next line: `API_TOKEN:`.
        if value.last == UInt8(ascii: ":"), value.dropLast().allSatisfy(ASCIISet.word.contains) {
            return true
        }
        let isMarked = "&*~\\@[".utf8.contains(first)
        let body = isMarked ? value.dropFirst() : value
        return isChain(body, isMarked: isMarked)
    }

    /// `required|min8`, `string|null`: rules or types to choose from, in small letters.
    private static func isListOfRules(_ value: Value) -> Bool {
        let parts = value.split(separator: UInt8(ascii: "|"), omittingEmptySubsequences: false)
        return parts.count > 1
            && parts.allSatisfy { part in
                !part.isEmpty && isName(part)
                    && part.allSatisfy {
                        $0 >= 0x61 && $0 <= 0x7A || ASCIISet.decimal.contains($0) || $0 == 0x3A
                    }
            }
    }

    /// Characters code uses to connect or close names.
    private static let connectors = ASCIISet("[]{}<>()\\:\"`,=")

    /// Names tied together by dots, brackets and the like: `a.b[c]`, `Type<Other>`, `pkg.Name{`.
    private static func isChain(_ value: Value, isMarked: Bool = false) -> Bool {
        var structure = 0
        var digits = 0
        var dots = 0
        var previous: UInt8 = 0
        for (index, byte) in zip(value.indices, value) {
            if connectors.contains(byte) {
                structure += 1
            } else if byte == UInt8(ascii: ".") {
                dots += 1
            } else if ASCIISet.alphanumeric.contains(byte) {
                // A name does not go on right behind a bracket: `{x}Rest`, `(x)Yz9`.
                if ")]}>".utf8.contains(previous), structure > 1 || previous != 0x3E {
                    return false
                }
                if ASCIISet.decimal.contains(byte) { digits += 1 }
            } else if byte == UInt8(ascii: "-") {
                // `->`, or a dash between brackets.
                if structure == 0, index + 1 == value.endIndex || value[index + 1] != 0x3E {
                    return false
                }
            } else if byte == UInt8(ascii: "?") || byte == UInt8(ascii: "!") {
                if dots + structure == 0 || index + 1 == value.endIndex { return false }
            } else if !"_$~@".utf8.contains(byte) || byte == 0x7E && index > value.startIndex {
                return false
            }
            previous = byte
        }
        guard isMarked || structure + dots > 0, digits <= 3 || structure > 2 && digits <= 6 else {
            return false
        }
        let names = value.split(whereSeparator: { !ASCIISet.alphanumeric.contains($0) })
        // `Geheim[Welt]` is a password, `Optional[Any]` a type.
        if names.count == 2, structure == 2, dots == 0,
            names.allSatisfy({ $0[$0.startIndex] <= 0x5A }), !generics.contains(Array(names[0]))
        {
            return false
        }
        // Text that repeats itself brings the same name again and again.
        var last: Value?
        return names.allSatisfy { name in
            if let last, last.count == name.count, last.elementsEqual(name) { return true }
            last = name
            return isName(name)
        }
    }

    private static let generics = Set(
        ("Optional Option List Dict Set Union Type ClassVar Final Vec Arc Box Rc Provider Promise "
            + "Partial Readonly Record Array Map Maybe Result Annotated Sequence Iterable Callable "
            + "Awaitable Static MethodType Secret Input Output Ref")
            .split(separator: " ").map { Array($0.utf8) })

    /// Whether letters and digits read like one or more words written together.
    static func isName(_ word: Value) -> Bool {
        guard word.count > 3 else { return true }
        let randomness = SecretRandomness(word)
        if randomness.digits > 3 || randomness.digitChanges > 3 { return false }
        if randomness.pairs < 3 { return randomness.digits <= 1 }
        return randomness.wordShare >= 0.55 || randomness.upper == randomness.letters
    }

    /// `https://…` without a user, and without anything random in it.
    private static func isPlainAddress(_ value: Value) -> Bool {
        guard let colon = value.prefix(12).firstIndex(of: UInt8(ascii: ":")),
            value[colon...].starts(with: "://".utf8)
        else { return isPath(value) }
        let rest = value[(colon + 3)...]
        let host = rest.prefix { $0 != UInt8(ascii: "/") && $0 != UInt8(ascii: "?") }
        guard !host.contains(UInt8(ascii: "@")) else { return false }
        return rest.dropFirst(host.count).split(whereSeparator: { "/?&=#.%".utf8.contains($0) })
            .allSatisfy { !isRandom($0) }
    }

    /// `/etc/keys/name.json`, `./model/en-2023`, `relay/credentials.json`.
    private static func isPath(_ value: Value) -> Bool {
        guard let first = value.first, value.contains(UInt8(ascii: "/")) else { return false }
        let start = value.drop { $0 == UInt8(ascii: ".") }
        let isRooted = start.first == UInt8(ascii: "/") || first == UInt8(ascii: "~")
        guard value.allSatisfy({ ASCIISet.dotted.contains($0) || "/~:=+@".utf8.contains($0) })
        else { return false }
        let parts = value.split(separator: UInt8(ascii: "/"))
        guard isRooted || parts.count > 1 else { return false }
        return parts.allSatisfy { part in
            part.split(whereSeparator: { !ASCIISet.alphanumeric.contains($0) }).allSatisfy {
                isName($0) || $0.allSatisfy(ASCIISet.decimal.contains)
            }
        }
    }

    private static func isRandom(_ part: Value) -> Bool {
        guard part.count >= 12 else { return false }
        let randomness = SecretRandomness(part)
        return randomness.bits >= 45 && randomness.bitsPerCharacter >= 2.9
    }

    /// `[REDACTED]`, `[external.webdav]`, `<token>`.
    private static func isMaskedOut(_ value: Value) -> Bool {
        guard value.count > 2,
            value.first == UInt8(ascii: "[") && value.last == UInt8(ascii: "]")
                || value.first == UInt8(ascii: "<") && value.last == UInt8(ascii: ">")
        else { return false }
        return value.dropFirst().dropLast().split(whereSeparator: {
            !ASCIISet.alphanumeric.contains($0)
        }).allSatisfy { isName($0) }
    }

    /// `0123456789abcdef…`, `abc123abc123…`: the next character follows from those before.
    static func isSequence(_ value: Value) -> Bool {
        guard value.count >= 8 else { return false }
        var steps = 0
        var previous: UInt8 = 0
        for byte in value {
            if byte == previous &+ 1 || byte == previous &- 1 { steps += 1 }
            previous = byte
        }
        // Two breaks in `0123456789abcdef`; more of them make it `12345678ABCDEFH1234…`, which
        // somebody typed as a value.
        if steps * 100 >= value.count * 82, value.count >= 12 { return true }
        guard value.count >= 12 else { return false }
        // Both letter cases hint at a generated password, however regular.
        guard !value.contains(where: { $0 >= 0x41 && $0 <= 0x5A }) else { return false }
        for period in 1...min(8, value.count / 3)
        where value.dropFirst(period).elementsEqual(value.dropLast(period)) { return true }
        return false
    }

    /// `0x00800000`.
    private static func isNumberLiteral(_ value: Value) -> Bool {
        value.count <= 18 && value.starts(with: "0x".utf8)
            && value.dropFirst(2).allSatisfy(ASCIISet.hex.contains)
    }

    /// `X-Auth-Token`, `userauth-gssapi-token`, `your-app-client-secret`: words of which one
    /// names a credential.
    private static func isPlaceholderPhrase(_ value: Value) -> Bool {
        guard value.allSatisfy({ ASCIISet.word.contains($0) || $0 == UInt8(ascii: "-") }),
            !value.contains(where: ASCIISet.decimal.contains)
        else { return false }
        let parts = value.split(whereSeparator: { "-_".utf8.contains($0) })
        return parts.count > 1 && parts.allSatisfy { isName($0) }
            && NameWords(value).speakOfCredential
    }

    /// `aws.auth#sigv4`, `com.example.Token`: at least two dots or a capital, and only names.
    private static func isDottedName(_ value: Value) -> Bool {
        let separators = value.filter { ".#:/".utf8.contains($0) }.count
        guard separators > 1,
            value.allSatisfy({ ASCIISet.dotted.contains($0) || "#:/".utf8.contains($0) })
        else { return false }
        return value.split(whereSeparator: { !ASCIISet.alphanumeric.contains($0) })
            .allSatisfy { isName($0) }
    }
}
