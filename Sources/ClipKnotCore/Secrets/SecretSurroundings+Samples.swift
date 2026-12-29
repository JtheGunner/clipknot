/// Values someone made up: in the tests of a library, in its comments and in its manual. They are
/// words, words with digits for letters, or rows of characters. A random value stays a finding
/// there as well.
extension SecretSurroundings {
    /// Whether the value at `range` is one that an example shows. `document` is the text around it.
    func isSample(_ range: Range<Int>, in document: SecretDocument) -> Bool {
        var value = bytes[range]
        guard !value.isEmpty, value.count <= 512 else { return false }
        if Self.isRowOfBytes(value) || Self.isPlaceOfOwn(value) { return true }
        // `?secret=base32secret3232&issuer=Example`: the rest of the link belongs to it.
        if let sign = value.firstIndex(of: UInt8(ascii: "&")), sign > value.startIndex,
            value[sign...].contains(UInt8(ascii: "="))
        {
            value = value[..<sign]
        }
        guard document.isLong || document.isCode else { return false }
        if Self.isMarkedAsExample(value) || Self.isRow(value) || isSentence(range)
            || isListKey(range) || Self.isDefault(value) || Self.saysTest(value)
            || Self.isNameOfCredential(value) || isSalt(range) || Self.isDescription(value)
        {
            return true
        }
        // `"BLENDER_HYPER3D_API_KEY",` in a list of the variables that code reads.
        if isConstant(value), value.filter({ $0 == UInt8(ascii: "_") }).count > 1 { return true }
        if document.isCode, !isInTable(range) {
            return Self.isWeak(value) || isWeakText(value) || Self.isHash(value)
        }
        // A manual may be a page of notes as well, so the value has to say that it is made up.
        return document.isManual
            && (Self.isMadeUp(value) || isWeakText(value) || Self.isHash(value))
    }

    private static let examples = [
        "EXAMPLE", "XXXX", "xxxx", "****", "0000000", "....", "[REDACTED",
    ]
    .map { Array($0.utf8) }

    /// `AKIAIOSFODNN7EXAMPLE`, `glpat-xxxxxxxx`
    private static func isMarkedAsExample(_ value: Value) -> Bool { holds(value, examples) }

    /// `| Password | Kasse-Falke-669 |`: a list of logins, wherever it was pasted.
    private func isInTable(_ range: Range<Int>) -> Bool {
        let line = bytes[..<range.lowerBound].suffix(256)
        let start = line.lastIndex(of: 0x0A).map { $0 + 1 } ?? line.startIndex
        return line[start...].first { $0 != 0x20 && $0 != 0x09 } == UInt8(ascii: "|")
    }

    private static let defaults = Set(
        ("root admin password 1234 12345 123456 12345678 123456789 test secret changeme changeit "
            + "postgres mysql guest user example foobar dummy default toor letmein qwerty hunter2 1q2w3e "
            + "admin123 password123 secret123 test123 password1 passw0rd p@ssw0rd p@ssword 1q2w3e4r "
            + "1qaz2wsx 123qwe qwe123 qwe123qwe demo")
            .split(separator: " ").map { Array($0.utf8) })

    /// What images and tutorials use before someone sets a password.
    private static func isDefault(_ value: Value) -> Bool {
        guard value.count <= 16 else { return false }
        let small = value.map { (0x41...0x5A).contains($0) ? $0 | 0x20 : $0 }
        if defaults.contains(small) { return true }
        // `Admin123!`, `password0`: with the number everyone puts behind it.
        let end = small.lastIndex { !"!0123456789".utf8.contains($0) } ?? -1
        let number = small[(end + 1)...].filter { $0 != UInt8(ascii: "!") }
        return end >= 3 && defaults.contains(Array(small[...end]))
            && (number.count <= 1 || Array("123456789".utf8).starts(with: number))
    }

    private static let tests = NameWords.set(
        "test example dummy fake sample foobar mysecret mypassword yourpassword mysecretpassword")

    /// `TestSecret3`: words of which one says that nobody uses it.
    private static func saysTest(_ value: Value) -> Bool {
        guard value.count >= 8, isWeak(value) else { return false }
        let words = NameWords(value)
        return words.count > 1 && words.holds(any: tests) && words.speakOfCredential
    }

    /// `smtp-password` in the settings of a chart: the name of the entry that holds it.
    private static func isNameOfCredential(_ value: Value) -> Bool {
        value.contains { "-_".utf8.contains($0) }
            && value.allSatisfy {
                ASCIISet.lowercase.contains($0) || "-_".utf8.contains($0)
            } && NameWords(value).speakOfCredential && holdsOnlyNames(value)
    }

