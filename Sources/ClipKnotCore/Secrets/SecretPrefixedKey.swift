/// The shape most services give their keys today: one to four short words, joined by `_` or `-`,
/// and a long random rest: `acme_live_9fK…`, `xyz-3f0a…`, `pat_…`. It finds keys of services
/// `SecretTokenFormat` does not know. What builds and file names look like (`main-3f0a…`,
/// `build_9c1…`) is told apart by the words.
enum SecretPrefixedKey {
    typealias Value = Slice<UnsafeBufferPointer<UInt8>>

    /// Words that say what the rest is.
    private static let keyWords = NameWords.set(
        "sk pk rk ak uk ck cs key keys api apikey token tok "
            + "tkn secret sec pat live prod production "
            + "sandbox access refresh bearer bot oauth sess session webhook whsec admin personal "
            + "workspace private priv auth credential cred pwd password license lic svc "
            + "service sdk scim deploy")
    /// Words in front of a digest or the number of a thing, which opens nothing.
    private static let harmlessWords = NameWords.set(
        "sha md hash digest checksum etag commit rev revision ref git build builds version ver v "
            + "release tag img image images file files asset assets bundle chunk main index app "
            + "vendor vendors runtime style styles css js polyfills cache cached node linux mac "
            + "macos darwin win windows ubuntu alpine docker layer blob object "
            + "obj id ids uuid guid "
            + "req request trace span event evt msg message run job task item items page post "
            + "comment user users usr org team group account acct cus customer sub order invoice "
            + "in pi ch pm price product tx txn block address addr public pub test tests temp tmp "
            + "backup copy screenshot snapshot node instance host pod container device doc docs "
            + "document section heading anchor row col cell field element el uid gid pid pkg lib "
            + "dataset model checkpoint ckpt resource res i vol subnet vpc sg eni ami igw rtb "
            + "eipalloc acl nat snap lt cluster proc thread asst batch call chatcmpl resp rs fc "
            + "toolu conv ws")

    /// Whether a word in front of a random value says that it opens nothing.
    static func isHarmless(_ label: Value) -> Bool {
        harmlessWords.contains(label.filter { !ASCIISet.decimal.contains($0) }.map { $0 | 0x20 })
    }

    /// `nodeid`, `NodeID`: whatever has an ID, the ID opens nothing.
    private static func namesID(_ word: [UInt8]) -> Bool {
        word.count > 4 && word.suffix(2).elementsEqual("id".utf8)
    }

    private static let testWord = Array("test".utf8)
    private static let longestPrefix = 40

