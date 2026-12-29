/// Credentials whose name stands in another line, item or sentence: what a command printed when it
/// was asked for a key, the item behind an option in a list of arguments, a literal that a
/// function compares with a password, the default a sentence later.
struct SecretPlaces {
    typealias Bytes = UnsafeBufferPointer<UInt8>

    let bytes: Bytes

    // MARK: - What a command printed

    /// `$ acme apikey show` and the key alone on the next line. `line` is where the command
    /// starts, `name` what it is asked for.
    func answer(toCommandAt line: Int, behind name: Int) -> Range<Int>? {
        guard line + 2 < name, "$>%".utf8.contains(bytes[line]), bytes[line + 1] == 0x20 else {
            return nil
        }
        var end = name
        while end < bytes.count, end - line < 512, bytes[end] != 0x0A { end += 1 }
        guard end + 12 < bytes.count, bytes[end] == 0x0A, bytes[end - 1] != UInt8(ascii: "\\")
        else { return nil }
        let start = end + 1
        var stop = start
        while stop < bytes.count, stop - start <= 256, bytes[stop] > 0x20 { stop += 1 }
        guard (12...256).contains(stop - start),
            stop == bytes.count || "\r\n".utf8.contains(bytes[stop])
        else { return nil }
        let value = SecretValueReader.Value(
            range: start..<stop, isQuoted: false, isAssigned: true)
        return SecretValueReader.isCredential(value, in: bytes, name: .weak)
            || SecretPasswordShape.isUnmistakable(bytes[start..<stop])
            ? start..<stop : nil
    }

    /// `>>> entry.password` and what the prompt of Python answers, in quotes. `name` is where the
    /// question ends.
    func answer(toPromptAt line: Int, behind name: Int) -> Range<Int>? {
        guard line + 4 < name, bytes[line..<(line + 4)].elementsEqual(">>> ".utf8),
            name + 2 < bytes.count
        else { return nil }
        var index = name
        while index < bytes.count, index - name < 24, ")]\"'".utf8.contains(bytes[index]) {
            index += 1
        }
        guard index + 2 < bytes.count, bytes[index] == 0x0A,
            "\"'".utf8.contains(bytes[index + 1])
        else { return nil }
        let start = index + 2
        var stop = start
        while stop < bytes.count, stop - start <= 256, bytes[stop] != bytes[index + 1],
            bytes[stop] > 0x20
        {
            stop += 1
        }
        guard stop < bytes.count, bytes[stop] == bytes[index + 1], stop - start >= 8 else {
            return nil
        }
        return start..<stop
    }

    /// `role-id: …` and `secret-id: <UUID>`: of the two halves of such a login the second one is
    /// the password, though it is written like an identifier.
    func secretOfRole(behind name: Range<Int>) -> Range<Int>? {
        let words = bytes[name].filter(ASCIISet.alphanumeric.contains).map { $0 | 0x20 }
        guard words.suffix(8).elementsEqual("secretid".utf8) else { return nil }
        var start = name.upperBound
        while start < bytes.count, start - name.upperBound < 16,
            "\"': =\\".utf8.contains(bytes[start])
        {
            start += 1
        }
        guard start > name.upperBound, start + 36 <= bytes.count,
            SecretSurroundings.isUUID(bytes[start..<(start + 36)])
        else { return nil }
        // `87654321-4321-4321-…`: made up.
        if bytes[(start + 9)..<(start + 13)].elementsEqual(bytes[(start + 14)..<(start + 18)]) {
            return nil
        }
        let around = max(0, name.lowerBound - 240)..<min(bytes.count, start + 240)
        var index = around.lowerBound
        while index + 7 <= around.upperBound {
            let word = bytes[index..<(index + 7)].filter(ASCIISet.alphanumeric.contains)
            if bytes[index] | 0x20 == UInt8(ascii: "r"),
                word.map({ $0 | 0x20 }).starts(with: "roleid".utf8)
            {
                return start..<(start + 36)
            }
            index += 1
        }
        return nil
    }

    // MARK: - Lists of arguments

    /// `"--db-password", "…"` and the same as items of YAML. `end` is where the option ends.
    func item(behindOption end: Int) -> Range<Int>? {
        var index = end
        func skipBlanks() {
            while index < bytes.count, index - end < 80, bytes[index] <= 0x20 { index += 1 }
        }
        guard index < bytes.count else { return nil }
        let quote = "\"'".utf8.contains(bytes[index]) ? bytes[index] : nil
        if quote != nil { index += 1 }
        guard index < bytes.count else { return nil }
        if quote != nil, bytes[index] == UInt8(ascii: ",") {
            index += 1
            skipBlanks()
        } else {
            guard "\r\n".utf8.contains(bytes[index]) else { return nil }
            skipBlanks()
            guard index + 1 < bytes.count, bytes[index] == UInt8(ascii: "-"),
                bytes[index + 1] == 0x20
            else { return nil }
            index += 2
        }
        guard index < bytes.count else { return nil }
        let closing = "\"'".utf8.contains(bytes[index]) ? bytes[index] : nil
        if closing != nil { index += 1 }
        let start = index
        while index < bytes.count, index - start <= 256, bytes[index] > 0x20,
            bytes[index] != closing
        {
            index += 1
        }
        let isWhole =
            index == bytes.count || closing.map { bytes[index] == $0 } ?? (bytes[index] <= 0x20)
        // `ttl=60` is a setting of its own.
        guard isWhole, index - start >= 6,
            !bytes[start..<index].dropLast(2).contains(UInt8(ascii: "="))
        else { return nil }
        return start..<index
    }

