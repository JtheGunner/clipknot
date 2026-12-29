/// One pass over the bytes of a text. It finds keys of a known format and values that look random
/// or stand behind a name that speaks of a credential, and it says where the expressions of
/// `SecretDetector` have to look at all. Offsets are positions in the UTF-8 bytes.
struct SecretScan {
    struct Finding {
        let range: Range<Int>
        let kind: SecretKind
        let confidence: SecretConfidence
    }

    typealias Bytes = UnsafeBufferPointer<UInt8>

    /// Keys of a known format, in order and without overlap.
    private(set) var tokens: [Finding] = []
    /// Values their name or their look gives away, in order of the place that found them.
    private(set) var values: [Finding] = []
    /// Runs of 30 characters or more that a random token may consist of.
    private(set) var longRuns: [Range<Int>] = []
    /// Whole lines the expressions have to read, in order and without overlap.
    private(set) var regions: [Range<Int>] = []
    /// Whether the text is so long that a random value in it needs a reason to be a secret.
    let isDocument: Bool

    private let bytes: Bytes
    /// The end of the last word judged by its parts.
    private var structuredUpTo = 0
    private var valuesUpTo = 0
    private var tokensUpTo = 0
    /// Up to here the entries of a Kubernetes secret are read.
    private var manifestUpTo = 0
    /// Where the latest lines start.
    private var lineStarts = [0]
    private var open: OpenRegion?
    /// The line that was last read as the header of a table, and where the last table ends.
    private var headerLine = -1
    private var tableEnd = 0

    /// From this size on a copied text is a document or source file rather than a snippet.
    static let documentLength = 2_000

    init(_ bytes: Bytes) {
        self.bytes = bytes
        isDocument = bytes.count >= Self.documentLength
        scan()
    }

    // MARK: - The pass

    /// What the first two characters of a word can start.
    private struct Triggers: Sendable {
        /// Index into `lists` for two bytes, 0 for none.
        var table = [UInt16](repeating: 0, count: 1 << 16)
        var lists: [[Trigger]] = [[]]
    }

    private enum Trigger: Sendable {
        case format(SecretTokenFormat)
        /// A fixed piece of a key with several parts.
        case composite(SecretCompositeKeys.Anchor, [UInt8])
        /// A word in lower case, found inside longer words and in any letter case.
        case word([UInt8], Word)
        /// The same for what stands next to a password.
        case argument([UInt8], SecretArguments.Form)
    }

    private enum Word: Sendable {
        /// The name of a credential.
        case credential
        /// Something in whose lines the expressions look for a credential by its position.
        case position
        /// The same with a command, whose arguments may go on over several lines.
        case command
        case privateKey
        case jwt
        /// A word people use for a credential, of which only sentences and tables make use.
        case spoken(SecretPasswordShape.Cue)
        /// The label of a number that opens something.
        case code
        /// The same, but so short that it counts only as a word of its own: `db_pw`.
        case shortName
        /// The password of a network device that answers to SNMP.
        case community
        /// An address, which may be a credential as a whole.
        case address
        /// The kind of a Kubernetes object, which may be a secret.
        case kubernetes
    }

