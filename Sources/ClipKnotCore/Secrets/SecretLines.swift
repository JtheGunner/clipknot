/// Passwords and keys the form of their line gives away: a value alone on its line below a heading,
/// a command or the name of an account, or a line of a configuration that only consists of a name
/// and its password.
///
/// A line that fits no such form costs one look at its first word, so that text of any size stays
/// cheap.
struct SecretLines {
    typealias Bytes = UnsafeBufferPointer<UInt8>
    typealias Shape = SecretPasswordShape

    let bytes: Bytes
    /// In a long text only a heading counts: it is full of values that stand alone.
    let isDocument: Bool

    private static let longestLine = 240
    private static let mostWords = 5

    /// The value in the line from `start` to `end`.
    func value(from start: Int, to end: Int) -> Range<Int>? {
        guard end - start >= 8, end - start <= Self.longestLine else { return nil }
        var words: [Range<Int>] = []
        var index = start
        while index < end {
            while index < end, bytes[index] <= 0x20 { index += 1 }
            guard index < end else { break }
            let wordStart = index
            while index < end, bytes[index] > 0x20 { index += 1 }
            // Most lines are left here, before anything is stored.
            if words.isEmpty, isDocument, index < end,
                bytes[index..<end].contains(where: { $0 > 0x20 })
            {
                return nil
            }
            guard words.count < Self.mostWords else { return nil }
            words.append(wordStart..<index)
        }
        guard let first = words.first else { return nil }
        if words.count == 1 { return loneValue(first, lineStart: start) }
        return account(words)
    }

    // MARK: - A value alone on its line

    private func loneValue(_ word: Range<Int>, lineStart: Int) -> Range<Int>? {
        if !isDocument, let password = password(behindMailAddress: word) { return password }
        var word = word
        while word.count > 2, "\"'`".utf8.contains(bytes[word.lowerBound]),
            bytes[word.upperBound - 1] == bytes[word.lowerBound]
        {
            word = (word.lowerBound + 1)..<(word.upperBound - 1)
        }
        let value = bytes[word]
        guard value.count >= 8, value.count <= 256,
            value.contains(where: ASCIISet.alphanumeric.contains),
            !SecretStandIn.standsForSecret(value), !SecretValueReader.holdsPlaceholder(value)
        else { return nil }
        if let above = line(above: lineStart) {
            if let cue = heading(above), fits(word, below: cue) { return word }
            guard !isDocument else { return nil }
            if isPrinted(word, by: above) || isAccount(above), isUnmistakable(word) { return word }
            if isPrinted(word, by: above), isRandom(value) { return word }
        }
        guard !isDocument else { return nil }
        if let cue = remark(behind: word.upperBound), fits(word, remarkedAs: cue) { return word }
        return isGenerated(word) ? word : nil
    }

    /// The nearest line above that holds text, at most two blank ones or the start of a block of
    /// code in between.
    private func line(above start: Int) -> Range<Int>? {
        var end = start - 1
        for _ in 0..<4 {
            guard end > 0 else { return nil }
            var from = end
            while from > 0, bytes[from - 1] != 0x0A {
                from -= 1
                if end - from > Self.longestLine { return nil }
            }
            let line = trimmed(from..<end)
            if !line.isEmpty, !bytes[line].starts(with: "```".utf8) { return line }
            end = from - 1
        }
        return nil
    }

    private func trimmed(_ line: Range<Int>) -> Range<Int> {
        var start = line.lowerBound
        var end = line.upperBound
        while start < end, bytes[start] <= 0x20 { start += 1 }
        while end > start, bytes[end - 1] <= 0x20 { end -= 1 }
        return start..<end
    }

    /// What a heading announces, and whether its name is one that only credentials have.
    private struct Announcement {
        let cue: Shape.Cue
        let isStrong: Bool
    }

