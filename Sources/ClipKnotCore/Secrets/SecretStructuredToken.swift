/// A key that a service puts together from labels, numbers and random parts, whatever joins them:
/// `<label>.<label>.<random>`, `<label>-<number>-<number>-<random>`, `<number>/<number>:<hex>`,
/// `<random>.<label>.<random>`. No service has to be known for that: names, versions, paths and
/// hosts hold words only, digests stand alone or behind the word for them.
struct SecretStructuredToken {
    let bytes: UnsafeBufferPointer<UInt8>
    let isDocument: Bool

    static let longest = 1_024
    private static let joints = ASCIISet(".:/|!~%")
    /// These two are also characters of a random part.
    private static let dashes = ASCIISet("_-")
    private static let characters = ASCIISet(
        ASCIISet.upper + ASCIISet.lower + ASCIISet.digits + "._-:/|!~%+=")

    struct Result {
        /// Where the word around the run ends, so that no part of it is read twice.
        let end: Int
        let key: Range<Int>?
    }

    /// The word around `run`, and whether it is such a key.
    func key(around run: Range<Int>) -> Result {
        var start = run.lowerBound
        while start > 0, run.lowerBound - start < Self.longest,
            Self.characters.contains(bytes[start - 1])
        {
            start -= 1
        }
        var end = run.upperBound
        while end < bytes.count, end - run.upperBound < Self.longest,
            Self.characters.contains(bytes[end])
        {
            end += 1
        }
        let wordEnd = end
        // The end of a sentence, a label in front.
        while end > start, ".:!/%|~".utf8.contains(bytes[end - 1]) { end -= 1 }
        if let equals = bytes[start..<run.upperBound].firstIndex(of: UInt8(ascii: "=")),
            equals < run.lowerBound
        {
            start = equals + 1
        }
        let word = start..<end
        // In a document only a short word in quotes counts, which few are.
        guard word.count >= 20, word.count <= Self.longest,
            !isDocument || word.count <= 160 && isQuoted(word), isFree(word), isKey(word),
            !SecretAddressKeys(bytes: bytes).isWithin(start)
        else {
            return Result(end: wordEnd, key: nil)
        }
        return Result(end: wordEnd, key: word)
    }

    private func isFree(_ word: Range<Int>) -> Bool {
        let before = word.lowerBound == 0 ? 0x20 : bytes[word.lowerBound - 1]
        let next = word.upperBound == bytes.count ? 0x20 : bytes[word.upperBound]
        return (before <= 0x20 || "\"'`=>([,".utf8.contains(before))
            && (next <= 0x20 || "\"'`<)],;.:!\\".utf8.contains(next))
    }

    private func isQuoted(_ word: Range<Int>) -> Bool {
        guard word.lowerBound > 0, word.upperBound < bytes.count else { return false }
        let quote = bytes[word.lowerBound - 1]
        return "\"'`".utf8.contains(quote) && bytes[word.upperBound] == quote
    }

    // MARK: - Parts

    private enum Part { case label, number, hex, random, other }

    private func isKey(_ word: Range<Int>) -> Bool {
        guard ASCIISet.alphanumeric.contains(bytes[word.lowerBound]) else { return false }
        var parts: [(kind: Part, range: Range<Int>)] = []
        var start = word.lowerBound
        var holdsSlash = false
        for index in word.lowerBound...word.upperBound {
            guard index == word.upperBound || Self.joints.contains(bytes[index]) else { continue }
            // `://`, `::`: an address, a name in code.
            guard index > start, append(start..<index, to: &parts) else { return false }
            if index < word.upperBound, bytes[index] == UInt8(ascii: "/") { holdsSlash = true }
            start = index + 1
            if parts.count > 12 { return false }
        }
        guard parts.count > 1 else { return false }
        // A path starts with a word, the ID of an account does not.
        if holdsSlash, parts[0].kind != .number { return false }
        // `….min.js`, `….example.com`
        if let last = parts.last, last.kind == .label, bytes[last.range.lowerBound - 1] == 0x2E {
            return false
        }
        return isKey(parts, in: word)
    }