    private static let triggers: Triggers = {
        var triggers = Triggers()
        var indices: [Int: Int] = [:]
        func add(_ trigger: Trigger, first: UInt8, second: UInt8) {
            let key = Int(first) << 8 | Int(second)
            let index = indices[key] ?? triggers.lists.count
            if index == triggers.lists.count {
                triggers.lists.append([])
                indices[key] = index
                triggers.table[key] = UInt16(index)
            }
            triggers.lists[index].append(trigger)
        }
        for anchor in SecretCompositeKeys.Anchor.allCases {
            for literal in anchor.literals.map({ Array($0.utf8) }) {
                add(.composite(anchor, literal), first: literal[0], second: literal[1])
            }
        }
        let formats = SecretTokenFormat.all.sorted { $0.prefix.count > $1.prefix.count }
        for format in formats {
            add(.format(format), first: format.prefix[0], second: format.prefix[1])
        }
        let words: [(String, Word)] = [
            ("secret", .credential), ("token", .credential), ("passw", .credential),
            ("passphrase", .credential), ("pwd", .credential), ("passcode", .credential),
            ("kennwort", .credential), ("credential", .credential), ("auth", .credential),
            ("key", .credential), ("pass", .credential), ("bearer", .credential),
            ("signature", .credential), ("sig", .shortName), ("dsn", .credential),
            ("pat", .credential),
            ("snmp-server community", .community), ("bundle_", .credential), ("cred", .credential),
            ("mdp", .shortName),
            ("pswd", .credential), ("pword", .credential), ("senha", .credential),
            ("clave", .credential), ("contrase", .credential), ("motdepasse", .credential),
            ("psw", .shortName), ("psk", .shortName), ("pw", .shortName), ("kind", .kubernetes),
            ("://", .address),
            ("://", .position), ("dentified", .position), ("curl", .command),
            ("mysql", .command), ("mariadb", .command), ("sshpass", .command),
            ("--password", .command), ("-----begin", .privateKey), ("eyj", .jwt),
            ("pw", .spoken(.password)), ("contraseña", .spoken(.password)),
            ("mot de passe", .spoken(.password)), ("parola d'ordine", .spoken(.password)),
            ("schlüssel", .spoken(.key)), ("login", .spoken(.login)),
            ("log in", .spoken(.login)), ("logged in", .spoken(.login)),
            ("sign in", .spoken(.login)), ("melde dich", .spoken(.login)),
            ("anmeld", .spoken(.login)), ("einlogg", .spoken(.login)),
            ("zugang", .spoken(.login)),
            ("pin", .code), ("puk", .code), ("tan", .code), ("code", .code), ("otp", .code),
        ]
        let named = words.map { (Array($0.0.utf8), Trigger.word(Array($0.0.utf8), $0.1)) }
        let placed = SecretArguments.anchors.map {
            (Array($0.0.utf8), Trigger.argument(Array($0.0.utf8), $0.1))
        }
        for (bytes, trigger) in named + placed {
            func cases(_ byte: UInt8) -> [UInt8] {
                (0x61...0x7A).contains(byte) ? [byte, byte - 0x20] : [byte]
            }
            for first in cases(bytes[0]) {
                for second in cases(bytes[1]) {
                    add(trigger, first: first, second: second)
                }
            }
        }
        return triggers
    }()

    /// 1 for a character of a random run, 2 for a line break.
    private static let runClass: [UInt8] = (0..<256).map { value in
        let byte = UInt8(value)
        return ASCIISet.base64URL.contains(byte) ? 1 : byte == 0x0A ? 2 : 0
    }

    private mutating func scan() {
        let count = bytes.count
        guard count > 1 else { return }
        let triggers = Self.triggers
        triggers.table.withUnsafeBufferPointer { table in
            Self.runClass.withUnsafeBufferPointer { runClass in
                var runStart = -1
                var index = 0
                while index < count {
                    let byte = bytes[index]
                    let kind = runClass[Int(byte)]
                    if kind == 1 {
                        if runStart < 0 { runStart = index }
                    } else {
                        if runStart >= 0 {
                            if index - runStart >= 16 { examine(run: runStart..<index) }
                            runStart = -1
                        }
                        if kind == 2 { endLine(at: index) }
                    }
                    if index + 1 < count {
                        let list = table[Int(byte) << 8 | Int(bytes[index + 1])]
                        if list != 0 {
                            for trigger in triggers.lists[Int(list)] { fire(trigger, at: index) }
                        }
                    }
                    index += 1
                }
                if runStart >= 0, count - runStart >= 16 { examine(run: runStart..<count) }
                closeRegion(at: count)
            }
        }
    }

