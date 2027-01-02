/// Passwords whose place a command or a configuration fixes, with other words in between: the
/// second argument of `rabbitmqctl add_user`, the key of `radius-server host … key …`, the field
/// `P:` of the code that opens a Wi-Fi network. `SecretArguments` reads the simpler places.
struct SecretDirectives {
    typealias Bytes = UnsafeBufferPointer<UInt8>
    typealias Shape = SecretPasswordShape

    enum Form: Sendable {
        /// The next word, perhaps behind what says how it is written: `ascii`, `7`, `local`.
        case qualified
        /// The same in quotes only: `: PSK "…"`.
        case quoted
        /// The word with this number.
        case word(Int)
        /// A command, whose option of this letter takes the password.
        case option(UInt8)
        /// The same for an option that asks for the password when a blank follows it.
        case gluedOption(UInt8)
        /// `… key …` further on in the line.
        case serverKey
        /// `….key='…'`, as OpenWrt sets the key of a network.
        case wirelessKey
        /// Behind `:` and any number of blanks.
        case label
        /// Directly behind, up to the `:` of the next field.
        case field
        /// The passwords behind the names of the algorithms that use them.
        case snmpUser
        /// `WIFI:T:WPA;S:…;P:…;;`
        case wifiCode
        /// All of an address in front of its `@`.
        case addressUser
        /// Base64 of a user and a password.
        case encodedPair
        /// `user=anna:…`
        case pair
        /// The cell behind the one that ends here.
        case nextCell
    }

    /// In lower case, matched in any letter case.
    static let anchors: [(String, Form)] =
        [
            ("crypto isakmp key ", .qualified), ("pre-shared-key", .qualified),
            ("wpa-psk ascii ", .qualified),
            ("-l2tppsk ", .qualified), ("option key ", .qualified),
            ("message-digest-key ", .word(3)),
            ("tacacs-server ", .serverKey), ("radius-server ", .serverKey),
            ("pre-shared-key address ", .serverKey), ("uci set wireless.", .wirelessKey),
            (": psk ", .quoted), (": eap ", .quoted), (": xauth ", .quoted), (": ntlm ", .quoted),
            ("rabbitmqctl add_user ", .word(2)), ("rabbitmqctl change_password ", .word(2)),
            ("net user ", .word(2)), ("wpa_passphrase ", .word(2)), ("rasdial ", .word(3)),
            ("-setairportnetwork ", .word(3)), ("htpasswd -nb ", .word(2)),
            ("htpasswd -b ", .word(3)), ("htpasswd -bc ", .word(3)), ("htpasswd -cb ", .word(3)),
            ("mosquitto_passwd -b ", .word(3)),
            ("--passphrase ", .word(1)), ("-storepass ", .word(1)), ("-keypass ", .word(1)),
            ("zip ", .option(UInt8(ascii: "P"))), ("7z ", .gluedOption(UInt8(ascii: "p"))),
            ("openssl enc ", .option(UInt8(ascii: "k"))),
            ("openssl enc ", .option(UInt8(ascii: "K"))),
            ("mosquitto_pub ", .option(UInt8(ascii: "P"))),
            ("mosquitto_sub ", .option(UInt8(ascii: "P"))),
            ("rocommunity ", .word(1)), ("rwcommunity ", .word(1)),
            ("snmp-server user ", .snmpUser), ("createuser ", .snmpUser),
            ("key content", .label), ("schlüsselinhalt", .label),
            ("{plain}", .field), ("{cleartext}", .field), ("wifi:", .wifiCode),
            ("trojan://", .addressUser), ("hysteria2://", .addressUser), ("hy2://", .addressUser),
            ("auth plain ", .encodedPair),
            ("user=", .pair), ("user = ", .pair), ("auth=", .pair), ("credentials=", .pair),
            ("creds=", .pair), ("login=", .pair),
            ("</td>", .nextCell), ("</th>", .nextCell), ("</dt>", .nextCell),
        ]
        + snmpCommands.flatMap { command in
            "cAX".utf8.map { (command, .option($0)) }
        }

    /// `-c` takes the community, `-A` and `-X` the two passwords of version 3.
    private static let snmpCommands = [
        "snmpwalk ", "snmpget ", "snmpset ", "snmpbulkwalk ", "snmpbulkget ", "snmpgetnext ",
    ]

