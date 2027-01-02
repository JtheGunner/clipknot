/// Passwords their place gives away, however simple they are: in the arguments of a function that
/// connects, in a connection string, in an element or setting of XML.
struct SecretPosition {
    let bytes: UnsafeBufferPointer<UInt8>

    /// Whether `value` is the password of such a place. `name` names it.
    func isPassword(_ value: SecretValueReader.Value, name: Range<Int>) -> Bool {
        let slice = bytes[value.range]
        guard slice.count >= 4, slice.count <= 256, value.range.lowerBound > name.upperBound,
            NameWords(bytes[name]).endsWithPassword
        else { return false }
        if isElement(name) || value.range.lowerBound - name.upperBound <= 3,
            isElementValue(value.range)
        {
            return isOwnValue(slice, isStrict: true)
        }
        guard value.range.lowerBound - name.upperBound <= 24 else { return false }
        if isSetting(name, value) || isConnectionString(name, value) {
            return isOwnValue(slice, isStrict: false)
        }
        // `--master-user-password 'Gr33n!…' \\`
        if isOption(name), !value.isAssigned { return isMixed(slice) }
        // `machine host login user password …` in a .netrc.
        if !value.isAssigned, value.range.lowerBound == name.upperBound + 1 {
            let before = max(0, name.lowerBound - 200)..<name.lowerBound
            return holds(Self.netrcLogin, in: before) && holds(Self.netrcMachine, in: before)
                && isOwnValue(slice, isStrict: false)
        }
        if isFormField(name, value) { return isOwnValue(slice, isStrict: true) }
        if isSettingLine(name, value) { return true }
        guard value.isQuoted, value.isAssigned else { return false }
        return isMixed(slice) || isPassphrase(slice)
            || isArgument(name) && isOwnValue(slice, isStrict: false)
    }

    /// Whether `name` is an option: `--db-password`, or `—password` with the dash macOS put in place
    /// of a typed `--`. No other name counts behind that dash.
    func isOption(_ name: Range<Int>) -> Bool {
        if bytes[name.lowerBound] == UInt8(ascii: "-") { return true }
        return bytes[name].elementsEqual("password".utf8) && isBehindEmDash(name.lowerBound)
    }

    /// `—password —port=5432`: an option, and what follows is no value but the next one.
    func isOptionBeforeOption(_ name: Range<Int>) -> Bool {
        var index = name.upperBound
        while index < bytes.count, index - name.upperBound < 16, bytes[index] == 0x20 { index += 1 }
        guard index > name.upperBound, index < bytes.count else { return false }
        let rest = bytes[index...]
        let dash = rest.starts(with: "-".utf8) ? 1 : rest.starts(with: "—".utf8) ? 3 : 0
        guard dash > 0, index + dash < bytes.count, bytes[index + dash] > 0x20 else { return false }
        return isOption(name)
    }