    private mutating func fire(_ trigger: Trigger, at index: Int) {
        switch trigger {
        case .format(let format):
            matchFormat(format, at: index)
        case .composite(let anchor, let literal):
            matchComposite(anchor, literal, at: index)
        case .argument(let word, let form):
            guard matches(word, at: index),
                let range = SecretArguments(bytes: bytes)
                    .password(form, from: index, end: index + word.count)
            else { return }
            appendValue(range)
        case .word(let word, let kind):
            guard matches(word, at: index) else { return }
            let end = index + word.count
            switch kind {
            case .credential: credentialName(at: index, end: end)
            case .shortName:
                guard index == 0 || !ASCIISet.alphanumeric.contains(bytes[index - 1]),
                    end == bytes.count || !ASCIISet.alphanumeric.contains(bytes[end])
                else { return }
                credentialName(at: index, end: end)
            case .position: addRegion(around: index, before: 3, after: 3)
            case .command: addRegion(around: index, before: 1, after: 1, reach: 4_096)
            case .privateKey: addRegion(around: index, before: 0, after: 0, reach: 17_000)
            case .jwt: matchJWT(at: index)
            case .spoken(let cue): spokenName(at: index, end: end, cue: cue)
            case .code:
                if bytes[index] | 0x20 == UInt8(ascii: "p") { readTable() }
                let reader = SecretNumericCode(bytes: bytes, isDocument: isDocument)
                if let value = reader.value(labelledAt: index..<end) { append(spoken: value) }
            case .community:
                if let name = SecretPosition(bytes: bytes).community(behind: end) {
                    appendValue(name)
                }
            case .address: matchAddress(at: index)
            case .kubernetes: readKubernetesSecret(at: index)
            }
        }
    }

    /// Whether `word`, in lower case, stands at `index` in any letter case.
    private func matches(_ word: [UInt8], at index: Int) -> Bool {
        guard index + word.count <= bytes.count else { return false }
        for offset in 2..<max(word.count, 2) {
            let byte = bytes[index + offset]
            let lowered = byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
            if lowered != word[offset] { return false }
        }
        return true
    }

    // MARK: - Known formats

    /// Whether a key may start at `index`: not within a word. What an escape sequence leaves in
    /// front of it (`\n`, `%3D`, the end of a terminal colour) is no part of a word.
    private func isBoundary(before index: Int) -> Bool {
        guard index > 0, ASCIISet.url.contains(bytes[index - 1]) else { return true }
        let previous = bytes[index - 1]
        if index >= 2, bytes[index - 2] == UInt8(ascii: "\\"), "nrtbfv".utf8.contains(previous) {
            return true
        }
        if index >= 3, bytes[index - 3] == UInt8(ascii: "%"), ASCIISet.hex.contains(previous),
            ASCIISet.hex.contains(bytes[index - 2])
        {
            return true
        }
        if index >= 6, bytes[index - 6] == UInt8(ascii: "\\"),
            bytes[index - 5] == UInt8(ascii: "u"),
            bytes[(index - 4)..<index].allSatisfy(ASCIISet.hex.contains)
        {
            return true
        }
        guard previous == UInt8(ascii: "m") else { return false }
        var start = index - 1
        while start > 0, index - start < 12,
            ASCIISet.decimal.contains(bytes[start - 1]) || bytes[start - 1] == UInt8(ascii: ";")
        {
            start -= 1
        }
        return start > 0 && bytes[start - 1] == UInt8(ascii: "[")
    }

    private mutating func matchComposite(
        _ anchor: SecretCompositeKeys.Anchor, _ literal: [UInt8], at index: Int
    ) {
        guard index >= tokensUpTo, index + literal.count <= bytes.count else { return }
        for offset in 2..<max(2, literal.count)
        where bytes[index + offset] != literal[offset] { return }
        guard let key = SecretCompositeKeys(bytes: bytes).key(anchor, at: index),
            key.range.lowerBound >= tokensUpTo
        else { return }
        tokens.append(Finding(range: key.range, kind: key.kind, confidence: .high))
        tokensUpTo = key.range.upperBound
    }

    private mutating func matchAddress(at index: Int) {
        guard index >= tokensUpTo, let key = SecretAddressKeys(bytes: bytes).key(at: index),
            key.range.lowerBound >= tokensUpTo
        else { return }
        tokens.append(Finding(range: key.range, kind: key.kind, confidence: .high))
        tokensUpTo = key.range.upperBound
    }

    private mutating func readKubernetesSecret(at index: Int) {
        guard index >= manifestUpTo,
            let secret = SecretManifest(bytes: bytes).values(kindAt: index)
        else { return }
        manifestUpTo = secret.end
        for range in secret.values {
            values.append(Finding(range: range, kind: .keyValueSecret, confidence: .medium))
        }
    }

    /// A prefix long enough to be no part of a word may follow `_` or `-`: `MY_tskey-…`.
    private func isBoundary(before index: Int, of prefix: [UInt8]) -> Bool {
        if isBoundary(before: index) { return true }
        let last = prefix[prefix.count - 1]
        return prefix.count >= 5 && !ASCIISet.alphanumeric.contains(last)
            && "_-".utf8.contains(bytes[index - 1])
    }

