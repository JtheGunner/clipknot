/// Passwords that are an argument: of a command (`redis-cli -a …`), of a function that logs in
/// (`login("me", "…")`), of a directive (`requirepass …`). The place names them, not a key.
struct SecretArguments {
    typealias Bytes = UnsafeBufferPointer<UInt8>

    /// What stands in front of the password, or behind it.
    enum Form: Sendable {
        /// The next word is the password.
        case directive
        /// A command, whose option of this letter takes the password.
        case option(UInt8)
        /// The same, but the option takes `user%password`.
        case userOption(UInt8)
        /// The same for `-u <key>:`, the key of an API as a user without a password.
        case keyOption(UInt8)
        /// A call, whose argument with this number is the password.
        case argument(Int)
        /// The literal in front of `-AsPlainText`.
        case literalBefore
        /// `echo … | sudo -S`.
        case echoBefore
        /// The name of a file of keys, behind which its passphrase is the next argument.
        case keyFile
        /// An address, behind which a user and a password follow.
        case address
        /// An item of a list, behind which `user:password` is the next one.
        case listedUser
    }

    /// In lower case, matched in any letter case.
    static let anchors: [(String, Form)] = [
        ("requirepass ", .directive), ("masterauth ", .directive), ("bindpw ", .directive),
        ("rootpw ", .directive), ("olcrootpw: ", .directive), ("-passin pass:", .directive),
        ("-passout pass:", .directive), ("-pass pass:", .directive),
        ("-hmac ", .directive), ("storepassword ", .directive), ("keypassword ", .directive),
        ("redis-cli ", .option(UInt8(ascii: "a"))), ("docker login ", .option(UInt8(ascii: "p"))),
        ("podman login ", .option(UInt8(ascii: "p"))), ("helm registry login ", .option(0x70)),
        ("ldapsearch ", .option(UInt8(ascii: "w"))), ("ldapmodify ", .option(UInt8(ascii: "w"))),
        ("ldapadd ", .option(UInt8(ascii: "w"))), ("sqlcmd ", .option(UInt8(ascii: "P"))),
        ("mongodump ", .option(UInt8(ascii: "p"))), ("mongosh ", .option(UInt8(ascii: "p"))),
        ("curl ", .keyOption(UInt8(ascii: "u"))),
        ("smbclient ", .userOption(UInt8(ascii: "U"))),
        ("rpcclient ", .userOption(UInt8(ascii: "U"))),
        ("mysqli_connect(", .argument(3)), ("new mysqli(", .argument(3)),
        ("getconnection(", .argument(3)), ("new pdo(", .argument(3)), ("login(", .argument(2)),
        ("basicauth(", .argument(2)), ("basic_auth(", .argument(2)), ("auth=(", .argument(2)),
        ("networkcredential(", .argument(2)), ("-asplaintext", .literalBefore),
        (".pfx\"", .keyFile), (".pfx'", .keyFile), (".p12\"", .keyFile), (".p12'", .keyFile),
        (".jks\"", .keyFile), (".jks'", .keyFile), (".keystore\"", .keyFile),
        ("(\"http", .address), ("('http", .address),
        ("--user\n", .listedUser), ("--user\"", .listedUser), ("--user'", .listedUser),
        ("\"-u\"", .listedUser), ("'-u'", .listedUser), ("| sudo -s", .echoBefore),
        ("| openconnect", .echoBefore), ("| cryptsetup", .echoBefore),
        ("| passwd", .echoBefore), ("| chpasswd", .echoBefore),
        ("| docker login", .echoBefore), ("| podman login", .echoBefore),
    ]

    let bytes: Bytes

    func password(_ form: Form, from index: Int, end: Int) -> Range<Int>? {
        let range: Range<Int>? =
            switch form {
            case .directive: word(at: end)
            case .option(let letter): option(letter, from: end)
            case .userOption(let letter):
                option(letter, from: end).flatMap { word in
                    bytes[word].firstIndex(of: UInt8(ascii: "%")).map { $0 + 1..<word.upperBound }
                }
            case .keyOption(let letter): option(letter, from: end).flatMap(key)
            case .argument(let number): argument(number, from: end)
            case .literalBefore: literal(before: index)
            case .echoBefore: echoed(before: index)
            case .listedUser: nil
            case .keyFile: argument(2, from: end - 1, isOpen: true)
            case .address:
                argument(3, from: index + 1).flatMap {
                    SecretPasswordShape.fits(bytes[$0], .login) ? $0 : nil
                }
            }
        guard let range, range.count >= 6 else { return nil }
        if isPassword(bytes[range]) { return range }
        // What becomes a secure string may do without a digit.
        if case .literalBefore = form, SecretPasswordShape.isMarkedPassword(bytes[range]) {
            return range
        }
        return nil
    }

