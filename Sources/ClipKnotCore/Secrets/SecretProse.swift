/// Finds the credential a sentence tells: `the password for that box is …`, `pw …`, `Login: anna
/// / …`. It reads word by word from the name of the credential to the value, within one sentence.
struct SecretProse {
    typealias Bytes = UnsafeBufferPointer<UInt8>
    typealias Shape = SecretPasswordShape

    let bytes: Bytes

    /// How far and over how many words a sentence is followed.
    private static let reach = 200
    private static let longestSentence = 14

    // MARK: - What the sentence speaks of

    private static let passwordEndings = [
        "password", "passwords", "passwort", "pw", "pwd", "kennwort", "passphrase", "passcode",
        "passwd", "secret", "contrasena", "passe",
    ].map { Array($0.utf8) }
    private static let keyEndings = [
        "key", "token", "keys", "schluessel",
    ].map { Array($0.utf8) }
    private static let credential = Array("credential".utf8)
    /// Next to these a key is none that opens anything.
    private static let otherKeys = NameWords.set(
        "public primary foreign pgp gpg cache sort partition commit hash checksum digest row object"
    )
    /// Behind the name, these make it the name of something else: `API key ID`.
    private static let otherNouns = words(
        "id ids fingerprint hash checksum digest name format length algorithm version type "
            + "länge url file datei policy manager hint")

    /// What the name in `range` announces, nil for a name that is no noun of a sentence.
    static func cue(named range: Range<Int>, in bytes: Bytes) -> Shape.Cue? {
        let end = range.upperBound
        func ends(with word: [UInt8]) -> Bool {
            guard range.count >= word.count else { return false }
            return zip(bytes[(end - word.count)..<end], word).allSatisfy { $0 | 0x20 == $1 }
        }
        if let ending = passwordEndings.first(where: ends) {
            // Two letters could end any word.
            let isShort = ending.count == 2 && range.count > 2
            return isShort && isLetter(bytes[end - 3]) ? nil : .password
        }
        if ends(with: credential) || ends(with: credential + [UInt8(ascii: "s")]) { return .login }
        guard keyEndings.contains(where: ends), !NameWords(bytes[range]).holds(any: otherKeys)
        else { return nil }
        return .key
    }

    // MARK: - The words between name and value

    private static let links = words(
        "is was ist war lautet lautete isch wär heisst heißt est è es era sarà será sera ser be "
            + "sein wäre → -> = reads nimm nimmst use verwende benutze")
    /// `changed to …`, `auf … geändert`: a value may follow, but a place or purpose as well.
    private static let weakLinks = words("to auf zu als as with mit con avec")
    private static let fillers = words(
        "now jetzt jetz still noch nun neu neue new the a just simply einfach aktuell currently "
            + "temporarily vorläufig vorübergehend maintenant adesso ahora ora set gesetzt changed "
            + "probably again wieder weiterhin immer always folgendes folgende following also "
            + "actually eigentlich momentan im moment derzeit initially initial ab sofort sofort "
            + "one toujours encore ancora sempre siempre todavía bitte wohl glaub glaube ich nur "
            + "only exactly genau literally reset value wert du sie you")
    private static let pairWords = words("and und et e y / | with mit con avec , : – — - pw pass")
    /// Marks that are no part of a word next to them.
    private static let openers = marks("\" ' ` ( [ * < « „ “ ‚ ‘ » ‹ （ 「 【 _")
    private static let closers = marks("\" ' ` ) ] , ; < > « » ” “ ’ ‘ › ） 」 】 。 ， 、 …")
    private static let colons = marks(": ：")

    private static func words(_ list: String) -> Set<[UInt8]> {
        Set(list.split(separator: " ").map { Array($0.utf8) })
    }

    private static func marks(_ list: String) -> [[UInt8]] {
        list.split(separator: " ").map { Array($0.utf8) }
    }

    private struct Word {
        var range: Range<Int>
        var isColon = false
        /// Whether a comma or a closing mark follows.
        var isClosed = false
        var endsSentence = false
        var asksQuestion = false
    }