    private mutating func matchFormat(_ format: SecretTokenFormat, at index: Int) {
        guard index >= tokensUpTo,
            index + format.prefix.count + format.length.lowerBound <= bytes.count
        else { return }
        for offset in 2..<max(2, format.prefix.count)
        where bytes[index + offset] != format.prefix[offset] { return }
        guard isBoundary(before: index, of: format.prefix) else { return }
        let start = index + format.prefix.count
        var end = start
        while end < bytes.count, end - start < format.length.upperBound,
            format.characters.contains(bytes[end])
        {
            end += 1
        }
        while end > start, bytes[end - 1] == UInt8(ascii: ".") { end -= 1 }
        guard end - start >= format.length.lowerBound else { return }
        let goesOn = end < bytes.count && ASCIISet.alphanumeric.contains(bytes[end])
        let isOwnKind = format.kind != .highEntropyToken
        if goesOn, !isOwnKind || format.kind == .awsAccessKeyID || format.kind == .googleAPIKey {
            return
        }
        let rest = SecretRandomness(Self.core(of: bytes[start..<end]))
        // Behind `_` or `-` the prefix may be a coincidence.
        if format.needsRandomRest || !isBoundary(before: index),
            rest.bitsPerCharacter < 2.7 || rest.digits == 0 && rest.wordShare > 0.55
                || rest.longestRepeat > 5
        {
            return
        }
        // A documentation example such as `ghp_xxxxxxxx…`.
        if rest.longestRepeat * 2 > rest.count { return }
        // `acme_live_…`: the word in front of a prefix that is no service's own belongs to the key.
        var first = index
        if !isBoundary(before: index), format.kind == .highEntropyToken {
            while first > tokensUpTo, index - first < 24, ASCIISet.word.contains(bytes[first - 1]) {
                first -= 1
            }
            if NameWords(bytes[first..<index]).strength() > .none
                || !isBoundary(before: first)
            {
                first = index
            }
        }
        tokens.append(Finding(range: first..<end, kind: format.kind, confidence: .high))
        tokensUpTo = end
    }

    /// The part between `-`, `_` and `.` that decides whether a key is random: an ID in front of it
    /// may be regular. A key of many short parts, such as a UUID, is judged as a whole.
    private static func core(of rest: Slice<Bytes>) -> Slice<Bytes> {
        let parts = rest.split(whereSeparator: { "-_.".utf8.contains($0) })
        guard parts.count > 1, let longest = parts.max(by: { $0.count < $1.count }),
            longest.count >= 16
        else { return rest }
        // Of two parts of nearly the same length, the last one is the secret.
        if let last = parts.last, last.count >= 16 { return last }
        return longest
    }

    private mutating func matchJWT(at index: Int) {
        guard index >= tokensUpTo, isBoundary(before: index), bytes[index] == UInt8(ascii: "e"),
            bytes[index + 1] == UInt8(ascii: "y"), bytes[index + 2] == UInt8(ascii: "J")
        else { return }
        var end = index
        for part in 0..<3 {
            let start = end
            while end < bytes.count, ASCIISet.url.contains(bytes[end]) { end += 1 }
            guard end - start >= (part == 2 ? 8 : 11) else { return }
            if part < 2 {
                guard end < bytes.count, bytes[end] == UInt8(ascii: ".") else { return }
                end += 1
            }
            if part == 0, end + 2 < bytes.count,
                bytes[end] != UInt8(ascii: "e") || bytes[end + 1] != UInt8(ascii: "y")
            {
                return
            }
        }
        // `prod:name-of-project|eyJ…`: what names the project belongs to the key.
        var start = index
        if start > 1, bytes[start - 1] == UInt8(ascii: "|") {
            start -= 1
            while start > tokensUpTo, index - start < 80,
                ASCIISet.url.contains(bytes[start - 1]) || bytes[start - 1] == UInt8(ascii: ":")
            {
                start -= 1
            }
        }
        tokens.append(Finding(range: start..<end, kind: .jwt, confidence: .high))
        tokensUpTo = end
    }

    // MARK: - Regions for the expressions

    /// How far a region reaches on a long line.
    private static let longestContext = 2_048