    let bytes: Bytes

    /// The passwords of the form whose anchor stands from `index` to `end`.
    func passwords(_ form: Form, from index: Int, end: Int) -> [Range<Int>] {
        let arguments = SecretArguments(bytes: bytes)
        func checked(_ range: Range<Int>?) -> [Range<Int>] {
            guard let range, range.count >= 6 else { return [] }
            return arguments.isPassword(bytes[range]) || Shape.isUnmistakable(bytes[range])
                ? [range] : []
        }
        switch form {
        case .qualified: return qualified(from: end).map { [$0] } ?? []
        case .quoted:
            guard end < bytes.count, bytes[end] == UInt8(ascii: "\"") else { return [] }
            return checked(arguments.word(at: end))
        case .word(let number): return checked(word(number, from: end))
        case .option(let letter): return checked(arguments.option(letter, from: end))
        case .gluedOption(let letter):
            guard let range = arguments.option(letter, from: end), range.lowerBound > 0,
                !" ".utf8.contains(bytes[range.lowerBound - 1])
            else { return [] }
            return checked(range)
        case .serverKey: return key(" key ", from: end).map { [$0] } ?? []
        case .wirelessKey: return key(".key=", from: end).map { [$0] } ?? []
        case .label:
            guard let start = value(ofLabelAt: end) else { return [] }
            return checked(arguments.word(at: start))
        case .field:
            var stop = end
            while stop < bytes.count, stop - end < 128, bytes[stop] > 0x20,
                !":\"'".utf8.contains(bytes[stop])
            {
                stop += 1
            }
            return checked(end..<stop)
        case .snmpUser: return snmpPasswords(from: end).flatMap { checked($0) }
        case .wifiCode: return wifiPassword(from: index).map { [$0] } ?? []
        case .addressUser: return addressUser(from: end).map { [$0] } ?? []
        case .encodedPair: return encodedPair(from: end).map { [$0] } ?? []
        case .pair:
            guard index == 0 || bytes[index - 1] != UInt8(ascii: "?"),
                let pair = arguments.word(at: end),
                let password = SecretPlaces(bytes: bytes).password(ofPair: pair),
                Shape.fits(bytes[password], .login)
            else { return [] }
            return [password]
        case .nextCell:
            let cells = SecretCells(bytes: bytes)
            return cells.value(behindCellEndingAt: index) + cells.column(headedAt: index)
        }
    }

    // MARK: - Words of a line

    private func word(_ number: Int, from start: Int) -> Range<Int>? {
        let arguments = SecretArguments(bytes: bytes)
        var index = start
        for current in 1...number {
            guard let word = arguments.word(at: index) else { return nil }
            if current == number { return word }
            index = word.upperBound
            if index < bytes.count, "\"'".utf8.contains(bytes[index]) { index += 1 }
            guard index < bytes.count, bytes[index] == 0x20 else { return nil }
        }
        return nil
    }

    private static let qualifiers = NameWords.set(
        "ascii hex hexadecimal local remote encrypted clear cleartext plain plaintext text")

    /// What says how the value is written, or for whom it is, stands in front of it.
    private func qualified(from start: Int) -> Range<Int>? {
        let arguments = SecretArguments(bytes: bytes)
        var index = start
        while index < bytes.count, "=:".utf8.contains(bytes[index]), index - start < 2 {
            index += 1
        }
        for _ in 0..<3 {
            guard let word = arguments.word(at: index),
                word.lowerBound > start || bytes[start - 1] == 0x20
            else { return nil }
            let value = bytes[word]
            let isQualifier =
                value.count == 1 && ASCIISet.decimal.contains(value[value.startIndex])
                || value.split(separator: UInt8(ascii: "-")).allSatisfy {
                    Self.qualifiers.contains($0.map { $0 | 0x20 })
                }
            guard isQualifier else {
                return arguments.isPassword(value) && Shape.fits(value, .password)
                    || Shape.isUnmistakable(value) ? word : nil
            }
            index = word.upperBound
        }
        return nil
    }