    /// The value the sentence gives for the name that ends at `end`.
    /// - Parameter allowsShort: whether a value may count that only its label gives away.
    func value(behind end: Int, cue: Shape.Cue, allowsShort: Bool) -> Range<Int>? {
        guard mayGoOn(at: end) else { return nil }
        let asks = bytes[end] == UInt8(ascii: "?")
        if asks || cue == .login {
            // `Zugangsdaten:` and then a line for each.
            let isList =
                bytes[end...].starts(with: ":\n".utf8)
                || bytes[end...].starts(with: ":\r\n".utf8)
            return partner(from: end, afterQuestion: asks || isList, isList: isList)
        }
        // `An example hash (of "password") is …` speaks of something else.
        let behind = bytes[end...].prefix(4).first { !"\"'`*".utf8.contains($0) }
        if behind == UInt8(ascii: ")") { return nil }
        let limit = min(bytes.count, end + Self.reach)
        var index = end
        var count = 0
        var isLinked = false
        var isWeaklyLinked = false
        while count < Self.longestSentence,
            let word = nextWord(from: index, limit: limit, lineBreaks: isLinked ? 2 : 0)
        {
            index = word.range.upperBound
            if word.isColon {
                isLinked = true
                continue
            }
            let lowered = bytes[word.range].map(Self.lowercased)
            // A template or code goes on: `{{ .Values.PASSWORD }}@host`.
            if "{}".utf8.contains(lowered[0]) { return nil }
            if Self.links.contains(lowered) {
                isLinked = true
            } else if !isLinked, Self.otherNouns.contains(lowered) {
                return nil
            } else if Self.weakLinks.contains(lowered) {
                isWeaklyLinked = true
                isLinked = false
            } else if isLinked || isWeaklyLinked || count == 0 {
                let value = trimmed(word.range)
                let needed = isWeaklyLinked && !isLinked && cue == .password ? .login : cue
                if Shape.fits(bytes[value], needed) { return value }
                if allowsShort, cue == .password, isLinked || count == 0,
                    isLabelled(value, isLinked: isLinked)
                {
                    return value
                }
                if !Self.fillers.contains(lowered) {
                    isWeaklyLinked = false
                    // What is linked is no value: `the password is required`.
                    if isLinked { return nil }
                }
            }
            count += 1
            if word.asksQuestion { return partner(from: index, afterQuestion: true) }
            if word.endsSentence { return nil }
        }
        return nil
    }

    private func isLabelled(_ value: Range<Int>, isLinked: Bool) -> Bool {
        let word = bytes[value]
        guard Shape.isLabelled(word) else { return false }
        guard Shape.isNumber(word) else { return true }
        // `Passwort 2` and `password is 12 characters long` count something.
        guard isLinked else { return false }
        let next = nextWord(from: value.upperBound, limit: bytes.count, lineBreaks: 0)
        return next.map { !Shape.isUnit(bytes[$0.range]) } ?? true
    }

    /// `anna / …`, `user anna and …`, `as deploy with …`: the second of a pair.
    private func partner(from start: Int, afterQuestion: Bool, isList: Bool = false) -> Range<Int>?
    {
        let limit = min(bytes.count, start + Self.reach)
        // The answer to a question stands on one of the next lines.
        var lineBreaks = afterQuestion ? 3 : 0
        var index = start
        var isPaired = false
        for _ in 0..<Self.longestSentence {
            guard let word = nextWord(from: index, limit: limit, lineBreaks: lineBreaks) else {
                return nil
            }
            index = word.range.upperBound
            let lowered = bytes[word.range].map(Self.lowercased)
            if word.isColon || Self.pairWords.contains(lowered) || Self.links.contains(lowered) {
                isPaired = true
                continue
            }
            // `anna/…` and `anna:…` in one word.
            let split = bytes[word.range].firstIndex { $0 == 0x2F || $0 == 0x3A }
            if let split, split > word.range.lowerBound,
                bytes[word.range.lowerBound..<split].allSatisfy(ASCIISet.dotted.contains)
            {
                let value = trimmed(split + 1..<word.range.upperBound)
                if !Shape.isIssue(bytes[value]), Shape.fits(bytes[value], .login) { return value }
            }
            let value = trimmed(word.range)
            if isPaired, Shape.fits(bytes[value], .login) { return value }
            isPaired = isList || word.isClosed || isPaired && Self.fillers.contains(lowered)
            if word.asksQuestion {
                lineBreaks = 3
            } else if word.endsSentence, lineBreaks == 0 {
                return nil
            }
        }
        return nil
    }

    /// `… is the password`, `… als Passwort`: the value in front of the name.
    func value(before start: Int) -> Range<Int>? {
        var end = start
        var isLinked = false
        for _ in 0..<5 {
            while end > 0, start - end < 80, " \t\"'`,)".utf8.contains(bytes[end - 1]) { end -= 1 }
            var from = end
            while from > 0, end - from < 80, bytes[from - 1] > 0x20 { from -= 1 }
            guard from < end else { return nil }
            let lowered = bytes[from..<end].map(Self.lowercased)
            if Self.links.contains(lowered) || lowered == Self.asWord || lowered == Self.alsWord {
                isLinked = true
            } else if !Self.determiners.contains(lowered) {
                guard isLinked else { return nil }
                while from < end, "\"'`(*".utf8.contains(bytes[from]) { from += 1 }
                let value = trimmed(from..<end)
                return Shape.fits(bytes[value], .login) ? value : nil
            }
            end = from
        }
        return nil
    }

