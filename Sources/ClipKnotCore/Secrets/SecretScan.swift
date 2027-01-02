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
    /// Where values start that a sentence calls a password or a table lists as a credential.
    private(set) var passwords: Set<Int> = []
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
    private var lastRefused: Refusal?
    private var reader: SecretValueReader
    /// The line that was last read as the header of a table, and where the last table ends.
    private var headerLine = -1
    private var tableEnd = 0

    /// From this size on a copied text is a document or source file rather than a snippet.
    static let documentLength = 2_000

    init(_ bytes: Bytes) {
        self.bytes = bytes
        reader = SecretValueReader(bytes: bytes)
        isDocument = bytes.count >= Self.documentLength
        scan()
    }

    // MARK: - The pass

    /// What the first two characters of a word can start. The pass comes here at every byte, so
    /// this holds plain numbers only: following references would count them each time.
    private struct Triggers: Sendable {
        /// Index into `lists` for two ASCII characters, 0 for none.
        var table = [UInt16](repeating: 0, count: 1 << 14)
        /// Ranges of `all`.
        var lists: [Range<Int>] = [0..<0]
        var all: [Trigger] = []
        /// The characters of all words.
        var characters: [UInt8] = []
    }

    private struct Trigger: Sendable {
        enum Action: Sendable {
            /// The start of a key, as an index into `formats`.
            case format(Int)
            /// A fixed piece of a key with several parts.
            case composite(SecretCompositeKeys.Anchor)
            /// A word in lower case, found inside longer words and in any letter case.
            case word(Word)
            /// The same for what stands next to a password.
            case argument(SecretArguments.Form)
            /// The same with other words in between.
            case directive(SecretDirectives.Form)
        }

        let action: Action
        /// Where the word stands in `Triggers.characters`.
        let start: Int
        let count: Int
        /// The bit that tells apart letter cases if they do not count, else 0.
        let ignoredBit: UInt8
    }

    private static let formats = SecretTokenFormat.all.sorted { $0.prefix.count > $1.prefix.count }

    private enum Word: Sendable {
        /// The name of a credential.
        case credential
        /// Something in whose lines the expressions look for a credential by its position.
        case position
        /// The same with a command, whose arguments may go on over several lines.
        case command
        /// The name of an option, which counts like a command with a `—` in front. The dash is not
        /// a part of the word, as words have to start in ASCII.
        case emDashOption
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
        /// The parameter of a link that holds its signature.
        case linkSignature
        /// The parameter of a link that lets its holder in.
        case linkOpener
        /// The kind of a Kubernetes object, which may be a secret.
        case kubernetes
    }

    private static let triggers: Triggers = {
        var lists: [Int: [Trigger]] = [:]
        var triggers = Triggers()
        func add(_ action: Trigger.Action, _ word: [UInt8], ignoringCase: Bool) {
            func cases(_ byte: UInt8) -> [UInt8] {
                ignoringCase && (0x61...0x7A).contains(byte) ? [byte, byte - 0x20] : [byte]
            }
            let trigger = Trigger(
                action: action, start: triggers.characters.count, count: word.count,
                ignoredBit: ignoringCase ? 0x20 : 0)
            triggers.characters += word
            for first in cases(word[0]) {
                for second in cases(word[1]) {
                    lists[Int(first) << 7 | Int(second), default: []].append(trigger)
                }
            }
        }
        for anchor in SecretCompositeKeys.Anchor.allCases {
            for literal in anchor.literals {
                add(.composite(anchor), Array(literal.utf8), ignoringCase: false)
            }
        }
        for (index, format) in formats.enumerated() {
            add(.format(index), format.prefix, ignoringCase: false)
        }
        let words: [(String, Word)] = [
            ("secret", .credential), ("token", .credential), ("passw", .credential),
            ("passphrase", .credential), ("pwd", .credential), ("passcode", .credential),
            ("kennwort", .credential), ("credential", .credential), ("auth", .credential),
            ("key", .credential), ("pass", .credential), ("bearer", .credential),
            ("signature", .credential), ("sig", .shortName), ("dsn", .credential),
            ("pat", .credential), ("pepper", .credential), ("seed", .credential),
            ("_code", .credential), ("-code", .credential),
            ("snmp-server community", .community), ("bundle_", .credential), ("cred", .credential),
            ("mdp", .shortName),
            ("pswd", .credential), ("pword", .credential), ("senha", .credential),
            ("clave", .credential), ("contrase", .credential), ("motdepasse", .credential),
            ("psw", .shortName), ("psk", .shortName), ("pw", .shortName), ("kind", .kubernetes),
            ("://", .address), ("sign=", .linkSignature), ("sig=", .linkSignature),
            ("signature=", .linkSignature), ("hmac=", .linkSignature),
            ("code=", .linkOpener), ("magic=", .linkOpener), ("invite=", .linkOpener),
            ("invitation=", .linkOpener),
            ("sk=", .linkOpener), ("sid=", .linkOpener), ("session=", .linkOpener),
            ("jwt=", .linkOpener), ("license=", .linkOpener), ("ticket=", .linkOpener),
            ("://", .position), ("dentified", .position), ("curl", .command),
            ("mysql", .command), ("mariadb", .command), ("sshpass", .command),
            ("--password", .command), ("password", .emDashOption),
            ("-----begin", .privateKey), ("putty-user-key-file-", .privateKey),
            ("---- begin ssh2 ", .privateKey), ("eyj", .jwt),
            ("pw", .spoken(.password)), ("contraseña", .spoken(.password)),
            ("mot de passe", .spoken(.password)),
            ("network key", .spoken(.password)), ("wifi key", .spoken(.password)),
            ("wi-fi key", .spoken(.password)), ("wlan key", .spoken(.password)),
            ("network security key", .spoken(.password)),
            ("wlan-schlüssel", .spoken(.password)), ("wlanschlüssel", .spoken(.password)),
            ("netzwerkschlüssel", .spoken(.password)),
            ("sicherheitsschlüssel", .spoken(.password)),
            ("gemeinsamer schlüssel", .spoken(.password)),
            ("pre-shared key", .spoken(.password)), ("preshared key", .spoken(.password)),
            ("parola d'ordine", .spoken(.password)),
            ("schlüssel", .spoken(.key)), ("login", .spoken(.login)),
            ("log in", .spoken(.login)), ("logged in", .spoken(.login)),
            ("sign in", .spoken(.login)), ("melde dich", .spoken(.login)),
            ("anmeld", .spoken(.login)), ("einlogg", .spoken(.login)),
            ("zugang", .spoken(.login)),
            ("pin", .code), ("puk", .code), ("tan", .code), ("code", .code), ("otp", .code),
        ]
        for (word, kind) in words { add(.word(kind), Array(word.utf8), ignoringCase: true) }
        for (word, form) in SecretArguments.anchors {
            add(.argument(form), Array(word.utf8), ignoringCase: true)
        }
        for (word, form) in SecretDirectives.anchors {
            add(.directive(form), Array(word.utf8), ignoringCase: true)
        }
        for (key, list) in lists {
            triggers.table[key] = UInt16(triggers.lists.count)
            triggers.lists.append(triggers.all.count..<triggers.all.count + list.count)
            triggers.all += list
        }
        return triggers
    }()

    /// 1 for a character of a random run, 2 for a line break, 3 for the start of a label outside
    /// ASCII.
    private static let runClass: [UInt8] = (0..<256).map { value in
        let byte = UInt8(value)
        if SecretPlaces.labelStarts.contains(byte) { return 3 }
        return ASCIISet.base64URL.contains(byte) ? 1 : byte == 0x0A ? 2 : 0
    }

    private mutating func scan() {
        guard bytes.count > 1 else { return }
        let triggers = Self.triggers
        triggers.table.withUnsafeBufferPointer { table in
            triggers.lists.withUnsafeBufferPointer { lists in
                triggers.all.withUnsafeBufferPointer { all in
                    triggers.characters.withUnsafeBufferPointer { characters in
                        Self.runClass.withUnsafeBufferPointer { runClass in
                            scan(runClass, table) { scan, list, index in
                                for trigger in all[lists[list]]
                                where scan.holds(trigger, of: characters, at: index) {
                                    scan.fire(trigger, at: index)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// `fire` gets the index of a list of triggers whose first two characters stand at a position.
    @inline(__always)
    private mutating func scan(
        _ runClass: Bytes, _ table: UnsafeBufferPointer<UInt16>,
        fire: (inout Self, Int, Int) -> Void
    ) {
        let count = bytes.count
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
                if kind == 2 {
                    readLine(until: index)
                    endLine(at: index)
                }
                if kind == 3 { readForeignLabel(at: index) }
            }
            if index + 1 < count, (byte | bytes[index + 1]) < 0x80 {
                let list = table[Int(byte) << 7 | Int(bytes[index + 1])]
                if list != 0 { fire(&self, Int(list), index) }
            }
            index += 1
        }
        if runStart >= 0, count - runStart >= 16 { examine(run: runStart..<count) }
        readLine(until: count)
        closeRegion(at: count)
    }

    /// Whether the word of `trigger` stands at `index`, where its first two characters do.
    @inline(__always)
    private func holds(_ trigger: Trigger, of characters: Bytes, at index: Int) -> Bool {
        guard index + trigger.count <= bytes.count else { return false }
        var offset = 2
        while offset < trigger.count {
            var byte = bytes[index + offset]
            if byte >= 0x41 && byte <= 0x5A { byte |= trigger.ignoredBit }
            if byte != characters[trigger.start + offset] { return false }
            offset += 1
        }
        return true
    }

    private mutating func fire(_ trigger: Trigger, at index: Int) {
        let end = index + trigger.count
        switch trigger.action {
        case .format(let format):
            matchFormat(Self.formats[format], at: index)
        case .composite(let anchor):
            matchComposite(anchor, at: index)
        case .argument(.listedUser):
            let places = SecretPlaces(bytes: bytes)
            if let pair = places.item(behindOption: end - 1),
                let range = places.password(ofPair: pair),
                SecretArguments(bytes: bytes).isPassword(bytes[range])
            {
                appendValue(range)
            }
        case .argument(let form):
            let arguments = SecretArguments(bytes: bytes)
            if let range = arguments.password(form, from: index, end: end) { appendValue(range) }
        case .directive(let form):
            // A command may take several, in any order.
            for range in SecretDirectives(bytes: bytes).passwords(form, from: index, end: end) {
                appendPassword(range)
            }
        case .word(let kind):
            switch kind {
            case .credential: credentialName(at: index, end: end)
            case .shortName:
                guard index == 0 || !ASCIISet.alphanumeric.contains(bytes[index - 1]),
                    end == bytes.count || !ASCIISet.alphanumeric.contains(bytes[end])
                else { return }
                credentialName(at: index, end: end)
            case .position: addRegion(around: index, before: 3, after: 3)
            case .command: addRegion(around: index, before: 1, after: 1, reach: 4_096)
            case .emDashOption:
                guard SecretPosition(bytes: bytes).isBehindEmDash(index) else { return }
                addRegion(around: index - 3, before: 1, after: 1, reach: 4_096)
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
            case .linkSignature:
                if let range = SecretAddressKeys(bytes: bytes).signature(namedAt: index, end: end) {
                    appendValue(range)
                }
            case .linkOpener:
                if let range = SecretAddressKeys(bytes: bytes).opener(namedAt: index, end: end) {
                    appendValue(range)
                }
            case .kubernetes: readKubernetesSecret(at: index)
            }
        }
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

    /// The fixed piece of the key stands at `index`.
    private mutating func matchComposite(_ anchor: SecretCompositeKeys.Anchor, at index: Int) {
        guard index >= tokensUpTo,
            let key = SecretCompositeKeys(bytes: bytes).key(anchor, at: index),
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

    /// The start of the key stands at `index`.
    private mutating func matchFormat(_ format: SecretTokenFormat, at index: Int) {
        guard index >= tokensUpTo,
            index + format.prefix.count + format.length.lowerBound <= bytes.count
        else { return }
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
            // A private key on one line reaches further than what is asked of other anchors.
            closeRegion(at: max(open.reach, open.lastAnchor + Self.longestContext))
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
        // The full stop of a sentence is no part of the name.
        var spokenEnd = nameEnd
        while spokenEnd > wordEnd, bytes[spokenEnd - 1] == UInt8(ascii: ".") { spokenEnd -= 1 }
        // A longer name may hold two of the words; the last one speaks for it.
        if bytes[nameStart] != UInt8(ascii: "-"),
            !SecretPosition(bytes: bytes).isOptionBeforeOption(nameStart..<nameEnd),
            let cue = SecretProse.cue(named: nameStart..<spokenEnd, in: bytes)
        {
            readTable()
            readSentence(around: nameStart..<spokenEnd, cue: cue)
        }
        let isParameter = nameStart > 0 && "?&;".utf8.contains(bytes[nameStart - 1])
        if isParameter, name.isPageToken { return }
        if name.namesIssuedKey, isTornKey(behind: nameEnd) { return }
        if let secret = SecretPlaces(bytes: bytes).secretOfRole(behind: nameStart..<nameEnd) {
            appendValue(secret)
            return
        }
        if strength == .strong, readNeighbours(of: nameStart..<nameEnd, name) { return }
        if strength == .strong, mayBeAssigned(behind: nameEnd) {
            addRegion(around: index, before: 0, after: 2)
        }
        guard var value = value(of: nameStart..<nameEnd, isStrong: strength == .strong),
            value.range.lowerBound >= valuesUpTo || value.isQuoted
        else { return }
        // The next parameter of a query has a name of its own.
        if isParameter, !value.isQuoted, bytes[nameEnd] == UInt8(ascii: "="),
            let next = bytes[value.range].firstIndex(of: UInt8(ascii: "&"))
        {
            guard next > value.range.lowerBound else { return }
            value = .init(
                range: value.range.lowerBound..<next, isQuoted: false, isAssigned: true)
        }
        // The signature of a link opens it to everyone.
        let isSignature =
            isParameter && name.isSignature && value.range.count >= 20
            && bytes[value.range].prefix(32).allSatisfy(ASCIISet.hex.contains)
        if isSignature || isCredential(value, name: strength)
            || strength == .strong
                && SecretPosition(bytes: bytes).isPassword(value, name: nameStart..<nameEnd)
            || strength == .strong && name.namesPassword
                && (value.isAssigned
                    || name.count == 1
                        && SecretPosition(bytes: bytes).isOption(nameStart..<nameEnd))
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

    /// What stands in the next line, item or argument instead of right behind the name.
    private mutating func readNeighbours(of range: Range<Int>, _ name: NameWords) -> Bool {
        let places = SecretPlaces(bytes: bytes)
        if let answer = places.answer(toCommandAt: lineStarts.last ?? 0, behind: range.upperBound) {
            appendValue(answer)
            return true
        }
        if name.endsWithPassword,
            let answer = places.answer(toPromptAt: lineStarts.last ?? 0, behind: range.upperBound),
            SecretArguments(bytes: bytes).isPassword(bytes[answer])
        {
            appendValue(answer)
            return true
        }
        if SecretPosition(bytes: bytes).isOption(range),
            let item = places.item(behindOption: range.upperBound),
            SecretArguments(bytes: bytes).isPassword(bytes[item])
        {
            appendValue(item)
            return true
        }
        if name.endsWithPassword {
            for literal in places.literals(inCallAt: range.upperBound) { appendValue(literal) }
        }
        return false
    }

    /// A value that is no credential, with what else decided about it.
    private struct Refusal {
        let value: SecretValueReader.Value
        let name: NameStrength
    }

    /// Text that repeats itself on one line brings up the same long value again and again.
    private mutating func isCredential(
        _ value: SecretValueReader.Value, name: NameStrength
    ) -> Bool {
        if let last = lastRefused, last.name == name, last.value.isQuoted == value.isQuoted,
            last.value.isAssigned == value.isAssigned, last.value.range.count == value.range.count,
            isSameText(last.value.range, value.range)
        {
            return false
        }
        if SecretValueReader.isCredential(value, in: bytes, name: name) { return true }
        lastRefused = Refusal(value: value, name: name)
        return false
    }

    /// Whether two ranges of the same length hold the same bytes. Compares eight at a time.
    private func isSameText(_ lhs: Range<Int>, _ rhs: Range<Int>) -> Bool {
        let raw = UnsafeRawBufferPointer(bytes)
        var offset = 0
        while offset + 8 <= lhs.count {
            let left = raw.loadUnaligned(fromByteOffset: lhs.lowerBound + offset, as: UInt64.self)
            let right = raw.loadUnaligned(fromByteOffset: rhs.lowerBound + offset, as: UInt64.self)
            if left != right { return false }
            offset += 8
        }
        while offset < lhs.count {
            if bytes[lhs.lowerBound + offset] != bytes[rhs.lowerBound + offset] { return false }
            offset += 1
        }
        return true
    }

    private static let wordEnds = ASCIISet("\"'`<>,;)&")
    private static let tornMarks = ASCIISet("?#^[]*")

    /// `key=9fK2…[x7Q…`, `token - 'ab3…?9d…'`: a pattern or the rest of one, not what a service
    /// hands out.
    private mutating func isTornKey(behind end: Int) -> Bool {
        guard let value = reader.value(behind: end) else { return false }
        var last = value.range.lowerBound
        while last < bytes.count, last - value.range.lowerBound < 256, bytes[last] > 0x20,
            !Self.wordEnds.contains(bytes[last])
        {
            last += 1
        }
        let word = value.range.lowerBound..<last
        guard word.count >= 16, word.count < 256 else { return false }
        // `=` only fills up the end of Base64.
        if "=?#^[*".utf8.contains(bytes[word.lowerBound]), value.isQuoted { return true }
        return word.dropFirst().dropLast().contains { index in
            Self.tornMarks.contains(bytes[index])
                && ASCIISet.alphanumeric.contains(bytes[index - 1])
        }
    }

    // MARK: - Sentences and tables

    private mutating func spokenName(at index: Int, end: Int, cue: SecretPasswordShape.Cue) {
        // Not part of a longer word, a path or a member: `/login:…`.
        if index > 0,
            ASCIISet.word.contains(bytes[index - 1]) || "/.@?&".utf8.contains(bytes[index - 1])
        {
            return
        }
        // `pw` is a word of its own, `Zugangsdaten` goes on.
        var end = end
        while end < bytes.count, ASCIISet.alphanumeric.contains(bytes[end]) {
            if cue == .password { return }
            end += 1
        }
        readTable()
        readSentence(around: index..<end, cue: cue)
    }

    /// `密码：…`, `пароль: …`
    private mutating func readForeignLabel(at index: Int) {
        guard let label = SecretPlaces(bytes: bytes).label(at: index) else { return }
        readSentence(around: index..<(index + label.count), cue: label.cue)
    }

    private mutating func readSentence(around name: Range<Int>, cue: SecretPasswordShape.Cue) {
        let prose = SecretProse(bytes: bytes)
        // A public key may be told in the same words.
        if cue == .key, prose.isPublic(before: name.lowerBound) { return }
        // `SSID Garden, key …`: what opens a network is chosen by a person.
        let cue = cue == .key && prose.speaksOfNetwork(before: name.lowerBound) ? .password : cue
        let value = prose.value(
            behind: name.upperBound, cue: cue,
            allowsShort: !isDocument && prose.isPasswordLabel(name))
        if let value {
            if cue == .password { passwords.insert(value.lowerBound) }
            append(spoken: value)
        } else if cue == .password,
            let value = prose.value(before: name.lowerBound)
                ?? SecretPlaces(bytes: bytes).standard(behind: name.upperBound)
        {
            passwords.insert(value.lowerBound)
            append(spoken: value)
        } else if cue == .key, let value = prose.key(before: name) {
            append(spoken: value)
        }
    }

    /// Reads the value the form of a line gives away. The line ends at `end`.
    private mutating func readLine(until end: Int) {
        guard let start = lineStarts.last,
            let value = SecretLines(bytes: bytes, isDocument: isDocument).value(
                from: start, to: end)
        else { return }
        // A line of an encoded file stands alone as well.
        if value.count >= 16, SecretContext(bytes: bytes).isData(value) { return }
        appendPassword(value)
    }

    /// A value whose place says that it is a password, whatever was found further on already.
    private mutating func appendPassword(_ value: Range<Int>) {
        passwords.insert(value.lowerBound)
        values.append(
            Finding(
                range: value, kind: value.count >= 30 ? .highEntropyToken : .keyValueSecret,
                confidence: .medium))
        valuesUpTo = max(valuesUpTo, value.upperBound)
    }

    /// Reads the table whose header the current line may be.
    private mutating func readTable() {
        guard let start = lineStarts.last, start != headerLine, start >= tableEnd else { return }
        headerLine = start
        guard let table = SecretTable(bytes, headerAt: start) else { return }
        tableEnd = table.end
        for value in table.values {
            passwords.insert(value.lowerBound)
            append(spoken: value)
        }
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
            let value = reader.value(behind: name.upperBound),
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

    private mutating func value(
        of name: Range<Int>, isStrong: Bool
    ) -> SecretValueReader.Value? {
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

    // MARK: - Random runs

    /// Whether a long run may be a secret where it stands. In a document it needs a name for that.
    private func isPlausible(_ run: Range<Int>) -> Bool {
        let context = SecretContext(bytes: bytes)
        if isDocument, !context.isNamedAsCredential(run.lowerBound) { return false }
        return !context.isData(run)
    }

    /// `GIT_COMMIT=9f8c…`: the name in the run hides that the value is a hash.
    private func isAssignedHash(_ value: Range<Int>, in run: Range<Int>) -> Bool {
        let slice = bytes[value]
        return value != run && SecretValueReader.isHashOrIdentifier(slice, SecretRandomness(slice))
    }

    /// `482910573628401:K-tbq…`, `9031728465019382|hJXd…`: the number of an account in front of a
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

    /// `Bq4TzW9e.3kVNRd…`, `s2s.w7mrk2p.hc51xg…`: an ID, perhaps behind a short word, and the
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
        let key = SecretNamedRun(bytes: bytes, isDocument: isDocument).key(in: value)
        if key != nil || reader.isRandomToken(value, isDocument: isDocument) {
            let range = key ?? value
            values.append(
                Finding(range: range, kind: .highEntropyToken, confidence: .medium))
            valuesUpTo = range.upperBound
        }
    }
}
