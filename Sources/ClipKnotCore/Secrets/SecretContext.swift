/// What stands around a random run, and whether that explains it: a digest in a lock file, a line
/// of an encoded image, the address of an account, the alphabet of an encoder.
struct SecretContext {
    let bytes: UnsafeBufferPointer<UInt8>

    /// Whether the run at `range` is data that is published on purpose.
    func isData(_ range: Range<Int>) -> Bool {
        let run = bytes[range]
        if isAlphabet(run) || isRepeated(run) || startsLikeFile(run) || isAddress(run) {
            return true
        }
        if isBehindMarker(range.lowerBound) || isPartOfBlock(range) { return true }
        return isNamedAsPublic(range.lowerBound)
    }

    // MARK: - The run itself

    /// `ABCDEFGHIJ…`, `0123456789…`: every character follows the one before.
    func isAlphabet(_ run: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        var steps = 0
        var previous: UInt8 = 0
        for byte in run {
            if byte == previous &+ 1 { steps += 1 }
            previous = byte
        }
        return steps * 5 >= run.count * 3
    }

    /// `aB3dE6aB3dE6aB3dE6`: a piece written three times or more is no random value.
    func isRepeated(_ run: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        guard run.count >= 12 else { return false }
        return (1...min(16, run.count / 3)).contains {
            run.dropFirst($0).elementsEqual(run.dropLast($0))
        }
    }

    /// How images, fonts, documents, archives and programs start in Base64.
    static let files: [[UInt8]] = [
        "iVBORw0KGgo", "R0lGOD", "/9j/", "PHN2Zy", "PD94bWwg", "UklGR", "AAABAA", "d09GR", "d09GMg",
        "JVBERi", "H4sI", "UEsDB", "T2dnUw", "AGFzbQ", "AAEAAAA", "T1RUTw",
    ].map { Array($0.utf8) }

    /// The same with certificates and public keys. A private key starts with `MII` as well, but
    /// goes on with the number of its version.
    private static let fileStarts: [[UInt8]] =
        files
        + [
            "AAAAB3NzaC1", "AAAAC3NzaC1", "AAAAE2VjZHNh", "LS0tLS1CRUdJTiBD", "LS0tLS1CRUdJTiBQVUJ",
            "MIIBIjAN", "MIICIjAN", "MIGfMA0G", "MFkwEwYH", "MCowBQYDK2Vw", "eyJ2ZXJzaW9uIjoz",
        ].map { Array($0.utf8) }

    private func startsLikeFile(_ run: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        Self.fileStarts.contains { run.starts(with: $0) }
    }

    /// An address in Bech32: a short name, `1` and characters without `1`, `b`, `i` and `o`.
    private func isAddress(_ run: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        guard let separator = run.lastIndex(of: UInt8(ascii: "1")),
            run.endIndex - separator >= 30, separator - run.startIndex >= 2,
            separator - run.startIndex <= 24
        else { return false }
        // The name consists of letters; an invoice puts its amount and one more letter behind.
        let rest = run[..<separator].drop { !ASCIISet.decimal.contains($0) }
        guard rest.drop(while: ASCIISet.decimal.contains).count < 2 else { return false }
        return run[(separator + 1)...].allSatisfy {
            ASCIISet.decimal.contains($0) || $0 >= 0x61 && $0 <= 0x7A && !"bio".utf8.contains($0)
        }
    }

    // MARK: - In front of the run

    private static let markers: [[UInt8]] = [
        "base64,", "h1:", "sha1:", "sha224:", "sha256:", "sha384:", "sha512:", "sha1-", "sha256-",
        "sha384-", "sha512-", "sha256=", "sha512=", "sha1=", "md5:", "md5=", "md5-", "blake3-",
        "$2a$", "$2b$", "$2y$", "PublicKey=", "PublicKeyToken=", "nixbld:",
    ].map { Array($0.utf8) }

    /// Whether something names the run a digest or the content of a file. A salt may stand
    /// between the marker of a crypt hash and the run.
    private func isBehindMarker(_ start: Int) -> Bool {
        let window = bytes[max(0, start - 24)..<min(bytes.count, start + 16)]
        return Self.markers.contains { marker in
            guard let found = Self.position(of: marker, in: window) else { return false }
            let end = found + marker.count
            return end == start || marker[0] == UInt8(ascii: "$") && end < start
                || end > start && found <= start
        }
    }

    private static func position(
        of word: [UInt8], in window: Slice<UnsafeBufferPointer<UInt8>>
    ) -> Int? {
        guard window.count >= word.count else { return nil }
        for start in window.startIndex...(window.endIndex - word.count)
        where window[start] == word[0] && window[start..<(start + word.count)].elementsEqual(word) {
            return start
        }
        return nil
    }

    // MARK: - Blocks