    private static let asWord = Array("as".utf8)
    private static let alsWord = Array("als".utf8)
    private static let determiners = words(
        "the a my our your das dein mein unser ihr s new neue neues current aktuelle root admin "
            + "temporary")

    /// Whether the word in front of the name makes it public: `the public key`.
    func isPublic(before start: Int) -> Bool {
        var end = start
        while end > 0, bytes[end - 1] == 0x20 { end -= 1 }
        var from = end
        while from > 0, end - from < 16, ASCIISet.word.contains(bytes[from - 1]) { from -= 1 }
        return NameWords(bytes[from..<end]).holds(any: Self.otherKeys)
    }

    /// Whether the name is one of a password a person types, rather than of a secret in general.
    func isPasswordLabel(_ name: Range<Int>) -> Bool {
        let secret = "secret".utf8
        return !bytes[name].suffix(secret.count).map { $0 | 0x20 }.elementsEqual(secret)
    }

    // MARK: - Reading words

    /// Whether prose can follow: most names in code are left here.
    private func mayGoOn(at index: Int) -> Bool {
        guard index < bytes.count else { return false }
        let byte = bytes[index]
        if byte == UInt8(ascii: "="), index + 1 < bytes.count {
            return "\"'".utf8.contains(bytes[index + 1])
        }
        return byte == 0x20 || byte >= 0x80 || ":?)/`*\"'>".utf8.contains(byte)
    }

    private func nextWord(from start: Int, limit: Int, lineBreaks: Int) -> Word? {
        var index = start
        var breaks = 0
        while index < limit {
            let byte = bytes[index]
            if byte == 0x0A {
                breaks += 1
                if breaks > lineBreaks { return nil }
                index += 1
            } else if byte <= 0x20 || "?,;.)]>".utf8.contains(byte) {
                index += 1
            } else if let length = mark(in: Self.colons, at: index) {
                return Word(range: index..<index + length, isColon: true)
            } else if let length = mark(in: Self.blanks, at: index)
                ?? mark(in: Self.openers, at: index) ?? mark(in: Self.closers, at: index)
            {
                index += length
            } else {
                break
            }
        }
        guard index < limit else { return nil }
        var end = index
        while end < bytes.count, end - index < 256, bytes[end] > 0x20,
            mark(in: Self.closers, at: end) == nil, mark(in: Self.blanks, at: end) == nil
        {
            // `Passwort:` and `用户名：`, but not `a:b`.
            if let length = mark(in: Self.colons, at: end),
                length > 1 || isBlank(at: end + length)
            {
                break
            }
            end += 1
        }
        guard end > index else { return nil }
        let goesOn = end < bytes.count
        let last = bytes[end - 1]
        let isBreak = !goesOn || isBlank(at: end)
        return Word(
            range: index..<end, isClosed: goesOn && bytes[end] == UInt8(ascii: ","),
            endsSentence: isBreak && end - index > 2 && ".!?".utf8.contains(last)
                || goesOn && bytes[end] == UInt8(ascii: ";"),
            asksQuestion: isBreak && last == UInt8(ascii: "?"))
    }

    private static let blanks = ["\u{A0}", "\u{202F}", "\u{3000}"].map { Array($0.utf8) }

    private func mark(in marks: [[UInt8]], at index: Int) -> Int? {
        marks.first {
            $0[0] == bytes[index] && index + $0.count <= bytes.count
                && ($0.count == 1 || bytes[index..<index + $0.count].elementsEqual($0))
        }?.count
    }

    private func isBlank(at index: Int) -> Bool {
        index >= bytes.count || bytes[index] <= 0x20
    }

    /// Without what the sentence puts behind the value.
    private func trimmed(_ range: Range<Int>) -> Range<Int> {
        var end = range.upperBound
        // `**…**` in Markdown, but a star of its own belongs to the password.
        let start = range.lowerBound
        let isStarred =
            start > 0 && bytes[start - 1] == UInt8(ascii: "*")
            || bytes[range].suffix(2).elementsEqual("**".utf8)
        while end > start,
            ".:".utf8.contains(bytes[end - 1]) || isStarred && bytes[end - 1] == UInt8(ascii: "*")
        {
            end -= 1
        }
        return range.lowerBound..<end
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A
    }
}
