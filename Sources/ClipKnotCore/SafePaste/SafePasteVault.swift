import Foundation

/// The secrets that left as placeholders, so an answer can get them back. A plain value: whoever
/// owns it decides where it is kept (Keychain, DPAPI, the memory of a browser).
public struct SafePasteVault: Sendable, Codable, Equatable {
    public struct Entry: Sendable, Codable, Equatable {
        public let placeholder: SafePastePlaceholder
        public let value: String
        public internal(set) var lastUsed: Date
        /// What touched the value when it was replaced. Only next to the same character is a
        /// placeholder with something glued to it still this placeholder.
        var gluedBefore: String
        var gluedAfter: String
    }

    /// Text compared byte by byte. `String` treats composed and decomposed letters as equal, and
    /// a password must come back exactly as it was.
    private struct Bytes: Hashable {
        let bytes: [UInt8]
        init(_ text: String) { bytes = Array(text.utf8) }
    }

    public static let defaultLifetime: TimeInterval = 7 * 24 * 60 * 60
    public static let maximumEntries = 2_000
    static let maximumHosts = 5_000
    /// What a placeholder can hold in its six digits.
    static let maximumNumber = 1_000_000

    public private(set) var entries: [Entry] = []
    /// Hosts named in texts the user pasted. A link to any other host does not get a secret.
    private(set) var hosts: Set<String> = []
    private var counters: [String: Int] = [:]
    private var byValue: [Bytes: Int] = [:]
    private var byTag: [String: Int] = [:]