    private func key(_ name: StaticString, from start: Int) -> Range<Int>? {
        let limit = min(bytes.count, start + 200)
        var index = start - 1
        while index + name.utf8CodeUnitCount < limit, bytes[index] != 0x0A {
            if bytes[index...].starts(
                with: UnsafeBufferPointer(start: name.utf8Start, count: name.utf8CodeUnitCount))
            {
                return qualified(from: index + name.utf8CodeUnitCount - 1)
            }
            index += 1
        }
        return nil
    }

    private func value(ofLabelAt end: Int) -> Int? {
        var index = end
        var isAssigned = false
        while index < bytes.count, index - end < 40, " \t:".utf8.contains(bytes[index]) {
            if bytes[index] == UInt8(ascii: ":") { isAssigned = true }
            index += 1
        }
        return isAssigned ? index : nil
    }

    private static let algorithms = NameWords.set("md sha des aes")

    /// `auth sha … priv aes 128 …`, `SHA "…" AES "…"`.
    private func snmpPasswords(from start: Int) -> [Range<Int>] {
        let arguments = SecretArguments(bytes: bytes)
        var found: [Range<Int>] = []
        var index = start
        var isExpected = false
        while index - start < 300, let word = arguments.word(at: index) {
            index = word.upperBound
            if index < bytes.count, "\"'".utf8.contains(bytes[index]) { index += 1 }
            let value = bytes[word]
            if value.allSatisfy(ASCIISet.decimal.contains) { continue }
            let name = value.prefix(while: ASCIISet.letters.contains).map { $0 | 0x20 }
            if value.count <= 8, Self.algorithms.contains(name) {
                isExpected = true
            } else {
                if isExpected { found.append(word) }
                isExpected = false
            }
        }
        return found
    }

    // MARK: - Codes and addresses

    /// The password of a network as a phone reads it. A `\` in front of `;`, `:` or `,` belongs to
    /// the way it is written.
    private func wifiPassword(from start: Int) -> Range<Int>? {
        guard bytes[start...].starts(with: "WIFI:".utf8) else { return nil }
        let limit = min(bytes.count, start + 512)
        var field = start + 5
        while field + 2 < limit {
            var end = field
            while end < limit, bytes[end] != UInt8(ascii: ";"), bytes[end] > 0x0D {
                end += bytes[end] == UInt8(ascii: "\\") ? 2 : 1
            }
            guard end < limit, bytes[end] == UInt8(ascii: ";"), end > field else { return nil }
            if bytes[field...].starts(with: "P:".utf8) {
                let value = bytes[(field + 2)..<end]
                guard value.count >= 8, !"<${%[(*".utf8.contains(value[value.startIndex]),
                    !SecretValueReader.holdsPlaceholder(value),
                    SecretRandomness(value).longestRepeat < 5
                else { return nil }
                return field + 2..<end
            }
            field = end + 1
        }
        return nil
    }

    /// `trojan://<password>@host`: the user is the key of the account.
    private func addressUser(from start: Int) -> Range<Int>? {
        var index = start
        var end = start
        while index < bytes.count, index - start < 160, bytes[index] > 0x20,
            !"/\"'<>`".utf8.contains(bytes[index])
        {
            // The last `@` is the one in front of the host.
            if bytes[index] == UInt8(ascii: "@") { end = index }
            index += 1
        }
        let user = bytes[start..<end]
        guard user.count >= 8,
            SecretArguments(bytes: bytes).isPassword(user) || Shape.isUnmistakable(user)
        else { return nil }
        return start..<end
    }

    /// The names of methods a server offers, such as `CRAM-MD5`, are no Base64.
    private func encodedPair(from start: Int) -> Range<Int>? {
        guard let word = SecretArguments(bytes: bytes).word(at: start), word.count >= 12,
            word.count.isMultiple(of: 4), bytes[word].allSatisfy(ASCIISet.base64.contains),
            bytes[word].contains(where: { ASCIISet.decimal.contains($0) || $0 == 0x3D }),
            SecretRandomness(bytes[word]).bits >= 40
        else { return nil }
        return word
    }
}

/// The two cells of a row in HTML of which the first one names the other: `<td>Passwort</td>
/// <td>…</td>`, `<dt>API key</dt><dd>…</dd>`.
struct SecretCells {
    let bytes: UnsafeBufferPointer<UInt8>

