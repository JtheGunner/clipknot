/// Values that only point at something: at an entry of a schema, at a class, at the part of a
/// template that puts the credential in, or at a place in the same page.
extension SecretSurroundings {
    func isReference(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        return isElided(range) || isOfTemplate(value) || isOfPublicLink(range)
            || isExpression(range) || isPlaceholder(value) || isHandshake(range)
            || isNameOfThing(range) || isEndOfName(value)
            || isHeaderName(value)
    }

    /// `eyJhbGciOiJIUzI1NiJ9...`, `B5KdX2MY...`: the writer left the rest out. Behind other values
    /// the dots may only end the sentence.
    private func isElided(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        let marks = ["...", "\u{2026}"].map { Array($0.utf8) }
        if marks.contains(where: { value.suffix($0.count).elementsEqual($0) }) { return true }
        // `9078907....adg9087`
        if Self.holds(value, [Array("....".utf8)]) { return true }
        return value.starts(with: "eyJ".utf8) && !value.contains(UInt8(ascii: "."))
            && marks.contains(where: bytes[range.upperBound...].starts)
    }

    private static let templates = ["<%=", "<%-", "<?="].map { Array($0.utf8) }

    /// `client_id=<%=`, or `#{CGI.escape` where the blank behind it cut the value off.
    private func isOfTemplate(_ value: Value) -> Bool {
        if value.starts(with: "#{".utf8), !value.contains(UInt8(ascii: "}")) { return true }
        return value.count <= 64 && Self.holds(value, Self.templates)
    }

    private static let publicFronts = ["href=\"#", "href=\"#/", "href=\"#/s:"]
        .map { Array($0.utf8) }

    /// A place in the same page.
    private func isOfPublicLink(_ range: Range<Int>) -> Bool {
        let front = bytes[..<range.lowerBound].suffix(16)
        return Self.publicFronts.contains { front.suffix($0.count).elementsEqual($0) }
    }

    /// `URLConvertible?`, `64*in_batch`, `App\Storage\TokenInterface`, and `+dbPassword,` behind
    /// the end of a string.
    private func isExpression(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        if isStartOfCode(value) { return true }
        guard let first = value.first, let last = value.last, value.count <= 96 else {
            return false
        }
        let next = byte(at: range.upperBound) ?? 0x0A
        if last == UInt8(ascii: "?"), (0x41...0x5A).contains(first) {
            let type = value.dropLast()
            let capitals = type.filter { (0x41...0x5A).contains($0) }.count
            return (capitals >= 2 || Self.optionals.contains(Array(type)))
                && type.allSatisfy(ASCIISet.letters.contains)
                && " ,)\n\r".utf8.contains(next) && Self.holdsOnlyNames(type)
        }
        if value.count <= 100, isExpression(value, at: range) { return true }
        // `inertiaDeceleration:3400,` in packed code
        if value.count <= 48, next == UInt8(ascii: ","),
            let colon = value.firstIndex(of: UInt8(ascii: ":")), colon - value.startIndex > 5,
            value.endIndex - colon > 1, value[(colon + 1)...].allSatisfy(ASCIISet.decimal.contains),
            value[..<colon].allSatisfy(ASCIISet.letters.contains),
            value[..<colon].contains(where: { $0 < 0x61 }), Self.isCodeName(value[..<colon])
        {
            return true
        }
        // `e.keyCode+32`
        if value.count <= 48, value.contains(UInt8(ascii: ".")) {
            let name = value.prefix { ASCIISet.dotted.contains($0) && $0 != UInt8(ascii: "-") }
            let rest = value.dropFirst(name.count)
            if let sign = rest.first, "+-*".utf8.contains(sign), rest.count > 1, rest.count < 6,
                rest.dropFirst().allSatisfy(ASCIISet.decimal.contains),
                !name.contains(where: ASCIISet.decimal.contains), Self.holdsOnlyNames(name)
            {
                return true
            }
        }
        if ASCIISet.decimal.contains(first) {
            let rest = value.drop { ASCIISet.decimal.contains($0) }
            return rest.first == UInt8(ascii: "*")
                && rest.dropFirst().allSatisfy(ASCIISet.dotted.contains)
                && rest.contains(where: { "_.".utf8.contains($0) }) && Self.holdsOnlyNames(rest)
        }
        if first == UInt8(ascii: "+") {
            return ",)".utf8.contains(next)
                && value.dropFirst().allSatisfy(ASCIISet.letters.contains)
                && Self.holdsOnlyNames(value)
        }
        let parts = value.split(separator: UInt8(ascii: "\\"))
        return parts.count >= 3 && Self.holdsOnlyNames(value)
            && parts.allSatisfy {
                $0.first.map { (0x41...0x5A).contains($0) } ?? false
                    && $0.allSatisfy(ASCIISet.alphanumeric.contains)
            }
    }

