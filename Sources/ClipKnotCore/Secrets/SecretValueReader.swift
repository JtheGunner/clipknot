/// Reads the value behind a name, whatever a language or format writes between the two, and judges
/// values by how random they are.
struct SecretValueReader {
    struct Value {
        let range: Range<Int>
        let isQuoted: Bool
        /// Whether something between name and value ties them together.
        let isAssigned: Bool
    }

    let bytes: UnsafeBufferPointer<UInt8>
    /// Between the two, no character ends a value without quotes. Remembered, as every name on a
    /// long line without blanks has a value that ends at the same place.
    private var openRun = 0..<0

    init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    private static let longestGap = 48
    private static let longestValue = 512
    /// Words that may stand between a name and its value: a type, a scheme or a function.
    private static let fillers = SecretWordSet(
        "string str char const final value bearer basic token text varchar byte bytes is default "
            + "nsstring std optional some new static public private var let env apikey literal val "
            + "ist lautet content data")

    /// The value behind a name that ends at `end`.
    mutating func value(behind end: Int) -> Value? {
        var index = end
        let limit = min(bytes.count, end + Self.longestGap)
        var quote: UInt8?
        var isAssigned = false
        var lineBreaks = 0
        while index < limit {
            let byte = bytes[index]
            switch byte {
            case UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "`"):
                quote = byte
                index += 1
            case UInt8(ascii: "&") where isEscapedQuote(at: index):
                quote = byte
                while bytes[index] != UInt8(ascii: ";") { index += 1 }
                index += 1
            case UInt8(ascii: "\n"):
                lineBreaks += 1
                quote = nil
                if lineBreaks > 1 { return nil }
                index += 1
            case UInt8(ascii: ":"), UInt8(ascii: "="), UInt8(ascii: ","), UInt8(ascii: "("),
                UInt8(ascii: ">"), UInt8(ascii: "|"):
                isAssigned = true
                quote = nil
                index += 1
            case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\r"), UInt8(ascii: "\\"),
                UInt8(ascii: "."), UInt8(ascii: "?"), UInt8(ascii: "["), UInt8(ascii: "]"),
                UInt8(ascii: "{"), UInt8(ascii: "@"), UInt8(ascii: "&"), UInt8(ascii: "*"),
                UInt8(ascii: ")"), UInt8(ascii: "-"), UInt8(ascii: "~"), UInt8(ascii: "+"),
                UInt8(ascii: "!"):
                if byte != UInt8(ascii: "\\") { quote = nil }
                index += 1
            case UInt8(ascii: "<"):
                // `<Password><Value>…`, `<key>Password</key><string>…`.
                guard let inner = endOfTag(from: index) else { return nil }
                isAssigned = true
                quote = nil
                index = inner
            default:
                guard index > end else { return nil }
                let wordEnd = endOfWord(from: index)
                // `"name": "Authorization", "value": "…"`.
                if let quote, wordEnd + 1 < limit, bytes[wordEnd] == quote,
                    ":=".utf8.contains(bytes[wordEnd + 1]),
                    bytes[index..<wordEnd].map({ $0 | 0x20 }).elementsEqual("value".utf8)
                {
                    index = wordEnd + 1
                    continue
                }
                if quote == nil, wordEnd - index <= 9, wordEnd < limit,
                    Self.fillers.contains(SecretWord(bytes[index..<wordEnd].lazy.map { $0 | 0x20 }))
                {
                    index = wordEnd
                    continue
                }
                // `"Bearer abc…"`: the scheme is no part of the value.
                if quote != nil, wordEnd - index <= 7, wordEnd < limit,
                    bytes[wordEnd] == UInt8(ascii: " "),
                    Self.fillers.contains(SecretWord(bytes[index..<wordEnd].lazy.map { $0 | 0x20 }))
                {
                    index = wordEnd + 1
                }
                let start = index
                let stop = endOfValue(from: start, quote: quote)
                guard stop > start else { return nil }
                return Value(range: start..<stop, isQuoted: quote != nil, isAssigned: isAssigned)
            }
        }
        return nil
    }

    /// The end of a tag that only holds the value: `<Value>`, `</key>`, `<string>`.
    private func endOfTag(from start: Int) -> Int? {
        var end = start + 1
        while end < bytes.count, end - start < 12, bytes[end] != UInt8(ascii: ">") { end += 1 }
        guard end < bytes.count, bytes[end] == UInt8(ascii: ">") else { return nil }
        let name = bytes[(start + 1)..<end].drop { $0 == UInt8(ascii: "/") }.map { $0 | 0x20 }
        return Self.valueTags.contains(name) ? end + 1 : nil
    }

    private static let valueTags = NameWords.set("value string key name")

    private func endOfWord(from start: Int) -> Int {
        var end = start
        while end < bytes.count, ASCIISet.word.contains(bytes[end]), end - start < 32 { end += 1 }
        return end
    }

    private mutating func endOfValue(from start: Int, quote: UInt8?) -> Int {
        let limit = min(bytes.count, start + Self.longestValue)
        guard let quote else { return endOfOpenValue(from: start, limit: limit) }
        var end = start
        while end < limit {
            let byte = bytes[end]
            if byte == 0x0A || byte == 0x0D { break }
            if byte == quote, byte != UInt8(ascii: "&") || isEscapedQuote(at: end) { break }
            if byte == UInt8(ascii: "\\"), end + 1 < limit, bytes[end + 1] == quote { break }
            end += 1
        }
        return end
    }

    private mutating func endOfOpenValue(from start: Int, limit: Int) -> Int {
        if !openRun.contains(start) {
            var end = start
            while end < bytes.count, !Self.valueEnds.contains(bytes[end]), bytes[end] > 0x20,
                !isLineOfItsOwn(behind: end)
            {
                end += 1
            }
            openRun = start..<end
        }
        let end = openRun.upperBound
        // An escaped line break only ends a value if more than that follows in its reach.
        return end + 2 < limit || end < limit && bytes[end] != UInt8(ascii: "\\") ? end : limit
    }

    private static let valueEnds = ASCIISet("\"'`,;<>)]}")

    /// `NAME=value\nNEXT=…` in one string: whether the escaped line break stands at `index`.
    private func isLineOfItsOwn(behind index: Int) -> Bool {
        bytes[index] == UInt8(ascii: "\\") && index + 2 < bytes.count
            && "nrt".utf8.contains(bytes[index + 1]) && isNameInCapitals(at: index + 2)
    }

    /// `&quot;` and its like, the quotes of markup within markup.
    private func isEscapedQuote(at index: Int) -> Bool {
        let rest = bytes[index..<min(bytes.count, index + 6)]
        return ["&quot;", "&#34;", "&#39;", "&apos;"].contains { rest.starts(with: $0.utf8) }
    }

    private func isNameInCapitals(at start: Int) -> Bool {
        var end = start
        while end < bytes.count, end - start < 40,
            bytes[end] >= 0x41 && bytes[end] <= 0x5A || bytes[end] == UInt8(ascii: "_")
                || ASCIISet.decimal.contains(bytes[end])
        {
            end += 1
        }
        return end - start > 2 && end < bytes.count && bytes[end] == UInt8(ascii: "=")
    }

    // MARK: - Judging

    static func isCredential(
        _ value: Value, in bytes: UnsafeBufferPointer<UInt8>, name: SecretScan.NameStrength
    ) -> Bool {
        let slice = bytes[value.range]
        if name == .strong, value.isAssigned, isDense(slice) { return true }
        guard slice.count >= 8, !standsForValue(slice),
            !SecretCodeShape.isCode(slice, isQuoted: value.isQuoted)
        else { return false }
        let randomness = SecretRandomness(slice)
        guard randomness.longestRepeat < 6 else { return false }
        if name == .weak || !value.isAssigned {
            return randomness.bits >= 60 && randomness.bitsPerCharacter >= 3.1
                && randomness.digits > 1 && !isHashOrIdentifier(slice, randomness)
        }
        if randomness.isHex, randomness.digits > 0 {
            return slice.count >= (value.isQuoted ? 14 : 16) && randomness.bits >= 40
        }
        if randomness.digits == 0 {
            return randomness.bitsPerCharacter >= 3.5 && randomness.bits >= 45
        }
        if SecretPasswordShape.isMarkedPassword(slice, randomness) { return true }
        if !value.isQuoted {
            return randomness.bits >= 40 && randomness.bitsPerCharacter >= 2.8
        }
        return randomness.letters > 0 && randomness.bits >= 30
            && randomness.bitsPerCharacter >= 2.4
    }

    /// A generated key that uses all punctuation, as Django writes it. What tells code from a value
    /// elsewhere (`&`, `(`, `=`) is part of it.
    static func isDense(_ value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        guard value.count >= 24, !value.contains(where: { $0 <= 0x20 || $0 >= 0x7F }) else {
            return false
        }
        let randomness = SecretRandomness(value)
        // So long a value may have drawn few digits.
        let isMixed =
            randomness.digits >= 4 && randomness.digitChanges >= 4
            || randomness.digits >= 2 && randomness.symbols >= 6 && randomness.bits >= 160
        return isMixed && randomness.symbols >= 4 && randomness.bits >= 90
            && randomness.bitsPerCharacter >= 3
            && !value.contains(where: { "{}<>\"'\\".utf8.contains($0) })
            && value.split(whereSeparator: { !ASCIISet.alphanumeric.contains($0) })
                .filter({ part in
                    part.count >= 5 && !part.contains(where: ASCIISet.decimal.contains)
                        && SecretCodeShape.isName(part)
                }).count <= 2
    }

    /// The end of a value without quotes that may hold any character: the rest of the word.
    func endOfLineValue(from start: Int) -> Int {
        var end = start
        while end < bytes.count, end - start < Self.longestValue, bytes[end] > 0x20 { end += 1 }
        return end
    }

    func isRandomToken(_ range: Range<Int>, isDocument: Bool) -> Bool {
        // Asked first, as it takes a look at two characters in most texts.
        let isAlone = isAlone(range)
        guard isAlone || !isDocument && bytes.count <= Self.shortText && range.count >= 20 else {
            return false
        }
        let slice = bytes[range]
        let randomness = SecretRandomness(slice)
        guard randomness.digits > 0 || slice.count >= 24, randomness.bits >= 60,
            randomness.bitsPerCharacter >= 3.1, randomness.longestRepeat < 6,
            !Self.isHashOrIdentifier(slice, randomness),
            !SecretContext(bytes: bytes).isRepeated(slice)
        else { return false }
        if isAlone { return randomness.symbols < 8 }
        return !isDocument && isLoose(range, randomness)
    }

    private static let shortText = 1_000

    /// A random word between blanks in a short text: somebody passes it on. Letters and digits
    /// take turns more often than in the number of a part or an order.
    private func isLoose(_ range: Range<Int>, _ randomness: SecretRandomness) -> Bool {
        guard bytes.count <= Self.shortText, range.count >= 20, randomness.bits >= 62,
            randomness.digitChanges >= 5 || randomness.digits > 3 && randomness.digitChanges > 3
                || randomness.upper > 4 && randomness.lower > 4,
            randomness.digits > 0, randomness.symbols < 3,
            randomness.wordShare < 0.6 || randomness.isMixedCase
        else { return false }
        let before = range.lowerBound == 0 ? 0x20 : bytes[range.lowerBound - 1]
        let next = range.upperBound == bytes.count ? 0x20 : bytes[range.upperBound]
        // A ULID names a record.
        let isRecord = range.count == 26 && bytes[range.lowerBound] == UInt8(ascii: "0")
        let isOpen = Self.isBlankOrQuote(before) || before == UInt8(ascii: "(")
        return (isOpen || isAssigned(range)) && !isRecord
            && (Self.isBlankOrQuote(next) || endsSentence(at: range.upperBound))
            && !names(range, thing: SecretContext(bytes: bytes).namesInFront(of: range.lowerBound))
            && !SecretContext(bytes: bytes).isData(range)
            && SecretPosition(bytes: bytes).encodedText(range) == nil
    }

    /// Whether the mark at `index` ends a sentence or a remark, not the first half of a word.
    private func endsSentence(at index: Int) -> Bool {
        guard ".)!?:".utf8.contains(bytes[index]) else { return false }
        return index + 1 == bytes.count || Self.isBlankOrQuote(bytes[index + 1])
            || ".)".utf8.contains(bytes[index + 1])
    }

    /// `SERVICE_X=<value>`: only a name and the `=` stand in front, not an address.
    private func isAssigned(_ range: Range<Int>) -> Bool {
        guard range.lowerBound > 1, bytes[range.lowerBound - 1] == UInt8(ascii: "=") else {
            return false
        }
        let end = range.lowerBound - 1
        var start = end
        while start > 0, end - start < 64, ASCIISet.dotted.contains(bytes[start - 1]) { start -= 1 }
        let name = bytes[start..<end]
        let isMixedCase =
            name.contains(where: ASCIISet.lowercase.contains)
            && name.contains { $0 >= 0x41 && $0 <= 0x5A }
        return !name.isEmpty && !isMixedCase
            && (start == 0 || Self.isBlankOrQuote(bytes[start - 1]))
    }

    /// `REQUEST_ID=<value>`, `vpc-<value>`: what the value names opens nothing.
    private func names(_ range: Range<Int>, thing words: NameWords) -> Bool {
        let label = bytes[range].prefix { $0 != UInt8(ascii: "-") }
        return label.count < range.count && SecretPrefixedKey.isHarmless(label)
            || bytes[max(0, range.lowerBound - 3)..<range.lowerBound]
                .contains(where: { "=:".utf8.contains($0) }) && words.isHarmless
    }

    /// More blanks than that around a value are no longer looked at.
    private static let widestMargin = 1_024

    /// Whether the text consists of this value, perhaps in quotes.
    private func isAlone(_ range: Range<Int>) -> Bool {
        range.lowerBound <= Self.widestMargin
            && bytes.count - range.upperBound <= Self.widestMargin
            && bytes[..<range.lowerBound].allSatisfy(Self.isBlankOrQuote)
            && bytes[range.upperBound...].allSatisfy(Self.isBlankOrQuote)
    }

    private static func isBlankOrQuote(_ byte: UInt8) -> Bool {
        byte <= 0x20 || "\"'`,;".utf8.contains(byte)
    }

    static func isHashOrIdentifier(
        _ value: Slice<UnsafeBufferPointer<UInt8>>, _ randomness: SecretRandomness
    ) -> Bool {
        if randomness.isHex { return true }
        var labels = 0
        var hashes = 0
        for part in value.split(whereSeparator: { $0 == 0x2D || $0 == 0x5F }) {
            if part.count >= 32, part.allSatisfy(ASCIISet.hex.contains) {
                hashes += 1
            } else if part.count > 12 {
                labels += 1
            }
        }
        return hashes > 0 && labels == 0
    }

    /// Characters that make a value a reference or an expression: `${`, `{{`, `$(` have them too.
    private static let expressionMarks = ASCIISet("<({ ,;")
    private static let placeholderWords = SecretPhrases([
        "example", "your", "xxxx", "changeme", "placeholder", "dummy", "insert", "replace",
    ])
    private static let standIns = SecretPhrases([
        "example", "your", "xxxx", "changeme", "placeholder", "dummy", "insert", "replace",
        "***", "...", "://",
    ])

    /// Whether a word in a value says that it stands for another: `changeme2`, `your_…`.
    static func holdsPlaceholder(_ value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        placeholderWords.isAny(in: value) || value.starts(with: "password".utf8)
    }

    /// `/Dv4zYoFt…PU=`: 32 random bytes in Base64, of which one key in 64 starts like a path.
    static func isEncodedKey(_ value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        guard value.count == 44, value.first == UInt8(ascii: "/"), value.last == UInt8(ascii: "="),
            value.dropLast().allSatisfy({ ASCIISet.base64.contains($0) && $0 != 0x3D })
        else { return false }
        let randomness = SecretRandomness(value)
        return randomness.bits >= 130 && randomness.isMixedCase
    }

    /// Whether a value is a placeholder, a reference or an expression.
    /// - Parameter inProse: `&` joins the parameters of a query, but nothing in a sentence.
    static func standsForValue(
        _ value: Slice<UnsafeBufferPointer<UInt8>>, inProse: Bool = false
    ) -> Bool {
        if isEncodedKey(value) { return false }
        if value.first == UInt8(ascii: "$") || value.first == UInt8(ascii: "%")
            || value.first == UInt8(ascii: "/") || value.first == UInt8(ascii: "@")
        {
            return true
        }
        let isQuery = !inProse || value.contains(UInt8(ascii: "="))
        if value.contains(where: expressionMarks.contains)
            || isQuery && value.contains(UInt8(ascii: "&"))
        {
            return true
        }
        return standIns.isAny(in: value)
    }
}