    /// Whether a `—` that belongs to no word stands right in front of `index`.
    func isBehindEmDash(_ index: Int) -> Bool {
        guard index >= 3, bytes[index - 3] == 0xE2, bytes[index - 2] == 0x80,
            bytes[index - 1] == 0x94
        else { return false }
        var start = index - 3
        while start > 0, index - start < 7 {
            start -= 1
            if bytes[start] & 0xC0 != 0x80 { break }
        }
        let before = String(decoding: bytes[start..<(index - 3)], as: UTF8.self)
        guard let scalar = before.unicodeScalars.last else { return true }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
            .nonspacingMark, .spacingMark, .enclosingMark,
            .decimalNumber, .letterNumber, .otherNumber:
            return false
        default: return scalar != "_" && scalar != "-"
        }
    }

    /// `sudo_pass=winter2024!`, `pass: hunter2x`: a line that only sets the password. What reads
    /// like the name of a variable counts only with several digits or a mark in it.
    private func isSettingLine(_ name: Range<Int>, _ value: SecretValueReader.Value) -> Bool {
        let slice = bytes[value.range]
        guard slice.count >= 6, slice.count <= 64, value.isAssigned,
            name.lowerBound == lineStart(name.lowerBound, reach: 128)
                || bytes[lineStart(name.lowerBound, reach: 128)..<name.lowerBound]
                    .allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == UInt8(ascii: "-") }),
            isAssignment(behind: name.upperBound),
            !slice.contains(where: { $0 <= 0x20 || "(){}[]<>/|\\\"'`".utf8.contains($0) }),
            !"$%@.&#*:=".utf8.contains(slice[slice.startIndex]),
            !SecretValueReader.holdsPlaceholder(slice)
        else { return false }
        var end = value.range.upperBound + (value.isQuoted ? 1 : 0)
        while end < bytes.count, bytes[end] == 0x20 || bytes[end] == 0x0D { end += 1 }
        guard end >= bytes.count || bytes[end] == 0x0A || bytes[end] == UInt8(ascii: "#") else {
            return false
        }
        let randomness = SecretRandomness(slice)
        guard randomness.digits > 0, randomness.letters > 1, randomness.bits >= 18,
            randomness.longestRepeat < 5
        else { return false }
        return value.isQuoted || randomness.digits > 2 || randomness.bits >= 30
            || slice.contains(where: { "!@#$%^&*+;,?~".utf8.contains($0) })
            || bytes[name.upperBound] == UInt8(ascii: "=")
                && bytes[name].allSatisfy(ASCIISet.word.contains)
    }

    /// Whether `:` or `=` follows, perhaps behind blanks.
    private func isAssignment(behind end: Int) -> Bool {
        var index = end
        while index < bytes.count, bytes[index] == 0x20, index - end < 16 { index += 1 }
        return index < bytes.count && ":=".utf8.contains(bytes[index])
    }

    /// `Secr3t@123`: letters, digits and a character no name holds.
    func isMixed(_ value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        guard value.count >= 8, value.count <= 40, let first = value.first,
            !"$%/@.&#*:".utf8.contains(first),
            !value.contains(where: { $0 <= 0x20 || "(){}[]<>=/|\\:".utf8.contains($0) }),
            !SecretValueReader.holdsPlaceholder(value)
        else { return false }
        let randomness = SecretRandomness(value)
        let marks = value.filter { "!@#$%^&*+;,?~".utf8.contains($0) }.count
        return marks > 0 && randomness.digits > 0 && randomness.letters > 1
            && randomness.bits >= 24 && randomness.longestRepeat < 5
    }

    /// `MyGardenGrowsEverGreen`: a sentence of at least five words, which names nothing in code.
    private func isPassphrase(_ value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        value.count >= 16 && value.count <= 64
            && value.allSatisfy { $0 | 0x20 >= 0x61 && $0 | 0x20 <= 0x7A }
            && value.count(where: { $0 < 0x61 }) >= 5
            && zip(value, value.dropFirst()).allSatisfy { $0 >= 0x61 || $1 >= 0x61 }
            && !NameWords(value).speakOfCredential
    }

    private static let standIns = NameWords.set(
        "password passwd pass pwd secret string none null nil true false xxxx test user username "
            + "root admin placeholder example changeme "
            + "required text hidden value yourpassword mypassword"
    )

    /// Neither a placeholder nor a reference. Where the place is less certain, a word is none.
    private func isOwnValue(_ value: Slice<UnsafeBufferPointer<UInt8>>, isStrict: Bool) -> Bool {
        guard !value.contains(where: { $0 <= 0x20 || $0 == UInt8(ascii: "{") }),
            !"$<%*@/[(".utf8.contains(value[value.startIndex]),
            !Self.standIns.contains(value.map { $0 >= 0x41 && $0 <= 0x5A ? $0 | 0x20 : $0 })
        else { return false }
        let randomness = SecretRandomness(value)
        guard randomness.longestRepeat < 5 else { return false }
        if isStrict { return randomness.digits > 0 && randomness.bits >= 20 }
        return randomness.digits + randomness.symbols > 0 || randomness.upper > 0
            || randomness.wordShare < 0.6
    }

    // MARK: - Places

    /// `<Password>`, also with attributes behind the name.
    private func isElement(_ name: Range<Int>) -> Bool {
        name.lowerBound > 0 && bytes[name.lowerBound - 1] == UInt8(ascii: "<")
    }

    private func isElementValue(_ value: Range<Int>) -> Bool {
        value.lowerBound > 0 && value.upperBound + 1 < bytes.count
            && bytes[value.lowerBound - 1] == UInt8(ascii: ">")
            && bytes[value.upperBound] == UInt8(ascii: "<")
            && bytes[value.upperBound + 1] == UInt8(ascii: "/")
    }

    /// `<add key="…Password" value="…">`, `<input type="password" value="…">`.
    private func isSetting(_ name: Range<Int>, _ value: SecretValueReader.Value) -> Bool {
        guard value.isQuoted,
            holds(Self.valueAttribute, in: name.upperBound..<value.range.lowerBound)
        else { return false }
        var index = name.lowerBound
        while index > 0, name.lowerBound - index < 120, bytes[index - 1] != 0x0A,
            bytes[index - 1] != UInt8(ascii: ">")
        {
            index -= 1
            if bytes[index] == UInt8(ascii: "<") { return true }
        }
        return false
    }

    private static let netrcLogin = Array("login ".utf8)
    private static let netrcMachine = Array("machine ".utf8)
    private static let valueAttribute = Array(" value=".utf8)

    private static let connectionNames = SecretEndings([
        "server=", "data source=", "uid=", "user id=", "userid=", "user=", "host=", "database=",
        "initial catalog=", "username=", "driver=",
    ])

    /// `Server=…;Uid=…;Pwd=…`.
    private func isConnectionString(_ name: Range<Int>, _ value: SecretValueReader.Value) -> Bool {
        guard name.upperBound < bytes.count, bytes[name.upperBound] == UInt8(ascii: "="),
            value.range.lowerBound == name.upperBound + 1
        else { return false }
        let line = lineStart(name.lowerBound, reach: 256)
        guard bytes[line..<name.lowerBound].contains(UInt8(ascii: ";")) else { return false }
        return Self.connectionNames.isAny(in: bytes[line..<name.lowerBound])
    }

    /// `username=…&password=…`, what a form sends.
    private func isFormField(_ name: Range<Int>, _ value: SecretValueReader.Value) -> Bool {
        guard name.lowerBound > 0, bytes[name.lowerBound - 1] == UInt8(ascii: "&"),
            bytes[name.upperBound] == UInt8(ascii: "="), value.range.count >= 6
        else { return false }
        let start = lineStart(name.lowerBound, reach: 128)
        return Self.connectionNames.isAny(in: bytes[start..<name.lowerBound])
    }

    private static let connects = SecretEndings([
        "connect(", "connection(", "createpool(", "connector(",
    ])

    /// `connect(host='…', passwd='…')`, on one line or several.
    private func isArgument(_ name: Range<Int>) -> Bool {
        let from = max(0, name.lowerBound - 300)
        return Self.connects.isAny(in: bytes[from..<name.lowerBound])
    }

    // MARK: - Configurations of network devices

    /// `password 7 0822455D0A16`, `secret 5 $1$…`: the number says how the value is encoded.
    func deviceSecret(behind end: Int) -> Range<Int>? {
        guard end + 6 < bytes.count, bytes[end] == 0x20, "056789".utf8.contains(bytes[end + 1]),
            bytes[end + 2] == 0x20
        else { return nil }
        let start = end + 3
        var stop = start
        while stop < bytes.count, bytes[stop] > 0x20, stop - start < 200 { stop += 1 }
        let value = bytes[start..<stop]
        let isEncoded = value.first == UInt8(ascii: "$") && value.count > 12
        guard
            isEncoded
                || value.count >= 8 && value.allSatisfy(ASCIISet.hex.contains)
                    && value.contains(where: ASCIISet.decimal.contains)
        else { return nil }
        return start..<stop
    }

    /// `snmp-server community <name> RO`: the name works like a password.
    func community(behind end: Int) -> Range<Int>? {
        guard end < bytes.count, bytes[end] == 0x20 else { return nil }
        var stop = end + 1
        while stop < bytes.count, bytes[stop] > 0x20, stop - end < 64 { stop += 1 }
        let value = bytes[(end + 1)..<stop]
        guard value.count >= 4, !value.elementsEqual("public".utf8),
            !value.elementsEqual("private".utf8), !SecretValueReader.holdsPlaceholder(value),
            !"<${%[\"'".utf8.contains(value[value.startIndex])
        else { return nil }
        return end + 1..<stop
    }

    // MARK: - Encoded pairs

    /// Whether `range` is the Base64 of `user:password`, however short.
    func isEncodedPair(_ range: Range<Int>) -> Bool {
        guard range.count >= 8, let text = encodedText(range),
            let colon = text.firstIndex(of: UInt8(ascii: ":")), colon + 2 < text.count
        else { return false }
        let password = text[(colon + 1)...].map { $0 | 0x20 }
        return !Self.standIns.contains(password)
    }

    /// What `range` says in Base64; nil when that is no readable text.
    func encodedText(_ range: Range<Int>) -> [UInt8]? {
        guard range.count <= 400, range.count.isMultiple(of: 4) else { return nil }
        var bits: UInt32 = 0
        var held = 0
        var text: [UInt8] = []
        for byte in bytes[range] {
            let value: UInt32
            switch byte {
            case 0x41...0x5A: value = UInt32(byte - 0x41)
            case 0x61...0x7A: value = UInt32(byte - 0x61) + 26
            case 0x30...0x39: value = UInt32(byte - 0x30) + 52
            case UInt8(ascii: "+"): value = 62
            case UInt8(ascii: "/"): value = 63
            case UInt8(ascii: "="): continue
            default: return nil
            }
            bits = bits << 6 | value
            held += 6
            if held >= 8 {
                held -= 8
                let character = UInt8(truncatingIfNeeded: bits >> UInt32(held))
                guard character >= 0x20, character < 0x7F else { return nil }
                text.append(character)
            }
        }
        return text
    }

    // MARK: - Reading

    private func lineStart(_ index: Int, reach: Int) -> Int {
        var start = index
        while start > 0, index - start < reach, bytes[start - 1] != 0x0A { start -= 1 }
        return start
    }

    /// `word`, in lower case, in any letter case.
    private func holds(_ word: [UInt8], in range: Range<Int>) -> Bool {
        guard range.count >= word.count else { return false }
        for start in range.lowerBound...(range.upperBound - word.count) {
            var offset = 0
            while offset < word.count {
                let byte = bytes[start + offset]
                if (byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte) != word[offset] { break }
                offset += 1
            }
            if offset == word.count { return true }
        }
        return false
    }
}
