/// Passwords within an address: `scheme://user:password@host`, and what stands there instead.
extension SecretSurroundings {
    /// `${USER:-name}:${PASSWORD}`, read as a password behind `${USER:`.
    func isOpenDefault(_ range: Range<Int>) -> Bool {
        guard byte(at: range.lowerBound - 1) == UInt8(ascii: ":"),
            "-?+=".utf8.contains(bytes[range.lowerBound])
        else { return false }
        var index = range.lowerBound - 2
        while let byte = byte(at: index), ASCIISet.word.contains(byte) { index -= 1 }
        guard byte(at: index) == UInt8(ascii: "{"), byte(at: index - 1) == UInt8(ascii: "$") else {
            return false
        }
        // The default of the last variable may be a password after all.
        let last = bytes[range].split(separator: UInt8(ascii: "-")).last ?? bytes[range]
        let randomness = SecretRandomness(last)
        return randomness.digits == 0 || randomness.bits < 40
    }

    private static let badges = ["codecov.io/", "logo=codecov"].map { Array($0.utf8) }

    /// The token in the address of a coverage badge, which only shows the badge.
    func isBadge(_ range: Range<Int>) -> Bool {
        let token = bytes[range].prefix { $0 != UInt8(ascii: "&") }
        guard token.count <= 12, byte(at: range.lowerBound - 1) == UInt8(ascii: "=") else {
            return false
        }
        return Self.holds(bytes[max(0, range.lowerBound - 160)..<range.lowerBound], Self.badges)
    }

    struct URLPassword {
        let user: Value
        let password: Value
        let host: Value
    }

    /// The parts of `scheme://user:password@host` when `range` is the password.
    func passwordOfURL(_ range: Range<Int>) -> URLPassword? {
        guard byte(at: range.lowerBound - 1) == UInt8(ascii: ":"),
            byte(at: range.upperBound) == UInt8(ascii: "@")
        else { return nil }
        let end = range.lowerBound - 1
        var start = end
        while let byte = byte(at: start - 1), end - start < 128, byte > 0x20,
            !"/\"'".utf8.contains(byte)
        {
            start -= 1
        }
        guard start >= 3, bytes[(start - 3)..<start].elementsEqual("://".utf8) else { return nil }
        let host = bytes[(range.upperBound + 1)...].prefix(128).prefix {
            $0 > 0x20 && !"/\"'`:?)>,".utf8.contains($0)
        }
        return URLPassword(user: bytes[start..<end], password: bytes[range], host: host)
    }

    /// What examples write for a password.
    private static let placeholders = Set(
        ("p pw pwd pass passwd password passw0rd secret tiger guest user username name "
            + "test foo bar baz mypassword mypass mysecret mypwd yourpassword example changeit changeme "
            + "obfuscated redacted dummy token key db root psw passwort kennwort "
            + "db_password db_pass s3cret secretpassword userpass dbpass sql_pass x b c")
            .split(separator: " ").map { Array($0.utf8) })
    private static let endings = ["password", "passwd", "pass", "secret"].map { Array($0.utf8) }
    private static let exampleHosts = [
        "localhost", "127.0.0.1", "0.0.0.0", "[::1]", "example.", "host",
    ]
    .map { Array($0.utf8) }

    func isPlaceholderInURL(_ url: URLPassword) -> Bool {
        let password = url.password.map { (0x41...0x5A).contains($0) ? $0 | 0x20 : $0 }
        if Self.placeholders.contains(password) || isConstant(url.password) { return true }
        if let first = password.first, let last = password.last,
            first == UInt8(ascii: "[") && last == UInt8(ascii: "]")
        {
            return true
        }
        if first(password, isOneOf: "$%"), Self.holdsOnlyNames(url.password),
            NameWords(url.password).speakOfCredential
        {
            return true
        }
        // The name of the user again, or `mysqlpassword`: as in the images of databases.
        let isNamed =
            Self.endings.contains { password.suffix($0.count).elementsEqual($0) }
            && !password.contains(where: ASCIISet.decimal.contains)
        guard isNamed || url.password.elementsEqual(url.user) else { return false }
        return !url.host.contains(UInt8(ascii: "."))
            || Self.exampleHosts.contains { Self.holds(url.host, [$0]) }
    }

    /// `user:pass` behind an option such as `-u`, as examples write it.
    func isPlaceholderOfUser(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        guard byte(at: range.lowerBound - 1) == UInt8(ascii: ":"), value.count <= 16,
            byte(at: range.lowerBound - 2).map(ASCIISet.alphanumeric.contains) == true
        else { return false }
        return Self.placeholders.contains(Array(value)) || value.allSatisfy { $0 == value.first }
    }

    private func first(_ value: [UInt8], isOneOf characters: String) -> Bool {
        value.first.map(characters.utf8.contains) ?? false
    }
}