    /// Adds one part, or what `_` and `-` divide it into when it is not random as a whole.
    private func append(
        _ range: Range<Int>, to parts: inout [(kind: Part, range: Range<Int>)]
    ) -> Bool {
        let whole = bytes[range]
        guard whole.contains(where: Self.dashes.contains) else {
            parts.append((kind(range), range))
            return true
        }
        let randomness = SecretRandomness(whole)
        let label = whole.prefix { !Self.dashes.contains($0) }
        if range.count >= 20, randomness.isMixedCase, randomness.digits > 0,
            randomness.bits >= 75, randomness.longestRepeat < 6,
            randomness.symbols * 7 <= range.count,
            !isPlain(label) || label.count > 6 || randomness.symbols > 3
        {
            parts.append((.random, range))
            return true
        }
        var start = range.lowerBound
        for index in range.lowerBound...range.upperBound
        where index == range.upperBound || Self.dashes.contains(bytes[index]) {
            guard index > start else { return false }
            parts.append((kind(start..<index), start..<index))
            start = index + 1
        }
        return true
    }

    private func isKey(_ parts: [(kind: Part, range: Range<Int>)], in word: Range<Int>) -> Bool {
        let first = parts[0]
        let randoms = parts.filter { $0.kind == .random }.map(\.range.count)
        let hexes = parts.filter { $0.kind == .hex }.map(\.range.count)
        // Two long digests are no digest: `v1.0-<hex>-<hex>`.
        let isLong = randoms.contains { $0 >= 40 } || hexes.count > 1 && hexes.reduce(0, +) >= 60
        if first.kind == .label, !isLong, SecretPrefixedKey.isHarmless(bytes[first.range]) {
            return false
        }
        guard parts.count(where: { $0.kind == .other }) <= (isLong ? 1 : 0) else { return false }
        let holdsLabel = parts.contains { $0.kind == .label }
        if isDocument {
            // Data in a file is random as well; a key there has one long part and little else.
            guard let longest = randoms.max(), longest >= 32, longest <= 80, parts.count <= 4,
                holdsDigit(parts)
            else { return false }
            return true
        }
        if let longest = randoms.max() {
            guard holdsDigit(parts) else { return false }
            return longest >= 20 || randoms.reduce(0, +) + hexes.reduce(0, +) >= 28
                || longest >= 16 && holdsLabel
        }
        guard let longest = hexes.max(), !isUUID(word) else { return false }
        let total = hexes.reduce(0, +)
        // A digest behind a version or a number is a build.
        let isDigest = hexes.count == 1 && [32, 40, 56, 64, 96, 128].contains(longest)
        let holdsName = parts.contains { $0.kind == .label && letters($0.range) > 1 }
        return longest >= 20 && total >= 32 && (!isDigest || holdsName || isAccount(first.range))
    }

    /// `live`, `API`, `Prod`: written as people write words.
    private func isPlain(_ label: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        let randomness = SecretRandomness(label)
        return randomness.upper == 0 || randomness.lower == 0
            || randomness.upper == 1 && (label.first ?? 0) & 0x20 == 0
    }

    private func holdsDigit(_ parts: [(kind: Part, range: Range<Int>)]) -> Bool {
        parts.contains { part in
            part.kind == .random && bytes[part.range].contains(where: ASCIISet.decimal.contains)
        }
    }

    /// A long number in front of a digest is the ID of an account, as in `<id>/<id>:<hex>`.
    private func isAccount(_ range: Range<Int>) -> Bool {
        range.upperBound < bytes.count && "/:|".utf8.contains(bytes[range.upperBound])
            && range.allSatisfy { ASCIISet.decimal.contains(bytes[$0]) }
    }

    private func isUUID(_ word: Range<Int>) -> Bool {
        word.count == 36 && bytes[word.lowerBound + 8] == 0x2D
            && bytes[word.lowerBound + 13] == 0x2D
    }

    private func letters(_ range: Range<Int>) -> Int {
        range.count(where: { !ASCIISet.decimal.contains(bytes[$0]) })
    }

    private func kind(_ range: Range<Int>) -> Part {
        let part = bytes[range]
        let randomness = SecretRandomness(part)
        if randomness.digits == range.count { return .number }
        if randomness.isHex, range.count >= 8, randomness.digits > 0,
            randomness.longestRepeat < 6, !SecretCodeShape.isSequence(part)
        {
            return .hex
        }
        if range.count >= 10, randomness.bits >= 36, randomness.bitsPerCharacter >= 3,
            randomness.longestRepeat < 6, !SecretCodeShape.isSequence(part),
            randomness.isMixedCase && (randomness.digits > 0 || range.count >= 12)
                || randomness.digits > 1 && randomness.digitChanges >= 3
                    && randomness.wordShare < 0.7
        {
            return .random
        }
        if range.count <= 4 || range.count <= 12 && randomness.digits < 3 { return .label }
        return .other
    }
}