    /// Whether the line in front of the run or behind it holds another long one, as in an encoded
    /// file or key that is wrapped: `…ab\n…cd`, `'…ab' .` and `'…cd'`.
    private func isPartOfBlock(_ range: Range<Int>) -> Bool {
        if Self.isListOfKeys(range, in: bytes) { return false }
        guard range.count >= 40 else { return hasNeighbour(before: range, minimum: 56) }
        return hasNeighbour(before: range, minimum: 40) || hasNeighbour(behind: range, minimum: 40)
    }

    /// Whether the run and the lines next to it are keys someone wrote below each other. Wrapped
    /// Base64 of that length holds a `+` or `/` in nearly every pair of lines, a dump only
    /// hexadecimal digits.
    static func isListOfKeys(_ range: Range<Int>, in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        guard range.count <= 128 else { return false }
        let reach = max(0, range.lowerBound - 160)..<min(bytes.count, range.upperBound + 160)
        // Each stands alone on its line.
        guard range.lowerBound == 0 || bytes[range.lowerBound - 1] == 0x0A,
            range.upperBound == bytes.count || "\r\n".utf8.contains(bytes[range.upperBound])
        else { return false }
        return !bytes[reach].contains { "+/=".utf8.contains($0) }
            && !bytes[range].allSatisfy(ASCIISet.hex.contains)
            && bytes[range].contains(where: ASCIISet.decimal.contains)
    }

    private static let blockGap = 24

    private func hasNeighbour(before range: Range<Int>, minimum: Int) -> Bool {
        var index = range.lowerBound - 1
        let limit = max(0, range.lowerBound - Self.blockGap)
        var isWrapped = false
        while index >= limit, !ASCIISet.base64.contains(bytes[index]) || isEscapedBreak(at: index) {
            if bytes[index] == 0x0A || isEscapedBreak(at: index) { isWrapped = true }
            index -= 1
        }
        guard isWrapped, index >= limit else { return false }
        var length = 0
        while index >= 0, length < minimum, ASCIISet.base64.contains(bytes[index]) {
            index -= 1
            length += 1
        }
        return length >= minimum
    }

    private func hasNeighbour(behind range: Range<Int>, minimum: Int) -> Bool {
        var index = range.upperBound
        let limit = min(bytes.count, range.upperBound + Self.blockGap)
        var isWrapped = false
        while index < limit, !ASCIISet.base64.contains(bytes[index]) || isEscapedBreak(at: index) {
            if bytes[index] == 0x0A || isEscapedBreak(at: index) { isWrapped = true }
            index += 1
        }
        guard isWrapped, index < limit else { return false }
        var length = 0
        while index < bytes.count, length < minimum, ASCIISet.base64.contains(bytes[index]) {
            index += 1
            length += 1
        }
        return length >= minimum
    }

    /// The `n` of `\n`.
    private func isEscapedBreak(at index: Int) -> Bool {
        index > 0 && bytes[index] == UInt8(ascii: "n") && bytes[index - 1] == UInt8(ascii: "\\")
    }

    // MARK: - Names

    private static let publicWords = NameWords.set(
        "public address addr hash checksum digest sha integrity fingerprint thumbprint commit "
            + "alphabet chars charset nodeid uuid guid base58 cbor image icon logo font svg png")

    /// Whether the name in front of the run on its line says that anyone may know the value, and
    /// none there speaks of a credential.
    private func isNamedAsPublic(_ start: Int) -> Bool {
        let phrase = NameWords(bytes[phrase(before: start)])
        return (phrase.holds(any: Self.publicWords) || phrase.namesEvent)
            && !namesInFront(of: start).speakOfCredential
    }

    /// The words that name what starts at `start`. `charset` in `<meta charset="utf-8"><p>…` names
    /// a value of its own, so the words end at a tag, at a comma and at another value.
    private func phrase(before start: Int) -> Range<Int> {
        let limit = max(0, start - 80)
        var end = start
        // `public_key = "`, `digest: `
        while end > limit, bytes[end - 1] != 0x0A, !ASCIISet.alphanumeric.contains(bytes[end - 1]),
            bytes[end - 1] < 0x80
        {
            end -= 1
        }
        var from = end
        while from > limit, !"\n<>;,{}|&=:".utf8.contains(bytes[from - 1]) { from -= 1 }
        return from..<end
    }

    /// The words on the line in front of `start`, as far as 80 bytes back.
    func namesInFront(of start: Int, reach: Int = 80) -> NameWords {
        var from = start
        let limit = max(0, start - reach)
        while from > limit, bytes[from - 1] != 0x0A { from -= 1 }
        return NameWords(bytes[from..<start])
    }

    /// Whether the text in front of `start`, on its line or the one before, names a credential.
    func isNamedAsCredential(_ start: Int) -> Bool {
        var from = start
        let limit = max(0, start - 160)
        var breaks = 0
        while from > limit {
            if bytes[from - 1] == 0x0A {
                breaks += 1
                if breaks == 2 { break }
            }
            from -= 1
        }
        return NameWords(bytes[from..<start]).speakOfCredential
    }
}
