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
            default:
                guard index > end else { return nil }
                let wordEnd = endOfWord(from: index)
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

    private func endOfWord(from start: Int) -> Int {
        var end = start
        while end < bytes.count, ASCIISet.word.contains(bytes[end]), end - start < 32 { end += 1 }
        return end
    }

    private mutating func endOfValue(from start: Int, quote: UInt8?) -> Int {
        let limit = min(bytes.count, start + Self.longestValue)
        guard let quote else {
            if !openRun.contains(start) {
                var end = start
                while end < bytes.count, !Self.valueEnds.contains(bytes[end]), bytes[end] > 0x20 {
                    end += 1
                }
                openRun = start..<end
            }
            return min(limit, openRun.upperBound)
        }
        var end = start
        while end < limit {
            let byte = bytes[end]
            if byte == 0x0A || byte == 0x0D || byte == quote { break }
            if byte == UInt8(ascii: "\\"), end + 1 < limit, bytes[end + 1] == quote { break }
            end += 1
        }
        return end
    }

    private static let valueEnds = ASCIISet("\"'`,;<>)]}")

    // MARK: - Judging

    static func isCredential(
        _ value: Value, in bytes: UnsafeBufferPointer<UInt8>, name: SecretScan.NameStrength
    ) -> Bool {
        let slice = bytes[value.range]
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
            return slice.count >= 16 && randomness.bits >= 40
        }
        if randomness.digits == 0 {
            return randomness.bitsPerCharacter >= 3.5 && randomness.bits >= 45
        }
        if !value.isQuoted {
            return randomness.bits >= 40 && randomness.bitsPerCharacter >= 2.8
        }
        return randomness.letters > 0 && randomness.bits >= 30
            && randomness.bitsPerCharacter >= 2.4
    }

    func isRandomToken(_ range: Range<Int>, isDocument: Bool) -> Bool {
        // Asked first, as it takes a look at two characters in most texts.
        guard isAlone(range) else { return false }
        let slice = bytes[range]
        let randomness = SecretRandomness(slice)
        guard randomness.digits > 0 || slice.count >= 24, randomness.bits >= 60,
            randomness.bitsPerCharacter >= 3.1, randomness.longestRepeat < 6,
            !Self.isHashOrIdentifier(slice, randomness)
        else { return false }
        return randomness.symbols < 8
    }

    /// Whether the text consists of this value, perhaps in quotes.
    private func isAlone(_ range: Range<Int>) -> Bool {
        bytes[..<range.lowerBound].allSatisfy(Self.isBlankOrQuote)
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

    private static let standIns: [[UInt8]] = [
        "example", "your", "xxxx", "changeme", "placeholder", "dummy", "insert", "replace", "<",
        "${", "{{", "$(", "%(", "***", "...", "#{", "(", "://", "\\(", "{", " ", ",", ";", "&",
    ].map { Array($0.utf8) }

    /// Whether a value is a placeholder, a reference or an expression.
    static func standsForValue(_ value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        if value.first == UInt8(ascii: "$") || value.first == UInt8(ascii: "%")
            || value.first == UInt8(ascii: "/") || value.first == UInt8(ascii: "@")
        {
            return true
        }
        return standIns.contains { contains(value, $0) }
    }

    private static func contains(_ value: Slice<UnsafeBufferPointer<UInt8>>, _ word: [UInt8])
        -> Bool
    {
        guard value.count >= word.count else { return false }
        for start in value.startIndex...(value.endIndex - word.count) {
            var offset = 0
            while offset < word.count {
                let byte = value[start + offset]
                let lowered = byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
                if lowered != word[offset] { break }
                offset += 1
            }
            if offset == word.count { return true }
        }
        return false
    }
}