    /// The part behind the colon of `user:password`.
    func password(ofPair pair: Range<Int>) -> Range<Int>? {
        guard let colon = bytes[pair].firstIndex(of: UInt8(ascii: ":")), colon > pair.lowerBound,
            bytes[pair.lowerBound..<colon].allSatisfy({
                ASCIISet.dotted.contains($0) || $0 == UInt8(ascii: "@")
            })
        else { return nil }
        return colon + 1..<pair.upperBound
    }

    // MARK: - Arguments of a function that checks or sets a password

    /// The literals in `checkPassphrase(hash, []byte("…"))` that look like a password. The first
    /// argument may be anything: the user, the hash or the record.
    func literals(inCallAt open: Int) -> [Range<Int>] {
        guard open < bytes.count, bytes[open] == UInt8(ascii: "(") else { return [] }
        var found: [Range<Int>] = []
        var depth = 0
        var index = open
        let limit = min(bytes.count, open + 512)
        while index < limit {
            let byte = bytes[index]
            if byte == UInt8(ascii: "(") {
                depth += 1
            } else if byte == UInt8(ascii: ")") {
                depth -= 1
                if depth == 0 { break }
            } else if byte == UInt8(ascii: ";") || byte == UInt8(ascii: "{") {
                break
            } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                var end = index + 1
                while end < limit, bytes[end] != byte, bytes[end] != 0x0A {
                    end += bytes[end] == UInt8(ascii: "\\") ? 2 : 1
                }
                guard end < limit, bytes[end] == byte else { break }
                let literal = index + 1..<end
                if literal.count >= 8, !bytes[literal].contains(where: { $0 <= 0x20 }),
                    SecretPasswordShape.fits(bytes[literal], .login)
                {
                    found.append(literal)
                }
                index = end
            }
            index += 1
        }
        return found
    }

    // MARK: - The default in the next sentence

    private static let standard = Array("efault".utf8)
    private static let links = NameWords.set("to is value values")

    /// `The password of the root user. Defaults to …`: the value the sentence behind gives.
    func standard(behind end: Int) -> Range<Int>? {
        var index = end
        let limit = min(bytes.count, end + 160)
        var isFound = false
        while index + 8 < limit, bytes[index] != 0x0A {
            guard bytes[index] | 0x20 == UInt8(ascii: "d"),
                bytes[(index + 1)...].starts(with: Self.standard)
            else {
                index += 1
                continue
            }
            index += 7
            if index < limit, bytes[index] == UInt8(ascii: "s") { index += 1 }
            isFound = true
            break
        }
        guard isFound, index < limit, " :".utf8.contains(bytes[index]) else { return nil }
        var isLinked = false
        while index < limit {
            while index < limit, " :*(".utf8.contains(bytes[index]) {
                if bytes[index] == UInt8(ascii: ":") { isLinked = true }
                index += 1
            }
            var start = index
            while start < limit, "`\"'".utf8.contains(bytes[start]) { start += 1 }
            var stop = start
            while stop < bytes.count, stop - start <= 64, bytes[stop] > 0x20,
                !"`\"'".utf8.contains(bytes[stop])
            {
                stop += 1
            }
            if start == index, Self.links.contains(bytes[start..<stop].map { $0 | 0x20 }) {
                isLinked = true
                index = stop
                continue
            }
            while start == index, stop > start, ".,;)*".utf8.contains(bytes[stop - 1]) {
                stop -= 1
            }
            let value = bytes[start..<stop]
            guard isLinked, stop > start,
                SecretPasswordShape.fits(value, .login)
                    || SecretPosition(bytes: bytes).isMixed(value)
            else { return nil }
            return start..<stop
        }
        return nil
    }

    // MARK: - Labels in other scripts

    struct Label {
        let count: Int
        let cue: SecretPasswordShape.Cue
    }

    private static let labels: [(word: [UInt8], cue: SecretPasswordShape.Cue)] = {
        let passwords = "密码 密碼 口令 パスワード 비밀번호 пароль".split(separator: " ")
        let keys = "密钥 密鑰".split(separator: " ")
        return passwords.map { (Array($0.utf8), .password) } + keys.map { (Array($0.utf8), .key) }
    }()
    /// The first bytes of these labels.
    static let labelStarts = Set(labels.map { $0.word[0] })

    /// A word for a credential in Chinese, Japanese, Korean or Russian that stands at `index`.
    func label(at index: Int) -> Label? {
        for label in Self.labels where bytes[index...].starts(with: label.word) {
            return Label(count: label.word.count, cue: label.cue)
        }
        return nil
    }
}
