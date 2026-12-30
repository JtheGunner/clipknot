/// Decides about a random run that looks like a hash or an ID, or that is too short to count by
/// itself: a key by its own prefix, or by the name in front of it.
struct SecretNamedRun {
    let bytes: UnsafeBufferPointer<UInt8>
    let isDocument: Bool

    /// The key `run` is or holds; nil when nothing speaks for one.
    func key(in run: Range<Int>) -> Range<Int>? {
        let slice = bytes[run]
        // Half of all runs are plain words; they end here.
        var digits = 0
        var upper = 0
        for byte in slice {
            if ASCIISet.decimal.contains(byte) {
                digits += 1
            } else if byte >= 0x41 && byte <= 0x5A {
                upper += 1
            }
        }
        guard digits > 1 || upper > 2, run.count <= 512 else { return nil }
        if isWord(run), SecretPrefixedKey.isKey(slice, isDocument: isDocument) { return run }
        if !isDocument, isWord(run), SecretPrefixedKey.isPlainKey(slice),
            !SecretContext(bytes: bytes).isAlphabet(slice), isCuedOnLine(run)
        {
            return run
        }
        guard isWord(run), isRandom(slice) else { return nil }
        guard let name = name(before: run.lowerBound) else {
            return isCued(run) ? run : nil
        }
        if isCued(run), !name.last.isHarmless { return run }
        return isKeyName(name, value: slice) && !SecretContext(bytes: bytes).isData(run) ? run : nil
    }

    /// Whether the run is all of the word it stands in, not a part of an address or a file name.
    private func isWord(_ run: Range<Int>) -> Bool {
        if run.lowerBound > 0, "/.@#%$~?^".utf8.contains(bytes[run.lowerBound - 1]) { return false }
        guard run.upperBound + 1 < bytes.count else { return true }
        let next = bytes[run.upperBound]
        // `9fK2…?x7Q…`: a piece of something that is no key as a whole.
        let isTorn = "?#^[$*(".utf8
        if isTorn.contains(next), ASCIISet.alphanumeric.contains(bytes[run.upperBound + 1]),
            run.lowerBound > 0, "\"' =".utf8.contains(bytes[run.lowerBound - 1])
        {
            return false
        }
        let isFollowed = ASCIISet.alphanumeric.contains(bytes[run.upperBound + 1])
        return !(next == UInt8(ascii: ".") && isFollowed) && next != UInt8(ascii: "@")
    }

    /// Whether the line speaks of a credential somewhere in front of the run, as in
    /// `<secret>{x 3f0a…}` and `token for staging (new): 3f0a…`. Only for what no word, number or
    /// digest of a file looks like by itself, and only in a short text.
    private func isCued(_ run: Range<Int>) -> Bool {
        guard !isDocument, run.count >= 20 else { return false }
        let before = run.lowerBound == 0 ? 0x20 : bytes[run.lowerBound - 1]
        let next = run.upperBound == bytes.count ? 0x20 : bytes[run.upperBound]
        guard before <= 0x20 || "\"'`{(".utf8.contains(before),
            next <= 0x20 || "\"'`}),;<.".utf8.contains(next)
        else { return false }
        let context = SecretContext(bytes: bytes)
        let words = context.namesInFront(of: run.lowerBound)
        return words.speakOfCredential && !words.namesHash && !context.isData(run)
            && !SecretAddressKeys(bytes: bytes).isWithin(run.lowerBound)
    }

    /// Whether the line speaks of a credential on either side of the run.
    private func isCuedOnLine(_ run: Range<Int>) -> Bool {
        let context = SecretContext(bytes: bytes)
        let front = context.namesInFront(of: run.lowerBound)
        if front.speakOfCredential { return !front.namesHash }
        var end = run.upperBound
        while end < bytes.count, end - run.upperBound < 48, bytes[end] != 0x0A { end += 1 }
        let behind = NameWords(bytes[run.upperBound..<end])
        return behind.speakOfCredential && !behind.namesHash && !front.namesHash
    }

    private func isRandom(_ value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        let randomness = SecretRandomness(value)
        guard randomness.longestRepeat < 6, randomness.letters > 1,
            !SecretCodeShape.isSequence(value)
        else { return false }
        if randomness.isHex { return value.count >= 20 && randomness.bits >= 50 }
        if value.contains(UInt8(ascii: "/")), randomness.bits < 120 || randomness.wordShare > 0.5 {
            return false
        }
        // One digit in twenty characters or none is no rare case, but names look like that too.
        if randomness.digits < 2 {
            if randomness.isMixedCase, randomness.bits >= 50,
                randomness.digits > 0 || randomness.wordShare < 0.5
            {
                return true
            }
            return randomness.bits >= 65 && randomness.wordShare < 0.5
                && randomness.longestRepeat < 4 && randomness.symbols < 3
        }
        return randomness.bits >= 50 && randomness.bitsPerCharacter >= 3
    }

    // MARK: - The name

    private struct Name {
        /// The words in front of the value: `Pepipost access key`.
        let phrase: NameWords
        /// The last of them, up to a blank: `customer.io_key`.
        let last: NameWords
        let isAssigned: Bool
        /// Whether `OAuth` or another scheme stands right in front of the value.
        let isScheme: Bool
        /// `API-Schlüssel`, `Zugangsschlüssel`, but not the bare word.
        let isGermanKey: Bool
        /// Whether the value is the first argument of what the name calls.
        let isArgument: Bool
    }

    private static let schemes = NameWords.set("oauth bearer")
    private static let verbs = NameWords.set("is ist lautet are was")
    private static let longestGap = 24
    private static let fillers = NameWords.set(
        "is value oauth bearer basic ist lautet string are was")

