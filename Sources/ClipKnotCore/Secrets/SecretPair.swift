/// Keys that are glued from two parts: an ID and its secret, joined by one mark, or a short word
/// and the secret behind a dot. Whoever takes only one part leaves half of the key in the text.
struct SecretPair {
    let bytes: UnsafeBufferPointer<UInt8>

    private static let longest = 512

    /// The whole key around the random run at `range`; nil when the run stands by itself.
    func key(around range: Range<Int>) -> Range<Int>? {
        // The secret half has to be random by itself, whichever side it stands on.
        guard range.count >= 16, range.count <= Self.longest else { return nil }
        if range.lowerBound > 2, let joint = joint(at: range.lowerBound - 1) {
            let start = partStart(before: range.lowerBound - 1)
            let other = start..<(range.lowerBound - 1)
            guard isFree(start..<range.upperBound), fits(other, joint, range) else { return nil }
            return start..<range.upperBound
        }
        if range.upperBound + 8 < bytes.count, let joint = joint(at: range.upperBound) {
            let end = partEnd(behind: range.upperBound + 1)
            let other = (range.upperBound + 1)..<end
            guard isFree(range.lowerBound..<end), other.count >= 16, fits(range, joint, other)
            else { return nil }
            return range.lowerBound..<end
        }
        return nil
    }

    private func joint(at index: Int) -> UInt8? {
        ".:|~/".utf8.contains(bytes[index]) ? bytes[index] : nil
    }

    private func partStart(before index: Int) -> Int {
        var start = index
        while start > 0, index - start < Self.longest, ASCIISet.word.contains(bytes[start - 1]) {
            start -= 1
        }
        return start
    }

    private func partEnd(behind index: Int) -> Int {
        var end = index
        while end < bytes.count, end - index < Self.longest, isPart(bytes[end]) { end += 1 }
        return end
    }

    private func isPart(_ byte: UInt8) -> Bool {
        ASCIISet.word.contains(byte) || "+/=".utf8.contains(byte)
    }

    /// Blanks, quotes or the ends of the text around it, so that no name, path or call goes on.
    private func isFree(_ range: Range<Int>) -> Bool {
        let before = range.lowerBound == 0 ? 0x20 : bytes[range.lowerBound - 1]
        guard before <= 0x20 || "\"'`=".utf8.contains(before) else { return false }
        guard range.upperBound < bytes.count else { return true }
        let next = bytes[range.upperBound]
        guard next <= 0x20 || "\"'`,;.".utf8.contains(next) else { return false }
        return next != UInt8(ascii: ".") || range.upperBound + 1 == bytes.count
            || bytes[range.upperBound + 1] <= 0x20
    }

    private func fits(_ first: Range<Int>, _ joint: UInt8, _ second: Range<Int>) -> Bool {
        guard first.count >= 2, isRandom(second) || isHexSecret(first, joint, second) else {
            return false
        }
        let slice = bytes[first]
        let randomness = SecretRandomness(slice)
        let isID =
            first.count >= 8 && randomness.digits > 1 && randomness.bitsPerCharacter >= 2.5
            && randomness.longestRepeat < 6
            || first.count >= 8 && randomness.isMixedCase
            || first.count >= 16
                && randomness.bitsPerCharacter >= (randomness.digits > 0 ? 2.8 : 3.3)
                && randomness.wordShare < (randomness.digits > 0 ? 0.65 : 0.5)
            || first.count >= 6 && randomness.digits == first.count
        switch joint {
        // Parts of a path are random often enough; both have to be here, and without a third.
        case UInt8(ascii: "/"):
            return isID && !randomness.isHex && !bytes[second].contains(joint)
                && SecretRandomness(bytes[second]).digits > 1
        // `kid:…` is an assignment, `acme.…` is not.
        case UInt8(ascii: "."):
            return isID
                || first.count <= 12 && SecretCodeShape.isName(slice)
                    && NameWords(slice).strength() == .none && second.count >= 20
        default: return isID
        }
    }

    private func isRandom(_ range: Range<Int>) -> Bool {
        let slice = bytes[range]
        let randomness = SecretRandomness(slice)
        return randomness.bits >= 65 && randomness.bitsPerCharacter >= 3.2 && !randomness.isHex
            && randomness.longestRepeat < 6
            && (randomness.isMixedCase || randomness.digits > 1 && randomness.wordShare < 0.6)
            && !SecretCodeShape.isSequence(slice)
    }

    /// Two hex parts of one length, `user:password` as many gateways draw them.
    private func isHexSecret(_ first: Range<Int>, _ joint: UInt8, _ second: Range<Int>) -> Bool {
        guard joint == UInt8(ascii: ":"), first.count == second.count, first.count >= 16,
            bytes[first].allSatisfy(ASCIISet.hex.contains),
            bytes[second].allSatisfy(ASCIISet.hex.contains)
        else { return false }
        return SecretRandomness(bytes[second]).bitsPerCharacter >= 2.4
    }
}