    func value(behindCellEndingAt end: Int) -> [Range<Int>] {
        guard let (name, cue) = name(endingAt: end), let cell = nextCell(behind: end + 5) else {
            return []
        }
        return SecretTable.value(in: cell, named: name, cue: cue, bytes: bytes).map { [$0] } ?? []
    }

    /// The text of the cell that ends at `end`, if it names a credential.
    private func name(endingAt end: Int) -> (Range<Int>, SecretPasswordShape.Cue)? {
        var start = end
        while start > 0, end - start <= 48, bytes[start - 1] != UInt8(ascii: ">"),
            bytes[start - 1] != 0x0A
        {
            start -= 1
        }
        while start < end, bytes[start] <= 0x20 { start += 1 }
        var stop = end
        while stop > start, bytes[stop - 1] <= 0x20 || bytes[stop - 1] == UInt8(ascii: ":") {
            stop -= 1
        }
        guard stop > start, stop - start <= 40, start > 0,
            let cue = SecretTable.cue(of: start..<stop, in: bytes)
        else { return nil }
        return (start..<stop, cue)
    }

    /// The cells below a `<th>` that names a credential. `end` is where its text ends.
    func column(headedAt end: Int) -> [Range<Int>] {
        guard bytes[end...].starts(with: "</th>".utf8), let (name, cue) = name(endingAt: end) else {
            return []
        }
        // Which cell of its row it is.
        var number = 0
        var index = end
        while index > 0, end - index < 1_024, !isTag("tr", at: index) {
            index -= 1
            if isTag("th", at: index) { number += 1 }
        }
        guard isTag("tr", at: index), number > 0 else { return [] }
        var found: [Range<Int>] = []
        var current = 0
        var isBelowHead = false
        index = end
        let limit = min(bytes.count, end + 4_096)
        while index < limit {
            if isTag("tr", at: index) {
                current = 0
                isBelowHead = true
            }
            // The next head belongs to another table.
            if isTag("thead", at: index) || isTag("table", at: index)
                || isBelowHead && isTag("th", at: index)
            {
                break
            }
            if isTag("td", at: index) {
                current += 1
                if current == number, let cell = nextCell(behind: index),
                    let value = SecretTable.value(in: cell, named: name, cue: cue, bytes: bytes)
                {
                    found.append(value)
                }
            }
            index += 1
        }
        return found
    }

    /// Whether `<name>` or `<name …>` starts at `index`.
    private func isTag(_ name: StaticString, at index: Int) -> Bool {
        let end = index + 1 + name.utf8CodeUnitCount
        guard end < bytes.count, bytes[index] == UInt8(ascii: "<"),
            bytes[end] == UInt8(ascii: ">") || bytes[end] <= 0x20
        else { return false }
        return bytes[(index + 1)..<end].elementsEqual(
            UnsafeBufferPointer(start: name.utf8Start, count: name.utf8CodeUnitCount))
    }

    /// The text of the `<td>` or `<dd>` that follows, without tags that only change its look.
    private func nextCell(behind start: Int) -> Range<Int>? {
        var index = start
        var isOpen = false
        while index < bytes.count, index - start < 240 {
            if bytes[index] <= 0x20 {
                index += 1
                continue
            }
            guard bytes[index] == UInt8(ascii: "<") else { break }
            let name = bytes[(index + 1)...].prefix(while: ASCIISet.alphanumeric.contains)
            let tag = name.map { $0 | 0x20 }
            if tag == Array("td".utf8) || tag == Array("dd".utf8) {
                if isOpen { return nil }
                isOpen = true
            } else if !isOpen || !Self.looks.contains(tag) {
                return nil
            }
            while index < bytes.count, index - start < 240, bytes[index] != UInt8(ascii: ">") {
                index += 1
            }
            index += 1
        }
        guard isOpen, index < bytes.count else { return nil }
        var end = index
        while end < bytes.count, end - index < 256, bytes[end] != UInt8(ascii: "<"),
            bytes[end] != 0x0A
        {
            end += 1
        }
        while end > index, bytes[end - 1] <= 0x20 { end -= 1 }
        return end > index ? index..<end : nil
    }

    private static let looks = NameWords.set("code b strong tt kbd span p em")
}