    private static let salts = NameWords.set("salt")

    private static let descriptions = NameWords.set(
        "random string alphanumeric placeholder replace replaceme changeme fake dummy sample "
            + "example insert here goes yours mock ignored fixture disposable")

    /// `long-and-random-string`, `fake-token-5f2a9c`: tells what belongs there or that it is none.
    private static func isDescription(_ value: Value) -> Bool {
        guard value.contains(where: { "-_ ".utf8.contains($0) }) else { return false }
        let first = NameWords(value.prefix { ASCIISet.letters.contains($0) })
        if first.holds(any: tests) || NameWords(value).holds(any: tests) && isWeak(value) {
            return true
        }
        return !value.contains(where: ASCIISet.decimal.contains)
            && NameWords(value).holds(any: descriptions) && holdsOnlyNames(value)
    }

    private static let owners = NameWords.set("your mock fake dummy example sample")

    /// `your-smtp-password`, `mock-key` in a text of any length: small letters only.
    private static func isPlaceOfOwn(_ value: Value) -> Bool {
        let words = value.split { "-_".utf8.contains($0) }
        guard words.count >= 2,
            value.allSatisfy({ ASCIISet.lowercase.contains($0) || "-_".utf8.contains($0) })
        else { return false }
        // `change-me-in-production`
        return words[0].elementsEqual("change".utf8) && words[1].elementsEqual("me".utf8)
            || NameWords(words[0]).holds(any: owners) && NameWords(value).speakOfCredential
    }

    /// A salt lies next to the hash and is no secret.
    private func isSalt(_ range: Range<Int>) -> Bool {
        range.count <= 32
            && name(before: range.lowerBound).ends(in: Self.salts)
    }

    private static let madeUp = [
        "pass", "pw", "secret", "test", "example", "demo", "foo", "bar", "change", "token", "your",
        "my", "admin", "user", "guess", "strong", "fake", "dummy", "sample", "root",
    ]
    .map { Array($0.utf8) }

    /// `mysecretpassword`, `StrongP@ss1` and `Shopware123!`, but not two words of their own.
    private static func isMadeUp(_ value: Value) -> Bool {
        guard isWeak(value) else { return false }
        // `T0pS3cr3t` says it as well.
        let read = words(in: withoutEscapes(value)).text.filter { $0 != 0x20 }.map { $0 | 0x20 }
        return Self.holds(value, [Array("123".utf8)])
            || read.withUnsafeBufferPointer { holds($0[...], madeUp) }
    }

    /// The entries of a list that are named by `"key": "0198f4be-…"`, one after the other.
    private func isListKey(_ range: Range<Int>) -> Bool {
        let front = Array("\"key\": \"".utf8)
        guard range.count == 36, range.lowerBound > front.count,
            bytes[..<range.lowerBound].suffix(front.count).elementsEqual(front)
        else { return false }
        return Self.holds(bytes[range.upperBound...].prefix(1_000), [front])
            || Self.holds(bytes[..<(range.lowerBound - front.count)].suffix(1_000), [front])
    }

    private static let placesToFill = [
        "-YOUR", "-xxx", "_YOUR", "/T00000000/", "/REPLACE", "/YOUR", "<YOUR", "/XXX",
    ].map {
        Array($0.utf8)
    }

    /// The key that AWS prints in its own manual, or `…/services/YOUR/WEBHOOK/URL`, in a file and
    /// not alone.
    func isDocumentedKey(_ range: Range<Int>, in document: SecretDocument) -> Bool {
        (document.isLong || document.isCode)
            && (isDeclared(range) || Self.isMarkedAsExample(bytes[range])
                || Self.isRow(bytes[range])
                || bytes[range].contains(0x5F) && Self.isWeak(bytes[range].dropFirst(5))
                || Self.holds(bytes[range], Self.placesToFill))
    }

    /// `def test_utf8_data_from_a_to_b`: the name of a function.
    private func isDeclared(_ range: Range<Int>) -> Bool {
        let front = bytes[max(0, range.lowerBound - 5)..<range.lowerBound]
        return front.suffix(4).elementsEqual("def ".utf8) || front.elementsEqual("func ".utf8)
    }

    // MARK: - Rows

    /// `707172737475…`: at least 16 bytes of which each follows the one before. No key is made so.
    private static func isRowOfBytes(_ value: Value) -> Bool {
        guard value.count >= 32, value.allSatisfy(ASCIISet.hex.contains) else { return false }
        let digits = value.compactMap(digit)
        let numbers = stride(from: 0, to: digits.count - 1, by: 2).map {
            digits[$0] << 4 | digits[$0 + 1]
        }
        let steps = zip(numbers, numbers.dropFirst()).filter { $1 == $0 &+ 1 }.count
        return steps * 10 >= (numbers.count - 1) * 9
    }