    /// Whether `run`, letters and digits joined by `_` and `-`, is such a key.
    static func isKey(_ run: Value, isDocument: Bool) -> Bool {
        guard run.count >= 20, run.count <= 400, let first = run.first,
            ASCIISet.alphanumeric.contains(first), !ASCIISet.decimal.contains(first)
        else { return false }
        var speaksOfKey = false
        var labels = 0
        var letters = 0
        var start = run.startIndex
        var index = start
        var separator: UInt8 = 0
        while index < run.endIndex, index - run.startIndex < longestPrefix {
            let byte = run[index]
            guard byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-") else {
                guard ASCIISet.alphanumeric.contains(byte) else { return false }
                index += 1
                continue
            }
            let label = run[start..<index]
            guard isLabel(label) else { break }
            let word = label.map { $0 | 0x20 }
            // `acme_test_…` is the key of a sandbox, `test_…` something of a test.
            let isKeyWord = keyWords.contains(word) || labels > 0 && word == testWord
            if !isKeyWord, !speaksOfKey, harmlessWords.contains(word) || namesID(word) {
                return false
            }
            if isKeyWord { speaksOfKey = true }
            labels += 1
            letters += label.count
            separator = byte
            index += 1
            start = index
            if labels == 4 { break }
        }
        guard letters > 1 else { return false }
        // The last label may already belong to the rest, as in `ab-cd-ef…`; the rest decides.
        return isRest(
            run[start...], speaksOfKey: speaksOfKey, isDocument: isDocument, labels: labels,
            isShort: letters <= 5, separator: separator)
    }

    /// The same for a key as documentation and tests invent it, whose rest follows a pattern:
    /// `acme_live_1234567890abcdef…`. The prefix has to speak of a key, and only what nobody
    /// would take for one, such as `xxxx`, is left out. The caller knows of another reason.
    static func isPlainKey(_ run: Value) -> Bool {
        guard run.count >= 20, run.count <= 200,
            run.allSatisfy({ ASCIISet.word.contains($0) || $0 == UInt8(ascii: "-") }),
            let mark = run.lastIndex(where: { "_-".utf8.contains($0) })
        else { return false }
        let rest = run[(mark + 1)...]
        let labels = run[..<mark].split(whereSeparator: { "_-".utf8.contains($0) })
        guard rest.count >= 16, (1...4).contains(labels.count), labels.allSatisfy(isLabel),
            labels.contains(where: { keyWords.contains($0.map { $0 | 0x20 }) })
        else { return false }
        let randomness = SecretRandomness(rest)
        return randomness.digits > 1 && randomness.letters > 1 && randomness.longestRepeat < 6
            && Set(rest).count >= 8 && !SecretValueReader.holdsPlaceholder(rest)
    }

    /// Letters, in a single letter case or with one capital, and at most one digit.
    private static func isLabel(_ label: Value) -> Bool {
        guard (1...12).contains(label.count) else { return false }
        let digits = label.filter(ASCIISet.decimal.contains).count
        return digits <= 1 && digits < label.count
            && (label.count <= 5 || SecretCodeShape.isName(label))
    }

    private static func isRest(
        _ rest: Value, speaksOfKey: Bool, isDocument: Bool, labels: Int, isShort: Bool,
        separator: UInt8
    ) -> Bool {
        let randomness = SecretRandomness(rest)
        guard
            randomness.digits > 1
                || !isDocument && isShort && randomness.isMixedCase && rest.count >= 20
                || randomness.wordShare < 0.45 && randomness.upper > 2 && randomness.lower > 2
                    && rest.count >= 20,
            randomness.letters > 1, randomness.longestRepeat < 6,
            !SecretCodeShape.isSequence(rest)
        else { return false }
        if randomness.isHex {
            guard rest.count >= 20, randomness.bits >= 50 else { return false }
            if speaksOfKey { return true }
            guard !isDocument, labels <= 2 else { return false }
            // No digest has such a length, or nobody names a digest like that.
            let isDigest = [32, 40, 56, 64, 96, 128].contains(rest.count) || rest.count == 36
            return !isDigest || separator == UInt8(ascii: "_") || isShort
        }
        // A rest of several parts: each has to look random, or it is a name with dashes.
        let parts = rest.split(whereSeparator: { $0 == 0x2D || $0 == 0x5F })
        let longest = parts.max { $0.count < $1.count } ?? rest
        // `_` and `-` are characters of the rest as well, and cut a short one into pieces.
        let isScattered =
            !isDocument && isShort && randomness.isMixedCase && randomness.symbols <= 4
            && randomness.wordShare < 0.6 && randomness.bits >= 65
        guard
            longest.count >= 14 || isScattered || rest.count >= 24 && randomness.digitChanges >= 6,
            !longest.allSatisfy(ASCIISet.hex.contains) || speaksOfKey || !isDocument
        else { return false }
        guard randomness.bits >= (speaksOfKey ? 60 : 80), randomness.bitsPerCharacter >= 3.2,
            randomness.wordShare < 0.6 || randomness.digitChanges >= 6
        else { return false }
        // In a document only what no name, digest or number of a part comes near.
        return speaksOfKey || !isDocument
            || longest.count >= 32 && longest.count <= 80 && randomness.digits > 2
                && randomness.digitChanges >= 6 && randomness.bitsPerCharacter >= 3.6
                && randomness.wordShare < 0.6
    }
}