    /// `v.ajax=Zt=!!Zt`, `db=self.db`, `aws_iam_access_key.cache.secret`,
    /// `config.age.secrets."key".path`, `+s.AccessToken`, `UITextField!`
    private func isExpression(_ value: Value, at range: Range<Int>) -> Bool {
        if Self.holds(value, [Array("=!!".utf8), Array("=self.".utf8), Array("=this.".utf8)]) {
            return true
        }
        if value.first == UInt8(ascii: "+"), value.contains(UInt8(ascii: ".")) {
            return Self.holdsOnlyNames(value.dropFirst())
                && value.dropFirst().allSatisfy { ASCIISet.word.contains($0) || $0 == 0x2E }
        }
        // A type behind the name of a variable, on a line of its own.
        if value.last == UInt8(ascii: "!"), range.lowerBound > 0,
            bytes[range.lowerBound - 1] == 0x20,
            let first = value.first, (0x41...0x5A).contains(first), next(range) == 0x0A
        {
            let name = value.dropLast()
            return name.allSatisfy(ASCIISet.letters.contains)
                && name.filter { $0 < 0x61 }.count >= 3 && Self.isCodeName(name)
        }
        guard range.lowerBound > 1, bytes[range.lowerBound - 1] == 0x20,
            "=".utf8.contains(bytes[range.lowerBound - 2])
        else { return false }
        let ends = [".secret", ".path", ".id", ".arn", ".result"].map { Array($0.utf8) }
        guard ends.contains(where: { value.suffix($0.count).elementsEqual($0) }),
            value.allSatisfy({ ASCIISet.dotted.contains($0) || $0 == UInt8(ascii: "\"") })
        else { return false }
        return value.split(separator: UInt8(ascii: ".")).count >= 3 && Self.holdsOnlyNames(value)
    }

    private func next(_ range: Range<Int>) -> UInt8? {
        range.upperBound < bytes.count ? bytes[range.upperBound] : nil
    }

    private static let optionals = Set(
        ["Boolean", "String", "Integer", "Double", "Instant", "Number"].map { Array($0.utf8) })
    private static let calls = ["setTimeout(", "Records[", "![", "!gh ", "!git "]
        .map { Array($0.utf8) }

    /// `%OAuth2.AccessToken{`, `[127]bool{`, `{block:{open:"/*"`, `#{prefix}#{code}`,
    /// `jwa.A128GCM`: the start of a list, a record or a call.
    private func isStartOfCode(_ value: Value) -> Bool {
        if Self.calls.contains(where: value.starts) { return true }
        if value.starts(with: "#{".utf8), value.last == UInt8(ascii: "}") { return true }
        if value.first == UInt8(ascii: "%"), value.contains(UInt8(ascii: "{")) {
            let name = value.dropFirst().prefix { ASCIISet.dotted.contains($0) }
            return name.count > 2 && Self.holdsOnlyNames(name)
        }
        if value.first == UInt8(ascii: "[") {
            let type = value.dropFirst().drop { ASCIISet.decimal.contains($0) }
            return type.first == UInt8(ascii: "]") && type.last == UInt8(ascii: "{")
        }
        if value.first == UInt8(ascii: "{") {
            let name = value.dropFirst().prefix { ASCIISet.letters.contains($0) }
            let rest = value.dropFirst(name.count + 1)
            return name.count > 2 && rest.first == UInt8(ascii: ":") && Self.isCodeName(name)
                && rest.dropFirst().first.map {
                    ASCIISet.letters.contains($0) || $0 == UInt8(ascii: "{")
                } ?? false
        }
        // The names of algorithms are no words, but the part in front of them is.
        let parts = value.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        return parts.count == 2 && Self.isAlgorithm(parts[1])
            && parts[0].allSatisfy(ASCIISet.letters.contains) && Self.isCodeName(parts[0])
    }

