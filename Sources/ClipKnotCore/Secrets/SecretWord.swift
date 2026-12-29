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