    /// `abcd1234efgh5678`, `00010203040506`, also as the bytes that Base64 or hexadecimal digits
    /// stand for.
    private static func isRow(_ value: Value) -> Bool {
        let characters = value.filter(ASCIISet.alphanumeric.contains)
        guard characters.count >= 8 else { return false }
        if share(ofStepsIn: characters) >= 0.7 { return true }
        guard characters.count >= 20 else { return false }
        if characters.allSatisfy(ASCIISet.hex.contains) {
            let digits = characters.compactMap(digit)
            let numbers = stride(from: 0, to: digits.count - 1, by: 2).map {
                digits[$0] << 4 | digits[$0 + 1]
            }
            return share(ofStepsIn: numbers) >= 0.7
        }
        let last = value.split(separator: UInt8(ascii: ".")).last ?? value
        return share(ofStepsIn: decoded(last)) >= 0.6
    }

    /// The share of neighbours that are the same or follow each other.
    private static func share(ofStepsIn numbers: [UInt8]) -> Double {
        guard numbers.count >= 8 else { return 0 }
        let steps = zip(numbers, numbers.dropFirst()).filter { abs(Int($0) - Int($1)) <= 1 }.count
        return Double(steps) / Double(numbers.count - 1)
    }

    private static func digit(_ character: UInt8) -> UInt8? {
        switch character {
        case 0x30...0x39: character - 0x30
        case 0x41...0x46: character - 0x41 + 10
        case 0x61...0x66: character - 0x61 + 10
        default: nil
        }
    }

    /// The bytes that Base64 stands for, up to the first character that does not belong to it.
    static func decoded(_ value: Value) -> [UInt8] {
        var bits: UInt32 = 0
        var result: [UInt8] = []
        for (offset, character) in value.prefix(256).enumerated() {
            let plain: UInt8 =
                switch character {
                case UInt8(ascii: "-"): UInt8(ascii: "+")
                case UInt8(ascii: "_"): UInt8(ascii: "/")
                default: character
                }
            guard let sextet = sextet(plain) else { break }
            bits = bits << 6 | UInt32(sextet)
            if offset % 4 != 0 {
                result.append(UInt8(truncatingIfNeeded: bits >> UInt32(6 - 2 * (offset % 4))))
            }
        }
        return result
    }

    // MARK: - Words

    /// Whether the value is made of words: `secret123`, `v3ryS3cur3P4ss`, `hunter2`, or so short
    /// that it is no key. Random characters have pairs that no word has, and change between
    /// capitals, small letters and digits every few places.
    static func isWeak(_ value: Value) -> Bool {
        let plain = withoutEscapes(value)
        if plain.filter({ ASCIISet.alphanumeric.contains($0) || $0 >= 0x80 }).count < 8 {
            return true
        }
        let (text, digits, numbers, replaced, series) = words(in: plain)
        var letters = 0
        var pairs = 0
        var common = 0
        for word in text.split(separator: 0x20) {
            let randomness = word.withUnsafeBufferPointer { SecretRandomness($0[...]) }
            letters += word.count
            pairs += randomness.pairs
            common += randomness.commonPairs
            // Every word has to read as one: `Puff+9zgXH_419` holds something else.
            if randomness.pairs >= 3, randomness.wordShare < 0.5 { return false }
            if randomness.pairs == 2, randomness.commonPairs == 0 { return false }
            // `VECag`: capitals stand at the start of a word or all over it.
            let isOfCapitals = word.allSatisfy { !ASCIISet.lowercase.contains($0) }
            if !isOfCapitals, word.dropFirst().contains(where: { (0x41...0x5A).contains($0) }) {
                return false
            }
        }
        if letters == 0 { return digits <= 10 }
        let loose = text.split(separator: 0x20).filter { $0.count < 3 }.map(\.count).reduce(0, +)
        guard numbers <= 2, loose * 4 <= letters, digits * 2 <= letters || digits <= 4 else {
            return false
        }
        // The more is read into it, the clearer the words have to be.
        return pairs >= (series > 0 ? 3 : 4) && replaced * 3 <= letters
            && Double(common) >= (replaced > 0 ? 0.75 : 0.65) * Double(pairs)
    }