    private func name(before start: Int) -> Name? {
        var index = start
        let limit = max(0, start - Self.longestGap)
        var isAssigned = false
        var breaks = 0
        // `the key is …` says as much as `key: …`.
        var isSentence = false
        var isScheme = false
        while index > limit {
            let byte = bytes[index - 1]
            if ASCIISet.alphanumeric.contains(byte) || byte == UInt8(ascii: "_") {
                guard index < start else { return nil }
                var word = index
                while word > limit, ASCIISet.word.contains(bytes[word - 1]) { word -= 1 }
                // `key is …`, `OAuth …`: the name stands further in front.
                guard word > 0, bytes[word - 1] == 0x20,
                    Self.fillers.contains(bytes[word..<index].map { $0 | 0x20 }),
                    word > limit + 1, !isAssigned || index - word > 3
                else { break }
                let before = bytes[word - 2]
                guard ":=>".utf8.contains(before) || ASCIISet.alphanumeric.contains(before) else {
                    break
                }
                if Self.schemes.contains(bytes[word..<index].map { $0 | 0x20 }) { isScheme = true }
                if Self.verbs.contains(bytes[word..<index].map { $0 | 0x20 }) { isSentence = true }
                index = word
                continue
            }
            switch byte {
            case 0x0A:
                breaks += 1
                if breaks > 1 { return nil }
            case UInt8(ascii: ":"), UInt8(ascii: "="), UInt8(ascii: ","), UInt8(ascii: "("),
                UInt8(ascii: ">"), UInt8(ascii: "|"):
                isAssigned = true
            case 0x20, 0x09, 0x0D, UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "`"),
                UInt8(ascii: "\\"), UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "{"),
                UInt8(ascii: "*"), UInt8(ascii: "-"), UInt8(ascii: ")"):
                break
            default: return nil
            }
            index -= 1
        }
        guard index > limit, index > 0 else { return nil }
        let end = index
        while index > 0, end - index < 64, ASCIISet.dotted.contains(bytes[index - 1]) {
            index -= 1
        }
        // `API-Schlüssel`: a word goes on with letters outside ASCII.
        while index > 0, end - index < 64,
            bytes[index - 1] >= 0x80 || ASCIISet.dotted.contains(bytes[index - 1])
        {
            index -= 1
        }
        let last = index
        // Up to three more words in front of it.
        var words = 0
        while index > 0, end - index < 64, words < 3 {
            let byte = bytes[index - 1]
            guard ASCIISet.dotted.contains(byte) || byte == 0x20 else { break }
            if byte == 0x20 { words += 1 }
            index -= 1
        }
        // On the line before the value only a label counts, not the end of a sentence.
        if breaks > 0, !isAssigned, index > 0, bytes[index - 1] != 0x0A { return nil }
        return Name(
            phrase: NameWords(bytes[index..<end]), last: NameWords(bytes[last..<end]),
            isAssigned: isAssigned || isSentence, isScheme: isScheme,
            isGermanKey: Self.isGermanKey(bytes[last..<end]),
            isArgument: end + 2 == start && bytes[end] == UInt8(ascii: "("))
    }

    private static let germanKey = Array("schlüssel".utf8)

    private static func isGermanKey(_ name: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        name.count > germanKey.count
            && name.suffix(germanKey.count).elementsEqual(germanKey, by: { $0 | 0x20 == $1 | 0x20 })
    }

    private func isKeyName(_ name: Name, value: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        // OpenWeather calls its key so.
        if name.last.isApplicationID, value.count == 32,
            value.startIndex > 6, "?&".utf8.contains(bytes[value.startIndex - 7])
        {
            return true
        }
        if name.isGermanKey { return true }
        // `OAuth 3f0a…`, `sonar.login=3f0a…`, `my_session=3f0a…`.
        if !isDocument, name.isScheme || name.isAssigned && name.last.namesLogin,
            !SecretAddressKeys(bytes: bytes).isWithin(value.startIndex)
        {
            return true
        }
        guard !name.last.isHarmless, !name.phrase.namesHash, !name.last.isPageToken else {
            return false
        }
        if name.last.strength() == .strong, name.isAssigned || !isDocument { return true }
        // `API key: …` in a manual, not a sentence that only speaks of one.
        if isDocument { return name.isAssigned && name.phrase.strength() == .strong }
        if name.phrase.strength() == .strong { return true }
        if name.isAssigned, name.last.endsWithTokens { return true }
        // `new AcmeClient("…")`, `Bot("…")`.
        if name.isArgument, name.last.namesClient { return true }
        if name.isAssigned, name.last.endsWithKey { return true }
        return name.phrase.namesService && !isBehindPlainOption(value.startIndex)
    }

    /// `claude --resume <uuid>`: the option says what the value is, and it is no key. A short option
    /// may stand for a key or token.
    private func isBehindPlainOption(_ start: Int) -> Bool {
        let limit = max(0, start - 48)
        var end = start
        while end > limit, " =\"'".utf8.contains(bytes[end - 1]) { end -= 1 }
        var from = end
        while from > limit, bytes[from - 1] > 0x20 { from -= 1 }
        let option = bytes[from..<end]
        let name = option.drop { $0 == UInt8(ascii: "-") }
        guard option.first == UInt8(ascii: "-"), let first = name.first else { return false }
        if name.count == 1 { return !"kKtT".utf8.contains(first) }
        let words = NameWords(name)
        return words.strength() == .none && !words.endsWithKey
    }
}
