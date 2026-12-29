/// Whether a word in a sentence or table looks like a password or key rather than like a word, a
/// name, a number or an address. The words around it have already announced a credential.
enum SecretPasswordShape {
    typealias Value = Slice<UnsafeBufferPointer<UInt8>>

    /// How clearly the text in front of the word announces a credential.
    enum Cue {
        /// `Passwort ist …`: what follows is the password.
        case password
        /// `Login: anna / …`: a password may follow, or anything else.
        case login
        /// `The API key is …`: long and random, or a hash that would mean nothing elsewhere.
        case key
    }

    static func fits(_ value: Value, _ cue: Cue) -> Bool {
        guard value.count >= 8, value.count <= 256, !isOrdinary(value) else { return false }
        let randomness = SecretRandomness(value)
        guard randomness.longestRepeat < 6, randomness.letters > 0 else { return false }
        switch cue {
        case .password:
            return isKey(value, randomness) || isWordsWithSymbols(value, randomness)
                || isRandom(randomness) || isWordChain(value, randomness)
        case .login:
            return isWordsWithSymbols(value, randomness)
                || !randomness.isHex && isRandom(randomness) && randomness.bitsPerCharacter >= 3.2
        case .key:
            return isKey(value, randomness)
        }
    }

    // MARK: - What a password looks like

    private static func isKey(_ value: Value, _ randomness: SecretRandomness) -> Bool {
        if randomness.isHex {
            return value.count >= 32 && randomness.digits > 3 && randomness.letters > 3
        }
        return value.count >= 16 && randomness.digits > 1 && randomness.bits >= 60
            && randomness.bitsPerCharacter >= 3.1
    }

    /// `xVg7SqD9sB8x`, `YPzMkGJJEMoQ`: nothing a language would spell.
    private static func isRandom(_ randomness: SecretRandomness) -> Bool {
        if randomness.digits == 0 {
            return randomness.bitsPerCharacter >= 3.5 && randomness.bits >= 34
        }
        return randomness.bits >= 34 && randomness.bitsPerCharacter >= 3
    }

    private static let passwordSymbols = ASCIISet("!#$%^&*+=~?@")

    /// `Saddle#Orbit2959!`, `Pickle2025-Garden27`: words made strong with symbols and digits.
    static func isWordsWithSymbols(_ value: Value, _ randomness: SecretRandomness) -> Bool {
        guard randomness.letters >= 4, randomness.digits >= 2, randomness.bits >= 32 else {
            return false
        }
        if value.contains(where: passwordSymbols.contains) { return true }
        return randomness.upper > 0 && randomness.lower > 0 && value.count >= 12
            && randomness.bits >= 40
    }

    /// `garden-quartz-rocket-93`: three words or more and a number.
    private static func isWordChain(_ value: Value, _ randomness: SecretRandomness) -> Bool {
        let parts = value.split(whereSeparator: { "-_.".utf8.contains($0) })
        guard parts.count >= 4, let last = parts.last, last.count >= 2,
            last.allSatisfy(ASCIISet.decimal.contains)
        else { return false }
        return parts.dropLast().allSatisfy { $0.count >= 4 && $0.allSatisfy(isLetter) }
    }

    // MARK: - What it does not look like

    private static func isOrdinary(_ value: Value) -> Bool {
        SecretValueReader.standsForValue(value) || SecretCodeShape.isCode(value, isQuoted: false)
            || isNumbered(value) || isVersionOrDate(value) || isFileOrHost(value)
            || isMailAddress(value)
    }

    /// `CLIPK-247`, `RE-2024-00123`, `DE8937040044…`: capitals and then only digits.
    private static func isNumbered(_ value: Value) -> Bool {
        let rest = value.drop { $0 >= 0x41 && $0 <= 0x5A || $0 == UInt8(ascii: "#") }
        return rest.allSatisfy { ASCIISet.decimal.contains($0) || "-_/.:#".utf8.contains($0) }
    }

    /// `v2.4.1-beta.3`, `2026-02-07T18:22:41Z`, `10.0.4.17:8080`.
    private static func isVersionOrDate(_ value: Value) -> Bool {
        let body = value.first == UInt8(ascii: "v") ? value.dropFirst() : value
        let digits = body.prefix { ASCIISet.decimal.contains($0) }
        guard !digits.isEmpty, digits.count <= 4 else { return false }
        let rest = body.dropFirst(digits.count)
        guard let separator = rest.first, ".-:/".utf8.contains(separator) else { return false }
        let next = rest.dropFirst().prefix { ASCIISet.decimal.contains($0) }
        let behind = rest.dropFirst(1 + next.count).first
        return !next.isEmpty && (behind.map { ".-:/+".utf8.contains($0) } ?? true)
    }

    /// `backup-2024.tar`, `db-prod-02.intern.example`: ends in a dot and a short word.
    private static func isFileOrHost(_ value: Value) -> Bool {
        guard let dot = value.lastIndex(of: UInt8(ascii: ".")),
            value.allSatisfy({ ASCIISet.dotted.contains($0) || "/:".utf8.contains($0) })
        else { return false }
        let ending = value[(dot + 1)...].prefix { $0 != UInt8(ascii: ":") }
        guard (2...7).contains(ending.count), ending.allSatisfy({ $0 >= 0x61 && $0 <= 0x7A })
        else { return false }
        return SecretRandomness(value).bitsPerCharacter < 3.4
    }

    private static func isMailAddress(_ value: Value) -> Bool {
        guard let at = value.firstIndex(of: UInt8(ascii: "@")), at > value.startIndex else {
            return false
        }
        let domain = value[(at + 1)...]
        guard let dot = domain.lastIndex(of: UInt8(ascii: ".")),
            domain.allSatisfy(ASCIISet.dotted.contains)
        else { return false }
        let ending = domain[(dot + 1)...]
        return ending.count >= 2 && ending.allSatisfy(isLetter)
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A
    }
}