    private static let modes = ["GCM", "GCMKW", "CBC", "KW", "CTR"].map { Array($0.utf8) }

    /// `A128GCM`
    private static func isAlgorithm(_ value: Value) -> Bool {
        let rest = value.dropFirst().drop { ASCIISet.decimal.contains($0) }
        return value.first == UInt8(ascii: "A") && value.count - rest.count == 4
            && modes.contains(Array(rest))
    }

    /// `Your$tr0ngP@ss!`, `xoxb-1234-1243`
    private func isPlaceholder(_ value: Value) -> Bool {
        let start = value.prefix(4).map { $0 | 0x20 }
        // `your_S3cret` may be a real one that someone put behind the prefix.
        if start == Array("your".utf8), value.dropFirst(4).first != UInt8(ascii: "_") {
            return value.count > 6 && Self.isWeak(value)
        }
        return start.starts(with: "xox".utf8) && value.count < 20
            && value.dropFirst(5).allSatisfy {
                ASCIISet.decimal.contains($0) || $0 == UInt8(ascii: "-")
            }
    }

    private static let handshakes = ["Sec-WebSocket-Key", "Postman-Token", "websocket_key"]
        .map { Array($0.utf8) }

    /// Headers whose random value is made anew for every request and opens nothing.
    private func isHandshake(_ range: Range<Int>) -> Bool {
        let front = bytes[..<range.lowerBound].suffix(28)
        return Self.handshakes.contains { name in
            front.indices.contains { front[$0...].starts(with: name) }
        }
    }

    private static let things = NameWords.set(
        "name type provider receiver database driver namespace severity role kind uid "
            + "schema issuer")

    /// `secretName: grafana-config`, `"type": "postgresql"`: the name of a thing, whose own name
    /// says so. A UUID behind `api_key_uid` is no different.
    private func isNameOfThing(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        guard value.count <= 64, name(before: range.lowerBound).ends(in: Self.things) else {
            return false
        }
        if value.count == 36, value.filter({ $0 == UInt8(ascii: "-") }).count == 4 {
            return value.allSatisfy { ASCIISet.hex.contains($0) || $0 == UInt8(ascii: "-") }
        }
        return value.allSatisfy { ASCIISet.dotted.contains($0) || $0 == UInt8(ascii: "/") }
            && !value.contains(where: ASCIISet.decimal.contains) && Self.holdsOnlyNames(value)
    }

    /// `A256GCM::class`, `refresh_token&` in front of the next part of a string, and
    /// `value=='0'`.
    private func isEndOfName(_ value: Value) -> Bool {
        if value.suffix(7).elementsEqual("::class".utf8) { return true }
        if value.last == UInt8(ascii: "&") {
            return !value.contains(where: ASCIISet.decimal.contains)
                && value.contains(UInt8(ascii: "_")) && Self.holdsOnlyNames(value)
        }
        let name = value.prefix { ASCIISet.dotted.contains($0) }
        let rest = value.dropFirst(name.count)
        return name.count > 3 && Self.holdsOnlyNames(name)
            && (rest.starts(with: "=='".utf8) || rest.starts(with: "==\"".utf8))
    }

    private static let headers = ["x-ms-", "x-amz-", "x-goog-", "x-api-", "x-auth-"]
        .map { Array($0.utf8) }

    /// `x-ms-copy-id`
    private func isHeaderName(_ value: Value) -> Bool {
        value.count <= 48 && Self.headers.contains(where: value.starts)
            && value.allSatisfy { ASCIISet.lowercase.contains($0) || $0 == UInt8(ascii: "-") }
    }
}
