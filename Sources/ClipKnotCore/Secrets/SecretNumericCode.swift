/// A number that opens something: a PIN, a PUK, a TAN or a code sent to confirm a login. Only its
/// label tells it from any other number, so the label has to be clear.
struct SecretNumericCode {
    typealias Bytes = UnsafeBufferPointer<UInt8>

    let bytes: Bytes
    let isDocument: Bool

    private static let links = NameWords.set("is ist lautet isch est es was war")
    /// What makes a `code` one that opens something.
    private static let guards = [
        "security", "verification", "confirmation", "login", "auth", "authentication", "2fa",
        "mfa", "otp", "access", "unlock", "sicherheits", "bestätigungs", "verifizierungs",
        "zugangs", "freischalt", "entsperr", "one-time", "einmal", "anmelde", "tür", "door",
    ].map { Array($0.utf8) }

    /// The number behind the label at `label`: 4 to 8 digits, perhaps in two groups of three.
    func value(labelledAt label: Range<Int>) -> Range<Int>? {
        guard isLabel(label) else { return nil }
        var index = label.upperBound
        // `PIN-Code: …`, `OTP code: …`: the second word decides.
        var isLinked = false
        while index < bytes.count, index - label.upperBound < 40 {
            let byte = bytes[index]
            if byte == UInt8(ascii: ":") {
                isLinked = true
                index += 1
                // `pin:4821` is how code and options write.
                guard index < bytes.count, bytes[index] <= 0x20 || isUpper(label) else {
                    return nil
                }
            } else if byte == 0x20 || byte == 0x09 || byte == UInt8(ascii: "*") {
                index += 1
            } else if byte == UInt8(ascii: "="), bytes[index - 1] == 0x20, !isDocument {
                isLinked = true
                index += 1
            } else if ASCIISet.decimal.contains(byte) {
                // `Tresor (PIN 4821)`: the brackets tie the two together.
                let isRemark =
                    isUpper(label) && label.lowerBound > 0
                    && bytes[label.lowerBound - 1] == UInt8(ascii: "(")
                guard isLinked || isRemark && index == label.upperBound + 1,
                    let number = number(at: index),
                    !SecretPasswordShape.isInCode(number, behind: label.upperBound, in: bytes)
                else { return nil }
                return number
            } else {
                var end = index
                // No word that links the two is longer, and the text may be one endless word.
                let longest = min(bytes.count, index + 48)
                while end < longest, bytes[end] >= 0x80 || ASCIISet.word.contains(bytes[end]) {
                    end += 1
                }
                guard end > index else { return nil }
                // `Die PIN für die Tür ist …`
                let isLink = Self.links.contains(bytes[index..<end].map { $0 | 0x20 })
                guard isLink || !isLinked && isUpper(label) && !isDocument else { return nil }
                isLinked = isLink
                index = end
            }
        }
        return nil
    }

    private func number(at start: Int) -> Range<Int>? {
        var end = start
        while end < bytes.count, ASCIISet.decimal.contains(bytes[end]) { end += 1 }
        if end - start == 3, end + 4 <= bytes.count, bytes[end] == 0x20,
            bytes[end + 1..<end + 4].allSatisfy(ASCIISet.decimal.contains)
        {
            end += 4
        }
        guard (4...8).contains(end - start), !SecretPasswordShape.isYear(bytes[start..<end]) else {
            return nil
        }
        // Not the start of a date, a version or a word.
        if end < bytes.count {
            let next = bytes[end]
            let goesOn =
                ".,-:/".utf8.contains(next) && end + 1 < bytes.count
                && ASCIISet.alphanumeric.contains(bytes[end + 1])
            if goesOn || ASCIISet.word.contains(next) || next == UInt8(ascii: "%") { return nil }
        }
        return start..<end
    }

    private func isUpper(_ label: Range<Int>) -> Bool {
        bytes[label].allSatisfy { $0 < 0x61 }
    }

    private func isLabel(_ label: Range<Int>) -> Bool {
        guard label.upperBound < bytes.count,
            !ASCIISet.word.contains(bytes[label.upperBound])
        else { return false }
        let start = label.lowerBound
        let first = bytes[start]
        // `code`: the words in front of it have to say what for.
        if first | 0x20 == UInt8(ascii: "c") { return isGuarded(start) }
        // `tan` is a function, `opt.pin` a member.
        let isTan = first | 0x20 == UInt8(ascii: "t")
        if isDocument || isTan, !isUpper(label) { return false }
        guard start > 0 else { return true }
        let previous = bytes[start - 1]
        // `mTAN`, `SIM-PIN`.
        if isUpper(label), previous >= 0x61 && previous <= 0x7A { return true }
        return !ASCIISet.word.contains(previous) && !".$@\"'".utf8.contains(previous)
    }

    private func isGuarded(_ start: Int) -> Bool {
        let from = max(0, start - 24)
        var window = bytes[from..<start].map { $0 >= 0x41 && $0 <= 0x5A ? $0 | 0x20 : $0 }
        while let last = window.last, last == 0x20 || last == UInt8(ascii: "-") {
            window.removeLast()
        }
        return Self.guards.contains { window.suffix($0.count).elementsEqual($0) }
    }
}
