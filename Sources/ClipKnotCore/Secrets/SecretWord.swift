/// A short word as a number, so that taking a name apart and looking its words up costs no memory:
/// this happens for every place in a text that might name a credential.
struct SecretWord: Equatable {
    /// The last 20 bytes, the first of them in the highest place.
    private var top: UInt32 = 0
    private var length: UInt32 = 0
    private var high: UInt64 = 0
    private var low: UInt64 = 0

    static let longest = 20

    var count: Int { Int(length) }

    init() {}

    init(_ bytes: some Sequence<UInt8>) {
        for byte in bytes { append(byte) }
    }

    mutating func append(_ byte: UInt8) {
        top = top << 8 | UInt32(high >> 56)
        high = high << 8 | low >> 56
        low = low << 8 | UInt64(byte)
        length += 1
    }

    /// Both words as one. Together they have up to 16 bytes.
    static func + (lhs: SecretWord, rhs: SecretWord) -> SecretWord {
        var joined = rhs
        let bits = rhs.count * 8
        joined.high |= lhs.high << bits | lhs.low >> (64 - bits)
        joined.low |= lhs.low << bits
        joined.length += lhs.length
        return joined
    }

    /// `ending` has up to 16 bytes.
    func hasSuffix(_ ending: SecretWord) -> Bool {
        guard count >= ending.count else { return false }
        func isEqual(_ lhs: UInt64, _ rhs: UInt64, bytes: Int) -> Bool {
            bytes >= 8 ? lhs == rhs : (lhs ^ rhs) << UInt64(64 - max(bytes, 0) * 8) == 0
        }
        return isEqual(low, ending.low, bytes: ending.count)
            && isEqual(high, ending.high, bytes: ending.count - 8)
    }

    fileprivate var hash: Int {
        let mixed = (low ^ high &* 0x9E37_79B9_7F4A_7C15) &* 0xD6E8_FEB8_6659_FD93
        return Int(truncatingIfNeeded: mixed >> 32)
    }
}

/// A fixed set of words with up to `SecretWord.longest` bytes. Longer ones are in no set.
struct SecretWordSet: Sendable {
    /// A hash table with linear probing, at most half full. An empty word marks a free place.
    private let slots: [SecretWord]

    init(_ words: [some StringProtocol]) {
        var size = 8
        while size < words.count * 2 { size *= 2 }
        var slots = [SecretWord](repeating: SecretWord(), count: size)
        for word in words {
            let word = SecretWord(word.utf8)
            precondition(1...SecretWord.longest ~= word.count)
            var index = word.hash & (size - 1)
            while slots[index].count > 0, slots[index] != word { index = (index + 1) & (size - 1) }
            slots[index] = word
        }
        self.slots = slots
    }

    /// - Parameter words: Separated by blanks.
    init(_ words: String) { self.init(words.split(separator: " ")) }

    func contains(_ bytes: some Sequence<UInt8>) -> Bool { contains(SecretWord(bytes)) }

    func contains(_ word: SecretWord) -> Bool {
        var index = word.hash & (slots.count - 1)
        while slots[index].count > 0 {
            if slots[index] == word { return true }
            index = (index + 1) & (slots.count - 1)
        }
        return false
    }
}

/// Pieces of text in lower case, to be found at any place in a value and in any letter case.
struct SecretPhrases: Sendable {
    private let phrases: [[UInt8]]
    /// What they start with; most places in a value are ruled out by it.
    private let starts: ASCIISet

    init(_ phrases: [String]) {
        self.phrases = phrases.map { Array($0.utf8) }
        starts = ASCIISet(String(phrases.compactMap(\.first)))
    }

    func isAny(in value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        func lowered(_ byte: UInt8) -> UInt8 { byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte }
        for start in value.indices {
            let first = lowered(value[start])
            guard starts.contains(first) else { continue }
            for phrase in phrases
            where phrase[0] == first && phrase.count <= value.endIndex - start {
                var offset = 1
                while offset < phrase.count, lowered(value[start + offset]) == phrase[offset] {
                    offset += 1
                }
                if offset == phrase.count { return true }
            }
        }
        return false
    }
}

/// The same for pieces that all end in the same character, which few places in a text have.
struct SecretEndings: Sendable {
    private let phrases: [[UInt8]]
    private let last: UInt8

    init(_ phrases: [String]) {
        self.phrases = phrases.map { Array($0.utf8) }
        last = self.phrases[0].last ?? 0
        precondition(self.phrases.allSatisfy { [last] in $0.last == last })
    }

    func isAny(in value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        for end in value.indices where value[end] == last {
            for phrase in phrases where phrase.count <= end - value.startIndex + 1 {
                let start = end - phrase.count + 1
                var offset = phrase.count - 2
                while offset >= 0 {
                    let byte = value[start + offset]
                    let lowered = byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
                    if lowered != phrase[offset] { break }
                    offset -= 1
                }
                if offset < 0 { return true }
            }
        }
        return false
    }
}