    /// Not a variable, a placeholder, a path or a plain word.
    func isPassword(_ value: Slice<Bytes>) -> Bool {
        guard let first = value.first, !"$<%-({[/.@&*".utf8.contains(first),
            !SecretValueReader.holdsPlaceholder(value),
            !value.contains(where: { $0 <= 0x20 || "{}()<>".utf8.contains($0) })
        else { return false }
        let randomness = SecretRandomness(value)
        return randomness.digits > 0 && randomness.letters > 0 && randomness.bits >= 20
            && randomness.longestRepeat < 5
    }

    // MARK: - Words of a line

    /// The word at `index`, or what the quotes there hold.
    func word(at index: Int) -> Range<Int>? {
        var start = index
        while start < bytes.count, bytes[start] == 0x20, start - index < 16 { start += 1 }
        guard start < bytes.count else { return nil }
        if bytes[start] == UInt8(ascii: "\"") || bytes[start] == UInt8(ascii: "'") {
            return literal(at: start)
        }
        var end = start
        while end < bytes.count, end - start < 128, bytes[end] > 0x20,
            !"\"'`;|".utf8.contains(bytes[end])
        {
            end += 1
        }
        return end > start ? start..<end : nil
    }

    private func literal(at quote: Int) -> Range<Int>? {
        var end = quote + 1
        while end < bytes.count, end - quote < 256, bytes[end] != 0x0A {
            if bytes[end] == bytes[quote] { return quote + 1..<end }
            end += 1
        }
        return nil
    }

    func option(_ letter: UInt8, from start: Int) -> Range<Int>? {
        var index = start
        let limit = min(bytes.count, start + 256)
        while index + 3 < limit, bytes[index] != 0x0A || bytes[index - 1] == UInt8(ascii: "\\"),
            !"|;".utf8.contains(bytes[index])
        {
            if bytes[index] == UInt8(ascii: "-"), bytes[index + 1] == letter,
                bytes[index - 1] == 0x20
            {
                return word(at: index + 2)
            }
            index += 1
        }
        return nil
    }

    /// What stands in front of the `:` that ends a word.
    private func key(_ user: Range<Int>) -> Range<Int>? {
        guard user.count > 20, bytes[user.upperBound - 1] == UInt8(ascii: ":") else { return nil }
        let key = user.lowerBound..<(user.upperBound - 1)
        let randomness = SecretRandomness(bytes[key])
        return bytes[key].allSatisfy(ASCIISet.url.contains) && randomness.bits >= 60
            && randomness.digits > 1 && (randomness.isHex || randomness.wordShare < 0.7)
            ? key : nil
    }

    // MARK: - Arguments of a call

    /// Every argument up to the password has to be a literal: a variable among them says that the
    /// text is code which gets its values elsewhere.
    ///
    /// With `isOpen`, `start` is the quote that ends the first one.
    private func argument(_ number: Int, from start: Int, isOpen: Bool = false) -> Range<Int>? {
        var index = start
        if isOpen {
            guard index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: ",") else {
                return nil
            }
            index += 2
        }
        for current in (isOpen ? 2 : 1)...number {
            while index < bytes.count, bytes[index] <= 0x20, index - start < 512 { index += 1 }
            guard index < bytes.count, "\"'".utf8.contains(bytes[index]),
                let literal = literal(at: index)
            else { return nil }
            index = literal.upperBound + 1
            guard index < bytes.count, ",)".utf8.contains(bytes[index]) else { return nil }
            if current == number { return literal }
            index += 1
        }
        return nil
    }

    // MARK: - In front of the anchor

    private func literal(before index: Int) -> Range<Int>? {
        var end = index
        while end > 0, bytes[end - 1] == 0x20 { end -= 1 }
        guard end > 1, "\"'".utf8.contains(bytes[end - 1]) else { return nil }
        let quote = end - 1
        var start = quote
        while start > 0, quote - start < 256, bytes[start - 1] != 0x0A {
            if bytes[start - 1] == bytes[quote] { return start..<quote }
            start -= 1
        }
        return nil
    }

    private func echoed(before index: Int) -> Range<Int>? {
        var end = index
        while end > 0, " \"'".utf8.contains(bytes[end - 1]) { end -= 1 }
        var start = end
        while start > 0, end - start < 256, !" \"'\n".utf8.contains(bytes[start - 1]) {
            start -= 1
        }
        guard end - start < 256 else { return nil }
        let before = bytes[max(0, start - 7)..<start]
        return before.contains(UInt8(ascii: "h")) && before.contains(UInt8(ascii: "o"))
            ? start..<end : nil
    }
}