    /// The region the pass is in: its end is known once the lines it needs are read.
    private struct OpenRegion {
        let start: Int
        var linesLeft: Int
        /// The region goes on at least up to here.
        var reach: Int
        var lastAnchor: Int
    }

    private mutating func addRegion(
        around index: Int, before: Int, after: Int, reach: Int = 0
    ) {
        // A short text is read as a whole.
        guard isDocument else {
            if regions.isEmpty { regions = [0..<bytes.count] }
            return
        }
        if let open, index - open.lastAnchor > Self.longestContext, index > open.reach {
            closeRegion(at: open.lastAnchor + Self.longestContext)
        }
        if var current = open {
            current.linesLeft = max(current.linesLeft, after)
            current.reach = max(current.reach, index + reach)
            current.lastAnchor = index
            open = current
            return
        }
        let line = lineStarts[max(0, lineStarts.count - 1 - before)]
        var start = max(line, index - Self.longestContext, regions.last?.upperBound ?? 0)
        while start > 0, bytes[start] & 0xC0 == 0x80 { start -= 1 }
        open = OpenRegion(
            start: start, linesLeft: after, reach: index + reach, lastAnchor: index)
    }

    private mutating func endLine(at index: Int) {
        if lineStarts.count == 8 { lineStarts.removeFirst(4) }
        lineStarts.append(index + 1)
        guard let current = open, index >= current.reach else { return }
        if index - current.lastAnchor > Self.longestContext, current.reach == current.lastAnchor {
            closeRegion(at: current.lastAnchor + Self.longestContext)
        } else if current.linesLeft == 0 {
            closeRegion(at: index)
        } else {
            open?.linesLeft -= 1
        }
    }

    private mutating func closeRegion(at index: Int) {
        guard let current = open else { return }
        var end = min(index, bytes.count)
        while end < bytes.count, bytes[end] & 0xC0 == 0x80 { end += 1 }
        regions.append(current.start..<end)
        open = nil
    }

    // MARK: - Values behind a name

    /// How clearly a name speaks of a credential.
    enum NameStrength: Int, Comparable {
        case none, weak, strong

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private static func isNameByte(_ byte: UInt8) -> Bool { ASCIISet.dotted.contains(byte) }

    private mutating func credentialName(at index: Int, end wordEnd: Int) {
        var nameStart = index
        while nameStart > 0, index - nameStart < 64, Self.isNameByte(bytes[nameStart - 1]) {
            nameStart -= 1
        }
        var nameEnd = wordEnd
        while nameEnd < bytes.count, nameEnd - wordEnd < 48, Self.isNameByte(bytes[nameEnd]) {
            nameEnd += 1
        }
        if readBundlerCredential(nameStart..<nameEnd) { return }
        // Longer than the names people give, or a value itself.
        guard nameEnd - nameStart <= 100 else { return }
        let name = NameWords(bytes[nameStart..<nameEnd])
        let strength = name.strength()
        guard strength > .none else { return }
        if let secret = SecretPosition(bytes: bytes).deviceSecret(behind: nameEnd) {
            appendValue(secret)
            return
        }
        // A longer name may hold two of the words; the last one speaks for it.
        if bytes[nameStart] != UInt8(ascii: "-"),
            let cue = SecretProse.cue(named: nameStart..<nameEnd, in: bytes)
        {
            readTable()
            readSentence(around: nameStart..<nameEnd, cue: cue)
        }
        let isParameter = nameStart > 0 && "?&;".utf8.contains(bytes[nameStart - 1])
        if isParameter, name.isPageToken { return }
        if name.namesIssuedKey, isTornKey(behind: nameEnd) { return }
        if strength == .strong, mayBeAssigned(behind: nameEnd) {
            addRegion(around: index, before: 0, after: 2)
        }
        guard let value = value(of: nameStart..<nameEnd, isStrong: strength == .strong),
            value.range.lowerBound >= valuesUpTo || value.isQuoted
        else { return }
        // The signature of a link opens it to everyone.
        let isSignature =
            isParameter && name.isSignature && value.range.count >= 20
            && bytes[value.range].prefix(32).allSatisfy(ASCIISet.hex.contains)
        if isSignature || SecretValueReader.isCredential(value, in: bytes, name: strength)
            || strength == .strong
                && SecretPosition(bytes: bytes).isPassword(value, name: nameStart..<nameEnd)
            || strength == .strong && name.namesPassword
                && (value.isAssigned || name.count == 1 && bytes[nameStart] == UInt8(ascii: "-"))
                && SecretPasswordShape.isUnspellable(bytes[value.range], inCode: true)
            || name.speaksOfPair && value.isAssigned
                && SecretPosition(bytes: bytes).isEncodedPair(value.range)
        {
            let isLong = value.range.count >= 30
            values.append(
                Finding(
                    range: value.range, kind: isLong ? .highEntropyToken : .keyValueSecret,
                    confidence: .medium))
            valuesUpTo = value.range.upperBound
        }
    }