    /// `## API key`, `# db password`, `**Token:**`, `Here is the token for the mailer:`.
    private func heading(_ line: Range<Int>) -> Announcement? {
        var start = line.lowerBound
        while start < line.upperBound, "#*>-/ ;".utf8.contains(bytes[start]) { start += 1 }
        var end = line.upperBound
        var isLabel = false
        while end > start, "*_: ".utf8.contains(bytes[end - 1]) {
            if bytes[end - 1] == UInt8(ascii: ":") { isLabel = true }
            end -= 1
        }
        guard end > start, end - start <= 120 else { return nil }
        let isTitle = "#*".utf8.contains(bytes[line.lowerBound])
        let words = bytes[start..<end].split(separator: 0x20)
        guard isLabel || isTitle || words.count <= 3, let last = words.last else { return nil }
        // `token = value`, `if (token) {`
        guard !bytes[start..<end].contains(where: { "={}();$<>".utf8.contains($0) }) else {
            return nil
        }
        let phrase = words.suffix(3)
        let names = NameWords(bytes[phrase[phrase.startIndex].startIndex..<end])
        guard !names.isHarmless else { return nil }
        if let cue = SecretProse.cue(named: last.startIndex..<last.endIndex, in: bytes),
            cue != .login
        {
            return Announcement(cue: cue, isStrong: names.strength() == .strong)
        }
        if last.suffix(Self.germanKey.count).elementsEqual(
            Self.germanKey, by: { $0 | 0x20 == $1 | 0x20 })
        {
            return Announcement(cue: .key, isStrong: last.count > Self.germanKey.count)
        }
        // The name may stand further in front when a `:` says that the line introduces something.
        let all = NameWords(bytes[start..<end])
        guard isLabel, all.speakOfCredential, !all.isHarmless else { return nil }
        let isPassword = words.contains {
            SecretProse.cue(named: $0.startIndex..<$0.endIndex, in: bytes) == .password
        }
        return Announcement(cue: isPassword ? .password : .key, isStrong: true)
    }

    private static let germanKey = Array("schlüssel".utf8)

    private func fits(_ word: Range<Int>, below heading: Announcement) -> Bool {
        let value = bytes[word]
        // `Password-Policy2024` is the title of something.
        guard !NameWords(value).speakOfCredential || Shape.isUnmistakable(value) else {
            return false
        }
        switch heading.cue {
        case .password: return Shape.fits(value, .password)
        case .key:
            if Shape.fits(value, .key) { return true }
            return heading.isStrong && (isUnmistakable(word) || isHexKey(value))
        case .login, .code: return false
        }
    }

    // MARK: - What a command prints

    private static let readers = NameWords.set("cat echo printenv pass op type security vault gh")
    private static let generators = [
        "openssl rand", "pwgen", "wg genkey", "wg genpsk", "/dev/urandom", "makepasswd",
        "token_hex", "token_urlsafe", "bw generate", "apg ",
    ].map { Array($0.utf8) }

    /// `$ cat token.txt`, `$ openssl rand -hex 32` in the line above.
    private func isPrinted(_ word: Range<Int>, by line: Range<Int>) -> Bool {
        guard line.count > 4, bytes[line.lowerBound + 1] == 0x20,
            "$%#>".utf8.contains(bytes[line.lowerBound])
        else { return false }
        let command = bytes[(line.lowerBound + 2)..<line.upperBound]
        if Self.generators.contains(where: { generator in
            command.indices.contains { command[$0...].starts(with: generator) }
        }) {
            return true
        }
        let program = command.prefix { $0 > 0x20 }
        let names = NameWords(command.dropFirst(program.count))
        return Self.readers.contains(program.map { $0 | 0x20 }) && names.speakOfCredential
            && !names.namesHash
    }

    // MARK: - Below an account

    private static let accountLabels = NameWords.set(
        "user username login email mail account benutzer benutzername konto name")

