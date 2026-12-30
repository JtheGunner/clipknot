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

    /// The nouns by their last letter, which most names fail at.
    private static let nouns: [[(word: [UInt8], cue: Shape.Cue)]] = {
        var nouns = [[(word: [UInt8], cue: Shape.Cue)]](repeating: [], count: 256)
        func add(_ words: String, _ cue: Shape.Cue) {
            for word in words.split(separator: " ").map({ Array($0.utf8) }) {
                nouns[Int(word[word.count - 1])].append((word, cue))
            }
        }
        add(
            "password passwords passwort pw pwd kennwort passphrase passcode passwd secret "
                + "contrasena passe pass", .password)
        add("credential credentials", .login)
        add("key token keys schluessel", .key)
        return nouns
    }()
    /// Next to these a key is none that opens anything.
    private static let otherKeys = NameWords.set(
        "public primary foreign pgp gpg cache sort partition commit hash checksum digest row object"
    )
    /// Behind the name, these make it the name of something else: `API key ID`.
    private static let otherNouns =
        ("id ids fingerprint hash checksum digest name format length algorithm version type "
            + "länge url file datei policy manager hint")

    /// What the name in `range` announces, nil for a name that is no noun of a sentence.
    static func cue(named range: Range<Int>, in bytes: Bytes) -> Shape.Cue? {
        let end = range.upperBound
        guard !range.isEmpty else { return nil }
        for noun in nouns[Int(bytes[end - 1] | 0x20)] where noun.word.count <= range.count {
            let start = end - noun.word.count
            var offset = 0
            while offset < noun.word.count, bytes[start + offset] | 0x20 == noun.word[offset] {
                offset += 1
            }
            guard offset == noun.word.count else { continue }
            // Two letters could end any word, and `pass` ends `bypass`.
            if noun.word.count == 2 || noun.word.last == UInt8(ascii: "s") && noun.word.count == 4,
                start > range.lowerBound, ASCIISet.letters.contains(bytes[start - 1])
            {
                return nil
            }
            if noun.cue == .key, NameWords(bytes[range]).holds(any: otherKeys) { return nil }
            return noun.cue
        }
        return nil
    }

    // MARK: - The words between name and value

    private static let links =
        ("is was it's that's ist war lautet lautete isch wär heisst heißt est è es era sarà será sera ser be "
            + "sein wäre → -> = reads sei soit nimmst 是 为 為 は 는 은")
    /// `changed to …`, `auf … geändert`: a value may follow, but a place or purpose as well.
    private static let weakLinks = ("to auf zu als as with mit con avec – — - nun today")
    /// `try …`, `nimm mal …`: how people hand over what the message speaks of.
    private static let handOvers =
        ("try tried use using used enter type nimm nehmt nutze benutze verwende probier probiere "
            + "probiert versuch versuche gib tippe essaie essayez utilise utilisez prova usa prueba")
    private static let fillers =
        ("mal bitte please now jetzt jetz still noch nun neu neue new the a just simply einfach aktuell currently "
            + "temporarily vorläufig vorübergehend maintenant adesso ahora ora set gesetzt changed "
            + "probably again wieder weiterhin immer always folgendes folgende following also "
            + "actually eigentlich momentan im moment derzeit initially initial ab sofort sofort "
            + "one toujours encore ancora sempre siempre todavía bitte wohl glaub glaube ich nur "
            + "only exactly genau literally reset value wert du sie you")
    private static let pairWords = ("and und et e y / | with mit con avec , : – — - pw pass")
    /// Marks that are no part of a word next to them.
    private static let openers = marks("\" ' ` ( [ * < « „ “ ‚ ‘ » ‹ （ 「 【 _")
    private static let closers = marks("\" ' ` ) ] , ; < > « » ” “ ’ ‘ › ） 」 】 。 ， 、 …")
    private static let colons = marks(": ：")

    /// What a word does in a sentence that tells a credential.
    private struct Role: OptionSet {
        let rawValue: UInt16
        static let link = Role(rawValue: 1)
        static let weakLink = Role(rawValue: 2)
        static let filler = Role(rawValue: 4)
        static let pair = Role(rawValue: 8)
        static let otherNoun = Role(rawValue: 16)
        static let determiner = Role(rawValue: 32)
        /// `as`, `als`: what stands in front of the name is the value.
        static let comparison = Role(rawValue: 64)
        /// `pw`: from here on the sentence is read for that name.
        static let password = Role(rawValue: 128)
        static let login = Role(rawValue: 256)
        static let handOver = Role(rawValue: 512)
    }

    private static let roles: [[UInt8]: Role] = {
        var roles: [[UInt8]: Role] = [:]
        let lists: [(String, Role)] = [
            (links, .link), (weakLinks, .weakLink), (fillers, .filler), (pairWords, .pair),
            (otherNouns, .otherNoun), (determiners, .determiner), ("as als", .comparison),
            ("password passwort pw pass kennwort passphrase", .password),
            ("login zugang", .login), (handOvers, .handOver),
        ]
        for (list, role) in lists {
            for word in list.split(separator: " ") {
                roles[Array(word.utf8), default: []].insert(role)
            }
        }
        return roles
    }()
    private static let longestRole = roles.keys.map(\.count).max() ?? 0

    private func role(of range: Range<Int>) -> Role {
        guard range.count <= Self.longestRole else { return [] }
        return Self.roles[bytes[range].map(ASCIISet.lowercased)] ?? []
    }

    private static func marks(_ list: String) -> [[UInt8]] {
        list.split(separator: " ").map { Array($0.utf8) }
    }

    /// Bit 1 for a byte that starts an opening mark or a blank, 2 for a closing one or a blank,
    /// 4 for a colon: most bytes start none and need no comparison.
    private static let markStarts: [UInt8] = {
        var starts = [UInt8](repeating: 0, count: 256)
        for (marks, bit) in [(openers + blanks, UInt8(1)), (closers + blanks, 2), (colons, 4)] {
            for mark in marks { starts[Int(mark[0])] |= bit }
        }
        return starts
    }()

    private struct Word {
        var range: Range<Int>
        var isColon = false
        /// Whether a comma or a closing mark follows.
        var isClosed = false
        var endsSentence = false
        var asksQuestion = false
    }

    /// The value the sentence gives for the name that ends at `end`.
    /// - Parameter allowsShort: whether the name is clear enough, and the text short enough to be
    ///   one message, for a value that only its label or its place in the message gives away.
    func value(behind end: Int, cue: Shape.Cue, allowsShort: Bool) -> Range<Int>? {
        // `Subject: your new password` and the value on a line below.
        if cue == .password, allowsShort, end < bytes.count, "\r\n".utf8.contains(bytes[end]) {
            return handOver(from: end)
        }
        guard mayGoOn(at: end) else { return nil }
        if let value = sentence(from: end, cue: cue, allowsShort: allowsShort) { return value }
        return allowsShort && cue == .password && !isBracketed(at: end) ? handOver(from: end) : nil
    }

    /// `An example hash (of "password") is …` speaks of something else.
    private func isBracketed(at end: Int) -> Bool {
        bytes[end...].prefix(4).first { !"\"'`*".utf8.contains($0) } == UInt8(ascii: ")")
    }

    private func sentence(from end: Int, cue: Shape.Cue, allowsShort: Bool) -> Range<Int>? {
        let asks = bytes[end] == UInt8(ascii: "?")
        if asks || cue == .login {
            // `Zugangsdaten:` and then a line for each.
            let isList =
                bytes[end...].starts(with: ":\n".utf8)
                || bytes[end...].starts(with: ":\r\n".utf8)
            return partner(from: end, afterQuestion: asks || isList, isList: isList)
        }
        if isBracketed(at: end) { return nil }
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
            let role = role(of: word.range)
            // The next name reads on.
            if cue == .password, role.contains(.password) { return nil }
            // A template or code goes on: `{{ .Values.PASSWORD }}@host`.
            if "{}".utf8.contains(bytes[word.range.lowerBound]) { return nil }
            if role.contains(.link) {
                isLinked = true
            } else if !isLinked, role.contains(.otherNoun) {
                return nil
            } else if !role.isDisjoint(with: [.weakLink, .handOver]) {
                isWeaklyLinked = true
                isLinked = false
            } else if isLinked || isWeaklyLinked || count == 0 {
                if cue == .password, let value = password(ofAccount: word.range) { return value }
                let value = trimmed(word.range)
                let needed = isWeaklyLinked && !isLinked && cue == .password ? .login : cue
                // `key: ?9ae…`: the rest of a pattern, which only a password could be.
                let isTorn =
                    cue == .key && value.lowerBound > 0
                    && bytes[value.lowerBound - 1] == UInt8(ascii: "?")
                if !isTorn, Shape.fits(bytes[value], needed) { return value }
                if allowsShort, cue == .password, isLinked || count == 0,
                    isLabelled(value, isLinked: isLinked, nameEnd: end)
                {
                    return value
                }
                if !role.contains(.filler) {
                    isWeaklyLinked = false
                    // What is linked is no value: `the password is required`.
                    if isLinked { return nil }
                }
            } else if cue == .password {
                // `Passwort NAS …`, `the same password as before, …`: nothing links the two, but
                // no other word of a sentence looks like this.
                let value = trimmed(word.range)
                if Shape.isUnmistakable(bytes[value]) { return value }
            }
            count += 1
            if word.asksQuestion { return partner(from: index, afterQuestion: true) }
            if word.endsSentence { return nil }
        }
        return nil
    }

    private func isLabelled(_ value: Range<Int>, isLinked: Bool, nameEnd: Int) -> Bool {
        let word = bytes[value]
        guard Shape.isLabelled(word), !Shape.isInCode(value, behind: nameEnd, in: bytes) else {
            return false
        }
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
            let role = role(of: word.range)
            if role.contains(.login) { return nil }
            if word.isColon || !role.isDisjoint(with: [.pair, .link, .handOver]) {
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
            isPaired = isList || word.isClosed || isPaired && role.contains(.filler)
            if word.asksQuestion {
                lineBreaks = 3
            } else if word.endsSentence, lineBreaks == 0 {
                return nil
            }
        }
        return nil
    }

    private static let accounts = NameWords.set(
        "admin root user sa postgres guest administrator demo default test")

    /// `the password is admin/…`: the usual account in front, then nothing but the password.
    private func password(ofAccount word: Range<Int>) -> Range<Int>? {
        guard let split = bytes[word].firstIndex(where: { $0 == 0x2F || $0 == 0x3A }),
            Self.accounts.contains(bytes[word.lowerBound..<split].map { $0 | 0x20 })
        else { return nil }
        let value = trimmed(split + 1..<word.upperBound)
        return value.count >= 6 && !bytes[value].contains(0x2F)
            && SecretArguments(bytes: bytes).isPassword(bytes[value]) ? value : nil
    }

    /// `The password is wrong? Try …`, `Subject: your password` and a line with nothing but the
    /// value: what a message goes on with behind the sentence that names the credential.
    private func handOver(from start: Int) -> Range<Int>? {
        let limit = min(bytes.count, start + Self.reach)
        var index = start
        var isHandedOver = false
        while let word = nextWord(from: index, limit: limit, lineBreaks: 3) {
            index = word.range.upperBound
            let role = role(of: word.range)
            if role.contains(.password) { return nil }
            if word.isColon || !role.isDisjoint(with: [.handOver, .link]) {
                isHandedOver = true
            } else if word.range.count >= 8, isHandedOver || isAlone(word.range) {
                let value = trimmed(word.range)
                if isHandedOver && Shape.fits(bytes[value], .login)
                    || Shape.isUnmistakable(bytes[value])
                {
                    return value
                }
                isHandedOver = false
            } else if !role.contains(.filler) {
                isHandedOver = false
            }
        }
        return nil
    }

    /// Whether the word has its line for itself, perhaps behind the `>` of a quoted message.
    private func isAlone(_ word: Range<Int>) -> Bool {
        var start = word.lowerBound
        while start > 0, " \t>".utf8.contains(bytes[start - 1]) { start -= 1 }
        guard start == 0 || bytes[start - 1] == 0x0A else { return false }
        return word.upperBound == bytes.count || "\r\n".utf8.contains(bytes[word.upperBound])
    }

    private static let networks = NameWords.set("wifi wlan ssid")

    /// Whether the line in front of the name speaks of a wireless network.
    func speaksOfNetwork(before start: Int) -> Bool {
        SecretContext(bytes: bytes).namesInFront(of: start, reach: 64).holds(any: Self.networks)
    }

    /// `… is the API key for the mailer`, `…, it's the old deploy token`. The name has to be one
    /// of a credential, as a digest is the key or token of many a thing.
    func key(before name: Range<Int>) -> Range<Int>? {
        var index = name.upperBound
        while index < bytes.count, ".,;:!)".utf8.contains(bytes[index]) { index += 1 }
        if index == name.upperBound, index < bytes.count, bytes[index] == 0x20 {
            var end = index + 1
            while end < bytes.count, end - index < 12, bytes[end] > 0x20 { end += 1 }
            guard Self.behindKey.contains(bytes[(index + 1)..<end].map(ASCIISet.lowercased)) else {
                return nil
            }
        } else if index < bytes.count, bytes[index] > 0x20 {
            return nil
        }
        var start = name.lowerBound
        while start > 0, name.lowerBound - start < 24,
            ASCIISet.dotted.contains(bytes[start - 1]) || bytes[start - 1] == 0x20
        {
            start -= 1
        }
        let words = NameWords(bytes[start..<name.upperBound])
        guard words.strength() == .strong, !words.namesHash else { return nil }
        return value(before: name.lowerBound, cue: .key)
    }

    /// What may follow the name when it is the last noun: not `the token refresh`.
    private static let behindKey = NameWords.set("for für of to from von zum zur and und that")

    /// `… is the password`, `… als Passwort`: the value in front of the name.
    func value(before start: Int, cue: Shape.Cue = .login) -> Range<Int>? {
        var end = start
        var isLinked = false
        for _ in 0..<6 {
            while end > 0, start - end < 80, " \t\"'`,)".utf8.contains(bytes[end - 1]) { end -= 1 }
            var from = end
            while from > 0, end - from < 128, bytes[from - 1] > 0x20 { from -= 1 }
            // Part of a longer word is no value.
            guard from < end, from == 0 || bytes[from - 1] <= 0x20 else { return nil }
            let role = role(of: from..<end)
            if !role.isDisjoint(with: [.link, .comparison]) {
                isLinked = true
            } else if !role.contains(.determiner) {
                guard isLinked else { return nil }
                while from < end, "\"'`(*".utf8.contains(bytes[from]) { from += 1 }
                let value = trimmed(from..<end)
                return Shape.fits(bytes[value], cue) ? value : nil
            }
            end = from
        }
        return nil
    }

    private static let determiners =
        ("the a my our your das dein mein unser ihr s new neue neues current aktuelle root admin "
            + "temporary old alte alter api access deploy auth client webhook")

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
        return byte == 0x20 || byte == 0x09 || byte >= 0x80 || ":?)/`*\"'>".utf8.contains(byte)
    }

    /// The end of `<code>`, `</em>` and their like, which only say how a word looks.
    private func endOfInlineTag(at index: Int) -> Int? {
        var end = index + 1
        if end < bytes.count, bytes[end] == UInt8(ascii: "/") { end += 1 }
        let start = end
        while end < bytes.count, end - start < 7, bytes[end] | 0x20 >= 0x61,
            bytes[end] | 0x20 <= 0x7A
        {
            end += 1
        }
        guard end > start, end < bytes.count, bytes[end] == UInt8(ascii: ">"),
            Self.inlineTags.contains(bytes[start..<end].map { $0 | 0x20 })
        else { return nil }
        return end + 1
    }

    private static let inlineTags = NameWords.set("em strong b i code tt kbd samp span u mark")

    private func nextWord(from start: Int, limit: Int, lineBreaks: Int) -> Word? {
        let starts = Self.markStarts
        var index = start
        var breaks = 0
        while index < limit {
            let byte = bytes[index]
            if byte == 0x0A {
                breaks += 1
                if breaks > lineBreaks { return nil }
                index += 1
                continue
            }
            // A quote within a string.
            if byte == UInt8(ascii: "\\"), index + 1 < limit,
                "\"'".utf8.contains(bytes[index + 1])
            {
                index += 2
                continue
            }
            if byte <= 0x20 || "?,;.)]>".utf8.contains(byte) {
                index += 1
                continue
            }
            // `password <em>…</em>`, `password: <code>…</code>`
            if byte == UInt8(ascii: "<"), let end = endOfInlineTag(at: index), end < limit {
                index = end
                continue
            }
            let kind = starts[Int(byte)]
            // `password -> …`
            if byte == UInt8(ascii: "-") || byte == UInt8(ascii: "="), index + 1 < limit,
                bytes[index + 1] == UInt8(ascii: ">")
            {
                return Word(range: index..<index + 2, isColon: true)
            }
            if kind == 0 { break }
            if kind & 4 != 0, let length = mark(in: Self.colons, at: index) {
                return Word(range: index..<index + length, isColon: true)
            }
            guard
                let length = byte < 0x80 && kind & 3 != 0
                    ? 1
                    : mark(in: Self.blanks, at: index) ?? mark(in: Self.openers, at: index)
                        ?? mark(in: Self.closers, at: index)
            else { break }
            index += length
        }
        guard index < limit else { return nil }
        var end = index
        while end < bytes.count, end - index < 256, bytes[end] > 0x20 {
            if bytes[end] == UInt8(ascii: "<"), endOfInlineTag(at: end) != nil { break }
            let kind = starts[Int(bytes[end])]
            if kind & 2 != 0,
                bytes[end] < 0x80 || mark(in: Self.closers, at: end) != nil
                    || mark(in: Self.blanks, at: end) != nil
            {
                break
            }
            // `Passwort:` and `用户名：`, but not `a:b`.
            if kind & 4 != 0, let length = mark(in: Self.colons, at: end),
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
}