    /// `key=9fK2…[x7Q…`, `token - 'ab3…?9d…'`: a pattern or the rest of one, not what a service
    /// hands out.
    private func isTornKey(behind end: Int) -> Bool {
        guard let value = SecretValueReader(bytes: bytes).value(behind: end) else { return false }
        var last = value.range.lowerBound
        while last < bytes.count, last - value.range.lowerBound < 256, bytes[last] > 0x20,
            !"\"'`<>,;)&".utf8.contains(bytes[last])
        {
            last += 1
        }
        let word = value.range.lowerBound..<last
        guard word.count >= 16, word.count < 256 else { return false }
        // `=` only fills up the end of Base64.
        if "=?#^[*".utf8.contains(bytes[word.lowerBound]), value.isQuoted { return true }
        return word.dropFirst().dropLast().contains { index in
            "?#^[]*".utf8.contains(bytes[index])
                && ASCIISet.alphanumeric.contains(bytes[index - 1])
        }
    }

    // MARK: - Sentences and tables

    private mutating func spokenName(at index: Int, end: Int, cue: SecretPasswordShape.Cue) {
        // `pw` is a word of its own, `Zugangsdaten` goes on.
        var end = end
        while end < bytes.count, ASCIISet.alphanumeric.contains(bytes[end]) {
            if cue == .password { return }
            end += 1
        }
        // Nor is it part of a longer word, a path or a member: `/login:…`.
        if index > 0,
            ASCIISet.word.contains(bytes[index - 1]) || "/.@?&".utf8.contains(bytes[index - 1])
        {
            return
        }
        readTable()
        readSentence(around: index..<end, cue: cue)
    }

    private mutating func readSentence(around name: Range<Int>, cue: SecretPasswordShape.Cue) {
        let prose = SecretProse(bytes: bytes)
        // A public key may be told in the same words.
        if cue == .key, prose.isPublic(before: name.lowerBound) { return }
        let value = prose.value(
            behind: name.upperBound, cue: cue,
            allowsShort: !isDocument && prose.isPasswordLabel(name))
        if let value {
            append(spoken: value)
        } else if cue == .password, let value = prose.value(before: name.lowerBound) {
            append(spoken: value)
        }
    }

    /// Reads the table whose header the current line may be.
    private mutating func readTable() {
        guard let start = lineStarts.last, start != headerLine, start >= tableEnd else { return }
        headerLine = start
        guard let table = SecretTable(bytes, headerAt: start) else { return }
        tableEnd = table.end
        for value in table.values { append(spoken: value) }
    }

    private mutating func append(spoken value: Range<Int>) {
        if value.count >= 16, SecretContext(bytes: bytes).isData(value) { return }
        values.append(
            Finding(
                range: value, kind: value.count >= 30 ? .highEntropyToken : .keyValueSecret,
                confidence: .medium))
    }

    private mutating func appendValue(_ range: Range<Int>) {
        guard range.lowerBound >= valuesUpTo else { return }
        values.append(Finding(range: range, kind: .keyValueSecret, confidence: .medium))
        valuesUpTo = range.upperBound
    }