    /// `user: anna`, `anna@example.ch`, or a name below an address.
    private func isAccount(_ line: Range<Int>) -> Bool {
        let words = bytes[line].split(separator: 0x20)
        guard let last = words.last, words.count <= 2, last.count <= 64 else { return false }
        if words.count == 2 {
            let label = words[0]
            return label.last == UInt8(ascii: ":")
                && Self.accountLabels.contains(
                    label.filter(ASCIISet.letters.contains).map { $0 | 0x20 })
        }
        if Self.isMailAddress(last) { return true }
        guard last.allSatisfy(ASCIISet.dotted.contains),
            last.contains(where: ASCIISet.lowercase.contains),
            let above = self.line(
                above: bytes[..<line.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0)
        else { return false }
        let address = bytes[above]
        return !address.contains(0x20)
            && (address.starts(with: "https://".utf8) || address.starts(with: "http://".utf8)
                || Self.isHost(address))
    }

    static func isMailAddress(_ word: Slice<Bytes>) -> Bool {
        guard let at = word.firstIndex(of: UInt8(ascii: "@")), at > word.startIndex else {
            return false
        }
        return word[..<at].allSatisfy({ ASCIISet.dotted.contains($0) || $0 == UInt8(ascii: "+") })
            && isHost(word[(at + 1)...])
    }

    /// `mail.example.ch`, `[mail.example.ch]:587`, `nas.local`.
    private static func isHost(_ word: Slice<Bytes>) -> Bool {
        var name = word
        if let colon = name.lastIndex(of: UInt8(ascii: ":")) {
            let port = name[(colon + 1)...]
            guard (2...5).contains(port.count), port.allSatisfy(ASCIISet.decimal.contains) else {
                return false
            }
            name = name[..<colon]
        }
        if name.first == UInt8(ascii: "["), name.last == UInt8(ascii: "]") {
            name = name.dropFirst().dropLast()
        }
        guard let dot = name.lastIndex(of: UInt8(ascii: ".")), dot > name.startIndex else {
            return false
        }
        let ending = name[(dot + 1)...]
        return ending.count >= 2 && ending.count <= 12
            && ending.allSatisfy(ASCIISet.lowercase.contains)
            && name.allSatisfy(ASCIISet.dotted.contains)
    }

    // MARK: - Named by the line below

    private static let pointers = NameWords.set("this that thats that's das dies it's")
    private static let links = NameWords.set("is ist the das der my our mein unser")
    private static let ends = NameWords.set("for für of to from von zum zur fürs und and")

    /// `… \n\nthat's the new wifi password`, `… \nthis is the API key for the mailer`.
    private func remark(behind end: Int) -> Announcement? {
        var index = end
        var breaks = 0
        while index < bytes.count, bytes[index] <= 0x20 || "`\"'".utf8.contains(bytes[index]) {
            if bytes[index] == 0x0A { breaks += 1 }
            index += 1
            if index - end > 16 { return nil }
        }
        guard (1...3).contains(breaks) else { return nil }
        var isLinked = false
        for number in 0..<7 {
            let start = index
            while index < bytes.count, bytes[index] > 0x20 { index += 1 }
            var stop = index
            while stop > start, ".,:!".utf8.contains(bytes[stop - 1]) { stop -= 1 }
            guard stop > start else { return nil }
            let word = bytes[start..<stop].map(ASCIISet.lowercased)
            if number == 0 {
                guard word.count <= 6, Self.pointers.contains(word) else { return nil }
                isLinked = word.count > 4
            } else if word.count <= 6, Self.links.contains(word) {
                isLinked = true
            } else if isLinked,
                let cue = SecretProse.cue(named: start..<stop, in: bytes), cue != .login,
                endsPhrase(at: stop)
            {
                let names = NameWords(bytes[end..<stop])
                return names.namesHash
                    ? nil : Announcement(cue: cue, isStrong: names.strength() == .strong)
            }
            guard index < bytes.count, bytes[index] == 0x20 else { return nil }
            index += 1
        }
        return nil
    }

    /// Whether the noun that ends at `end` is the last one: not `the password policy`.
    private func endsPhrase(at end: Int) -> Bool {
        guard end < bytes.count, bytes[end] == 0x20 else { return true }
        let next = bytes[(end + 1)...].prefix(8).prefix { $0 > 0x20 }
        return Self.ends.contains(next.map(ASCIISet.lowercased))
            || next.first.map { $0 < 0x30 } ?? true
    }

    private func fits(_ word: Range<Int>, remarkedAs remark: Announcement) -> Bool {
        let value = bytes[word]
        if isUnmistakable(word) { return true }
        guard remark.cue == .key else { return false }
        return Shape.fits(value, .key) || remark.isStrong && isHexKey(value)
    }

    // MARK: - Lines of a name and a password

    private static let networks = NameWords.set("wifi wlan ssid")
    private static let pairLabels = NameWords.set(
        "creds credentials login logins zugang zugangsdaten logindaten")

    private func account(_ words: [Range<Int>]) -> Range<Int>? {
        let last = words[words.count - 1]
        let first = bytes[words[0]]
        func holds(_ word: Range<Int>, _ text: StaticString) -> Bool {
            word.count == text.utf8CodeUnitCount
                && bytes[word].elementsEqual(
                    UnsafeBufferPointer(start: text.utf8Start, count: text.utf8CodeUnitCount))
        }
        let isDivided =
            words.count > 2 && ["/", "|"].contains { holds(words[words.count - 2], $0) }
        switch words.count {
        case 2:
            // `[smtp.example.ch]:587 anna:…`
            guard Self.isHost(first),
                let password = SecretPlaces(bytes: bytes).password(ofPair: last),
                isUnmistakable(password)
            else { return nil }
            return password
        case 3:
            if isDivided, Self.isMailAddress(first), isUnmistakable(last) { return last }
            // `Creds: admin …`
            if first.last == UInt8(ascii: ":"),
                Self.pairLabels.contains(first.dropLast().map { $0 | 0x20 }),
                bytes[words[1]].allSatisfy(ASCIISet.dotted.contains), isUnmistakable(last)
            {
                return last
            }
            // `"anna@isp.example" * "…"`
            return holds(words[1], "*") && first.first == UInt8(ascii: "\"")
                ? secret(last) : nil
        case 4:
            // `Wi-Fi: Garden / …`
            if isDivided, first.last == UInt8(ascii: ":"),
                Self.networks.contains(first.filter(ASCIISet.letters.contains).map { $0 | 0x20 })
            {
                return isUnmistakable(last) ? last : nil
            }
            // `anna l2tpd … *`: name, server, secret and address in a file of `pppd`.
            if holds(last, "*") { return secret(words[2]) }
            return login(words)
        default:
            return login(words)
        }
    }

    /// `a1 LOGIN anna …`, as a mail program sends it.
    private func login(_ words: [Range<Int>]) -> Range<Int>? {
        let name = bytes[words[words.count - 3]]
        let tag = bytes[words[words.count - 4]]
        let last = words[words.count - 1]
        guard name.elementsEqual("LOGIN".utf8), tag.count <= 8,
            tag.allSatisfy(ASCIISet.alphanumeric.contains),
            tag.contains(where: ASCIISet.decimal.contains)
        else { return nil }
        return secret(last)
    }

    private func secret(_ word: Range<Int>) -> Range<Int>? {
        var word = word
        if word.count > 2, bytes[word.lowerBound] == UInt8(ascii: "\""),
            bytes[word.upperBound - 1] == UInt8(ascii: "\"")
        {
            word = (word.lowerBound + 1)..<(word.upperBound - 1)
        }
        return isUnmistakable(word) ? word : nil
    }

    /// `anna@example.ch:…` in one word. `git@host:team/project` is an address.
    private func password(behindMailAddress word: Range<Int>) -> Range<Int>? {
        guard let at = bytes[word].firstIndex(of: UInt8(ascii: "@")),
            let colon = bytes[at..<word.upperBound].firstIndex(of: UInt8(ascii: ":")),
            Self.isMailAddress(bytes[word.lowerBound..<colon]),
            !bytes[word.lowerBound..<at].elementsEqual("git".utf8),
            isUnmistakable(colon + 1..<word.upperBound)
        else { return nil }
        return colon + 1..<word.upperBound
    }

    // MARK: - What a value looks like

    private func isUnmistakable(_ word: Range<Int>) -> Bool {
        let value = bytes[word]
        return Shape.isUnmistakable(value) && !SecretStandIn.standsForSecret(value)
            && !SecretValueReader.holdsPlaceholder(value)
    }

    /// 20 hexadecimal digits or more, which are a digest where no name says otherwise.
    private func isHexKey(_ value: Slice<Bytes>) -> Bool { SecretTable.isHexKey(value) }

    /// What a generator prints, whatever it consists of.
    private func isRandom(_ value: Slice<Bytes>) -> Bool {
        let randomness = SecretRandomness(value)
        return randomness.bits >= 50 && randomness.bitsPerCharacter >= 2.7
            && randomness.longestRepeat < 6 && randomness.letters > 0
            && (randomness.digits > 0 || randomness.wordShare < 0.5)
            && !SecretCodeShape.isSequence(value)
    }

    private static let generatedMarks = ASCIISet("!#$%^&*?~@")

    /// `k!0b@$v2$mkPtw`: no word says what it is, but only a generator of passwords writes both
    /// letter cases, digits and such marks into a word nobody can spell.
    private func isGenerated(_ word: Range<Int>) -> Bool {
        let value = bytes[word]
        guard value.count >= 10, value.count <= 64,
            let first = value.first, ASCIISet.alphanumeric.contains(first),
            value.dropLast().contains(where: Self.generatedMarks.contains),
            value.allSatisfy({
                $0 < 0x80 && !"/:;,()[]{}<>|\\\"'`".utf8.contains($0)
            })
        else { return false }
        let randomness = SecretRandomness(value)
        guard randomness.upper > 1, randomness.lower > 1, randomness.digits > 0,
            randomness.bitsPerCharacter >= 3.2
        else { return false }
        // `name=value`, `?a=1&b=2`: a setting or a part of an address.
        let name = value.prefix(while: ASCIISet.word.contains)
        if name.count > 2, name.count < value.count, value[name.endIndex] == UInt8(ascii: "=") {
            return false
        }
        return Shape.isUnspellable(value, inCode: true) && isUnmistakable(word)
    }
}