    /// The words of `plain` with blanks between them, and how many digits in how many numbers stand
    /// there. A digit between two letters is read as the letter it stands for.
    private static func words(in plain: [UInt8]) -> (
        text: [UInt8], digits: Int, numbers: Int, replaced: Int, series: Int
    ) {
        var text: [UInt8] = []
        var digits = 0
        var numbers = 0
        var replaced = 0
        var series = 0
        var index = 0
        while index < plain.count {
            let byte = plain[index]
            if ASCIISet.decimal.contains(byte) {
                var end = index
                while end < plain.count, ASCIISet.decimal.contains(plain[end]) { end += 1 }
                let run = plain[index..<end]
                if index > 0, end < plain.count, run.count <= 2,
                    ASCIISet.letters.contains(plain[index - 1]),
                    ASCIISet.letters.contains(plain[end]),
                    run.allSatisfy({ leet[$0] != nil })
                {
                    text += run.compactMap { leet[$0] }
                    replaced += run.count
                } else {
                    text.append(0x20)
                    numbers += 1
                    // `1234` is as good as a word.
                    let isSeries =
                        run.count > 2 && zip(run, run.dropFirst()).allSatisfy { $1 == $0 + 1 }
                    if isSeries { series += 1 } else { digits += run.count }
                }
                index = end
                continue
            }
            if ASCIISet.letters.contains(byte) {
                if (0x41...0x5A).contains(byte), text.last.map(ASCIISet.lowercase.contains) ?? false
                {
                    text.append(0x20)
                }
                text.append(byte)
            } else if let letter = leet[byte], index > 0, index + 1 < plain.count,
                ASCIISet.letters.contains(plain[index + 1])
            {
                text.append(letter)
            } else if byte < 0x80 {
                text.append(0x20)
            }
            index += 1
        }
        return (text, digits, numbers, replaced, series)
    }

    private static let leet: [UInt8: UInt8] = Dictionary(
        uniqueKeysWithValues: zip("013457$@!".utf8, "oleastsai".utf8).map { ($0, $1) })

    /// `%40`, `\n` and `\u00e9` count as one character that is neither letter nor digit.
    private static func withoutEscapes(_ value: Value) -> [UInt8] {
        var plain: [UInt8] = []
        var index = value.startIndex
        while index < value.endIndex {
            let byte = value[index]
            let rest = value[(index + 1)...]
            if byte == UInt8(ascii: "%"), rest.count >= 2,
                rest.prefix(2).allSatisfy(ASCIISet.hex.contains)
            {
                plain.append(0x2E)
                index += 3
            } else if byte == UInt8(ascii: "\\"), let next = rest.first {
                plain.append(0x2E)
                index += next == UInt8(ascii: "u") ? min(6, value.endIndex - index) : 2
            } else {
                plain.append(byte)
                index += 1
            }
        }
        return plain
    }

    /// Base64 of `user:pass` or `my secret`, as a test shows it.
    private func isWeakText(_ value: Value) -> Bool {
        var text = Self.decoded(value)
        if text.last == 0x0A { text.removeLast() }
        guard text.count >= 5, text.allSatisfy({ (0x20..<0x7F).contains($0) }) else { return false }
        let start = text.firstIndex(of: UInt8(ascii: ":")).map { $0 + 1 } ?? 0
        return text[start...].withUnsafeBufferPointer { Self.isWeak($0[...]) }
    }

    private static let hashes = [
        "$2a$", "$2b$", "$2y$", "$argon2", "$pbkdf2", "$scrypt$", "$apr1$", "$1$", "$5$", "$6$",
        "$7$", "pbkdf2", "argon2", "scrypt:", "{SSHA", "{SHA", "SCRAM-SHA",
    ]
    .map { Array($0.utf8) }

    /// The hash of a password, which a test compares with.
    private static func isHash(_ value: Value) -> Bool {
        let head = value.prefix(48)
        return hashes.contains(where: head.starts) || holds(head, Array(hashes.prefix(9)))
    }

    // MARK: - Sentences

    /// Several words in quotes, as in a translation or a message.
    private func isSentence(_ range: Range<Int>) -> Bool {
        let value = bytes[range]
        guard range.lowerBound > 0, "\"'`>".utf8.contains(bytes[range.lowerBound - 1]) else {
            return false
        }
        let words = value.split { $0 == 0x20 }
        // The value of a translation may have been cut at its first blank.
        let goesOn = range.upperBound < bytes.count && bytes[range.upperBound] == 0x20
        guard
            words.count >= 4 || goesOn || words.count >= 2 && value.contains(where: { $0 >= 0x80 })
                || words.count == 1 && value.last.map({ ".:".utf8.contains($0) }) ?? false
        else { return false }
        let plain = words.filter { word in
            word.allSatisfy {
                $0 >= 0x80 || ASCIISet.letters.contains($0) || ".,:;!?'-()/".utf8.contains($0)
            }
        }
        return plain.count * 4 >= words.count * 3
    }
}