    /// `BUNDLE_GEMS__EXAMPLE__COM=user:password`: Bundler names the setting after the host of the
    /// gem server, and its value is always a credential.
    private mutating func readBundlerCredential(_ name: Range<Int>) -> Bool {
        let slice = bytes[name]
        guard slice.starts(with: "BUNDLE_".utf8), slice.count >= 12,
            zip(slice, slice.dropFirst()).contains(where: { $0 == 0x5F && $1 == 0x5F }),
            let value = SecretValueReader(bytes: bytes).value(behind: name.upperBound),
            value.isAssigned, value.range.count >= 8, value.range.lowerBound >= valuesUpTo,
            !SecretValueReader.standsForValue(bytes[value.range]),
            !SecretCodeShape.isCode(bytes[value.range], isQuoted: value.isQuoted),
            !bytes[value.range].elementsEqual("username:password".utf8),
            bytes[value.range].contains(where: ASCIISet.decimal.contains)
                || bytes[value.range].contains(UInt8(ascii: ":"))
        else { return false }
        appendValue(value.range)
        return true
    }

    private func value(of name: Range<Int>, isStrong: Bool) -> SecretValueReader.Value? {
        let reader = SecretValueReader(bytes: bytes)
        var end = name.upperBound
        // `<Pass encoding="base64">`: the attributes belong to the name.
        if name.lowerBound > 0, bytes[name.lowerBound - 1] == UInt8(ascii: "<"), end < bytes.count,
            bytes[end] == 0x20
        {
            let tag = bytes[end..<min(bytes.count, end + 48)]
            if let close = tag.firstIndex(of: UInt8(ascii: ">")) { end = close }
        }
        guard let value = reader.value(behind: end) else { return nil }
        // An env file takes any character up to the blank, and generated keys use them.
        if isStrong, !value.isQuoted, value.range.lowerBound == name.upperBound + 1,
            bytes[name.upperBound] == UInt8(ascii: "="),
            name.lowerBound == 0 || bytes[name.lowerBound - 1] <= 0x20
        {
            let line = value.range.lowerBound..<reader.endOfLineValue(from: value.range.lowerBound)
            if line.count > value.range.count, SecretValueReader.isDense(bytes[line]) {
                return .init(range: line, isQuoted: false, isAssigned: true)
            }
        }
        return value
    }

    /// Whether `:` or `=` follows, perhaps behind a quote and blanks.
    private func mayBeAssigned(behind index: Int) -> Bool {
        var index = index
        let limit = min(bytes.count, index + 14)
        while index < limit {
            switch bytes[index] {
            case UInt8(ascii: ":"), UInt8(ascii: "="): return true
            case UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "\\"), 0x20, 0x09, 0x0A, 0x0D:
                index += 1
            // A blank outside ASCII.
            case 0x80...: index += 1
            default: return false
            }
        }
        return false
    }

    static func strength(of name: Slice<Bytes>) -> NameStrength {
        // Longer than the names people give, or a value itself.
        guard name.count <= 100 else { return .none }
        return NameWords(name).strength()
    }

    // MARK: - Random runs

    /// Whether a long run may be a secret where it stands. In a document it needs a name for that.
    private func isPlausible(_ run: Range<Int>) -> Bool {
        let context = SecretContext(bytes: bytes)
        if context.isData(run) { return false }
        return !isDocument || context.isNamedAsCredential(run.lowerBound)
    }

    /// `GIT_COMMIT=9f8c…`: the name in the run hides that the value is a hash.
    private func isAssignedHash(_ value: Range<Int>, in run: Range<Int>) -> Bool {
        let slice = bytes[value]
        return value != run && SecretValueReader.isHashOrIdentifier(slice, SecretRandomness(slice))
    }

    /// `715268876851676:V-ffw…`, `1477036645700765|wRPf…`: the number of an account in front of a
    /// random value belongs to the key.
    private func joinedKey(_ value: Range<Int>) -> Range<Int>? {
        guard value.lowerBound > 1, value.count >= 20, value.count <= 256 else { return nil }
        let joint = bytes[value.lowerBound - 1]
        if joint == UInt8(ascii: ".") { return dottedKey(value) }
        guard joint == UInt8(ascii: ":") || joint == UInt8(ascii: "|") else { return nil }
        var start = value.lowerBound - 1
        while start > 0, ASCIISet.decimal.contains(bytes[start - 1]), value.lowerBound - start < 24
        {
            start -= 1
        }
        let digits = value.lowerBound - 1 - start
        guard digits >= (joint == UInt8(ascii: ":") ? 8 : 1),
            start == 0 || !ASCIISet.dotted.contains(bytes[start - 1])
        else { return nil }
        let slice = bytes[value]
        let randomness = SecretRandomness(slice)
        guard randomness.bits >= 80, randomness.bitsPerCharacter >= 3.3, randomness.digits > 0,
            randomness.longestRepeat < 6, !randomness.isHex, isPlausible(value) || !isDocument,
            !slice.contains(UInt8(ascii: "/"))
        else { return nil }
        return start..<value.upperBound
    }