    private struct Needle {
        let bytes: [UInt8]
        let label: String
    }
    private static let needlePrefix = 8
    private static let maximumEncodedLength = 4_096
    /// What to look for in a text, by its first eight bytes.
    private var needles: [UInt64: [Needle]] = [:]

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    private enum CodingKeys: String, CodingKey { case entries, hosts, counters }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.decode([Entry].self, forKey: .entries)
        hosts = try container.decode(Set<String>.self, forKey: .hosts)
        counters = try container.decode([String: Int].self, forKey: .counters)
        let numbers = Array(counters.values) + entries.map(\.placeholder.number)
        guard numbers.allSatisfy((0..<Self.maximumNumber).contains) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Number out of range"))
        }
        reindex()
    }

    public static func == (lhs: SafePasteVault, rhs: SafePasteVault) -> Bool {
        lhs.entries == rhs.entries && lhs.hosts == rhs.hosts && lhs.counters == rhs.counters
    }

    /// The placeholder for a value: the one it already has, or a new one whose tag is none of
    /// `tags`.
    mutating func placeholder(
        for value: String, label: String, avoiding tags: Set<UInt64>, now: Date
    ) -> SafePastePlaceholder {
        if let known = byValue[Bytes(value)] {
            entries[known].lastUsed = now
            return entries[known].placeholder
        }
        let number = (counters[label] ?? 0) + 1
        counters[label] = number
        var tag = SafePastePlaceholder.randomTag()
        while byTag[tag] != nil || tags.contains(SafePastePlaceholder.packed(tag)) {
            tag = SafePastePlaceholder.randomTag()
        }
        let placeholder = SafePastePlaceholder(label: label, number: number, tag: tag)
        append(
            Entry(
                placeholder: placeholder, value: value, lastUsed: now, gluedBefore: "",
                gluedAfter: ""))
        return placeholder
    }

    mutating func note(glueOf occurrence: SafePastePlaceholder.Occurrence) {
        guard let index = byTag[occurrence.placeholder.tag] else { return }
        if let scalar = occurrence.gluedBefore { entries[index].gluedBefore.addScalar(scalar) }
        if let scalar = occurrence.gluedAfter { entries[index].gluedAfter.addScalar(scalar) }
    }

    /// Where a secret of this vault stands in `text`, as itself or in another encoding, by byte
    /// offset. Finds a password on its own that nothing around it gives away.
    func knownValues(in text: [UInt8]) -> [(range: Range<Int>, label: String)] {
        guard !needles.isEmpty, text.count >= Self.needlePrefix else { return [] }
        let plain = matches(in: text)
        // The same value may be wrapped or coloured, or hold characters nobody sees.
        let visible = SafePasteEncodings.visible(text)
        guard visible.bytes.count < text.count else { return plain }
        return plain
            + matches(in: visible.bytes).map { match in
                (
                    visible.origins[match.range.lowerBound]..<visible.origins[
                        match.range.upperBound - 1] + 1, match.label
                )
            }
    }

    private func matches(in text: [UInt8]) -> [(range: Range<Int>, label: String)] {
        var result: [(range: Range<Int>, label: String)] = []
        var window: UInt64 = 0
        for index in text.indices {
            window = window << 8 | UInt64(text[index])
            let start = index - Self.needlePrefix + 1
            guard start >= 0, start >= result.last?.range.upperBound ?? 0,
                let candidates = needles[window]
            else { continue }
            let longest = candidates.filter { text[start...].starts(with: $0.bytes) }
                .max { $0.bytes.count < $1.bytes.count }
            if let longest {
                result.append((start..<start + longest.bytes.count, longest.label))
            }
        }
        return result
    }

    /// The entry a placeholder names. Label, number and tag all have to agree.
    func entry(for placeholder: SafePastePlaceholder) -> Entry? {
        guard let index = byTag[placeholder.tag], entries[index].placeholder == placeholder else {
            return nil
        }
        return entries[index]
    }

    /// Adds a mapping from elsewhere, for example from an earlier run.
    public mutating func add(_ placeholder: SafePastePlaceholder, value: String, now: Date = Date())
    {
        guard byTag[placeholder.tag] == nil, byValue[Bytes(value)] == nil else { return }
        counters[placeholder.label] = max(counters[placeholder.label] ?? 0, placeholder.number)
        append(
            Entry(
                placeholder: placeholder, value: value, lastUsed: now, gluedBefore: "",
                gluedAfter: ""))
    }

    mutating func note(hosts newHosts: some Sequence<String>) {
        for host in newHosts where hosts.count < Self.maximumHosts { hosts.insert(host) }
    }

    /// Forgets what was not used for `lifetime`, and the oldest entries beyond the limit.
    /// Numbers are not given out again, so an old answer cannot name a new secret.
    public mutating func expire(
        now: Date = Date(), lifetime: TimeInterval = defaultLifetime,
        limit: Int = maximumEntries
    ) {
        let kept = entries.filter { now.timeIntervalSince($0.lastUsed) <= lifetime }
        var remaining = kept
        if kept.count > limit {
            // Of those used at the same time, the ones added last stay.
            let latest = kept.indices.sorted { (kept[$0].lastUsed, $0) > (kept[$1].lastUsed, $1) }
            remaining = latest.prefix(limit).sorted().map { kept[$0] }
        }
        guard remaining.count != entries.count else { return }
        entries = remaining
        if entries.isEmpty { hosts = [] }
        reindex()
    }

    public mutating func removeAll() {
        entries = []
        hosts = []
        reindex()
    }

    private mutating func append(_ entry: Entry) {
        byValue[Bytes(entry.value)] = entries.count
        byTag[entry.placeholder.tag] = entries.count
        entries.append(entry)
        addNeedles(for: entry)
    }

    private mutating func addNeedles(for entry: Entry) {
        let value = Array(entry.value.utf8)
        guard Self.isDistinct(value) else { return }
        var forms = [value]
        if value.count <= Self.maximumEncodedLength {
            forms += SafePasteEncodings.forms(of: entry.value)
        }
        for form in forms where form.count >= Self.needlePrefix {
            let key = form.prefix(Self.needlePrefix).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            needles[key, default: []].append(
                Needle(bytes: form, label: entry.placeholder.label))
        }
    }

    /// Whether finding the value elsewhere in a text means something. A password that is a plain
    /// word is only replaced where it is used as one.
    private static func isDistinct(_ value: [UInt8]) -> Bool {
        value.count >= 12
            || value.count >= needlePrefix
                && !value.allSatisfy { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) }
    }

    private mutating func reindex() {
        byValue = [:]
        byTag = [:]
        needles = [:]
        for (index, entry) in entries.enumerated() {
            byValue[Bytes(entry.value)] = index
            byTag[entry.placeholder.tag] = index
            addNeedles(for: entry)
        }
    }
}

extension String {
    fileprivate mutating func addScalar(_ scalar: Unicode.Scalar) {
        if !unicodeScalars.contains(scalar) { unicodeScalars.append(scalar) }
    }
}