    /// `XnLAIs3k.8lUSGw…`, `s2s.jtyj4us.bl62fb…`: an ID, perhaps behind a short word, and the
    /// secret. Names tied by dots are code or a host.
    private func dottedKey(_ value: Range<Int>) -> Range<Int>? {
        guard !isDocument,
            value.upperBound == bytes.count || !"._-/(".utf8.contains(bytes[value.upperBound])
        else { return nil }
        let slice = bytes[value]
        let secret = SecretRandomness(slice)
        guard secret.bits >= 70, secret.bitsPerCharacter >= 3.2, secret.longestRepeat < 6,
            secret.digits > 1 || secret.upper > 2 && secret.lower > 2, secret.wordShare < 0.6,
            !secret.isHex, !slice.contains(where: { "/+=".utf8.contains($0) })
        else { return nil }
        var start = value.lowerBound - 1
        while start > 0, ASCIISet.dotted.contains(bytes[start - 1]), value.lowerBound - start < 80 {
            start -= 1
        }
        guard start == 0 || !"/@$%#".utf8.contains(bytes[start - 1]) else { return nil }
        let parts = bytes[start..<(value.lowerBound - 1)].split(separator: UInt8(ascii: "."))
        guard let id = parts.last, parts.count <= 2, id.count >= 6 else { return nil }
        let randomness = SecretRandomness(id)
        guard !SecretCodeShape.isName(id) || randomness.digits > 1,
            randomness.bitsPerCharacter >= 2.8
        else { return nil }
        return start..<value.upperBound
    }

    private mutating func examine(run: Range<Int>) {
        var run = run
        // `=` in front belongs to an assignment, not to the value.
        while run.lowerBound < run.upperBound, bytes[run.lowerBound] == UInt8(ascii: "=") {
            run = (run.lowerBound + 1)..<run.upperBound
        }
        guard run.count >= 16 else { return }
        // `NAME=value` in one run.
        var value = run
        if let equals = bytes[run].firstIndex(of: UInt8(ascii: "=")), equals < run.upperBound - 8,
            bytes[equals + 1] != UInt8(ascii: "=")
        {
            value = (equals + 1)..<run.upperBound
        }
        if run.count >= 30, isPlausible(value), !isAssignedHash(value, in: run) {
            longRuns.append(run)
        }
        guard value.count <= 4_096 else { return }
        if value.lowerBound >= structuredUpTo {
            let word = SecretStructuredToken(bytes: bytes, isDocument: isDocument).key(
                around: value)
            structuredUpTo = word.end
            if let key = word.key, key.lowerBound >= max(tokensUpTo, valuesUpTo),
                !SecretContext(bytes: bytes).isData(value)
            {
                values.append(Finding(range: key, kind: .highEntropyToken, confidence: .medium))
                valuesUpTo = key.upperBound
                return
            }
        }
        if value.lowerBound >= max(tokensUpTo, valuesUpTo), let key = joinedKey(value) {
            values.append(Finding(range: key, kind: .highEntropyToken, confidence: .medium))
            valuesUpTo = key.upperBound
            return
        }
        guard value.count >= 16, value.lowerBound >= valuesUpTo, value.lowerBound >= tokensUpTo
        else { return }
        if !isDocument, let pair = SecretPair(bytes: bytes).key(around: value),
            pair.lowerBound >= max(tokensUpTo, valuesUpTo), isPlausible(value)
        {
            values.append(Finding(range: pair, kind: .highEntropyToken, confidence: .medium))
            valuesUpTo = pair.upperBound
            return
        }
        let reader = SecretValueReader(bytes: bytes)
        let key = SecretNamedRun(bytes: bytes, isDocument: isDocument).key(in: value)
        if key != nil || reader.isRandomToken(value, isDocument: isDocument) {
            let range = key ?? value
            values.append(
                Finding(range: range, kind: .highEntropyToken, confidence: .medium))
            valuesUpTo = range.upperBound
        }
    }
}
