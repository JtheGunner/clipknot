import Foundation

/// Replaces the secrets of a text by placeholders and puts them back. Pure: the caller keeps the
/// vault. Text around a secret is never touched, so restoring a protected text gives the same
/// bytes again.
public struct SafePasteEngine: Sendable {
    public struct Protection: Sendable, Equatable {
        /// What may leave; empty when `isBlocked`.
        public let text: String
        /// One per replaced place, in order.
        public let placeholders: [SafePastePlaceholder]
        /// The text could not be made safe, or not in a way that can be undone. Nothing leaves.
        public let isBlocked: Bool
    }

    public struct Restoration: Sendable, Equatable {
        public let text: String
        public let restored: Int
        /// Text that looks like a placeholder but names no secret, or has something glued to it.
        public let unresolved: [String]
        /// Placeholders in a link to a host the user never named next to a secret.
        public let withheld: [String]
    }

    private static let maximumRounds = 8
    /// Stands for a replaced value while the text is read again. The detector takes it for the
    /// placeholder it is.
    private static let standIn = Array("<CK>".utf8)

    private let scanner: SafePasteScanner
    private let extraFindings: (@Sendable (String) -> [SafePasteFinding])?

    /// - Parameter extraFindings: finds what only this user or organisation keeps secret.
    public init(
        detector: SecretDetector = SecretDetector(),
        extraFindings: (@Sendable (String) -> [SafePasteFinding])? = nil
    ) {
        scanner = SafePasteScanner(detector: detector)
        self.extraFindings = extraFindings
    }

    private func scan(_ text: String) -> [SafePasteFinding] {
        let findings = scanner.findings(in: text)
        guard let extra = extraFindings?(text), !extra.isEmpty else { return findings }
        return SafePasteScanner.united(extra + findings, in: text)
    }

    // MARK: - Protect

    private enum Piece {
        case text([UInt8])
        /// `isNew` when this call put it in place of a value.
        case placeholder(String, isNew: Bool)
    }

    /// - Parameter trustsHosts: false for a text the user did not write, such as an answer: a host
    ///   named in it must not become one that may receive a secret.
    public func protect(
        _ original: String, vault: inout SafePasteVault, now: Date = Date(),
        trustsHosts: Bool = true
    ) -> Protection {
        let before = vault
        guard let result = attempt(original, vault: &vault, now: now, trustsHosts: trustsHosts)
        else {
            vault = before
            return Protection(text: "", placeholders: [], isBlocked: true)
        }
        return result
    }

    /// Nil when the text cannot be made safe, or could not be put back.
    private func attempt(
        _ original: String, vault: inout SafePasteVault, now: Date, trustsHosts: Bool
    ) -> Protection? {
        var text = original
        text.makeContiguousUTF8()
        var pieces = Self.pieces(of: text, vault: vault)
        let tags = SafePastePlaceholder.possibleTags(in: text)
        var isSettled = false
        for _ in 0..<Self.maximumRounds {
            guard let next = replacing(in: pieces, avoiding: tags, vault: &vault, now: now) else {
                isSettled = true
                break
            }
            pieces = next
        }
        guard isSettled else { return nil }

        let result = Self.joined(pieces)
        let read = SafePastePlaceholder.occurrences(in: result) { vault.entry(for: $0) != nil }
            .filter { vault.entry(for: $0.placeholder) != nil }
        // Every placeholder has to be read back exactly where it was put, or the text that leaves
        // is not the one that was checked.
        let placed = Self.places(of: pieces)
        guard read.map(\.bytes) == placed.map(\.range) else { return nil }
        guard !placed.isEmpty else {
            return .init(text: original, placeholders: [], isBlocked: false)
        }
        // More than the vault keeps could not be put back.
        guard Set(read.map(\.placeholder)).count <= SafePasteVault.maximumEntries else {
            return nil
        }
        for occurrence in read { vault.note(glueOf: occurrence) }
        if trustsHosts { Self.noteHosts(in: result, places: placed, vault: &vault) }
        // The way back is checked before anything leaves. A host that is not trusted would keep the
        // values out of its links there, which says nothing about the text.
        let back = restore(result, vault: vault, checksLinks: trustsHosts).text
        let expected = restore(text, vault: vault, checksLinks: trustsHosts).text
        guard back.utf8.elementsEqual(expected.utf8) else { return nil }
        return .init(text: result, placeholders: read.map(\.placeholder), isBlocked: false)
    }

    private struct Place {
        let range: Range<Int>
        let isNew: Bool
    }

    private static func places(of pieces: [Piece]) -> [Place] {
        var offset = 0
        var result: [Place] = []
        for piece in pieces {
            switch piece {
            case .text(let part): offset += part.count
            case .placeholder(let text, let isNew):
                result.append(.init(range: offset..<offset + text.utf8.count, isNew: isNew))
                offset += text.utf8.count
            }
        }
        return result
    }

    /// How long a line may be for an address in it to belong to the secret in it.
    private static let maximumLine = 1_000

    /// Notes the hosts the user sends a secret to: the address that holds the value, or one on the
    /// same line, as in a call with a header. An address that already held a placeholder is an
    /// answer's, and quoting it must not vouch for it.
    private static func noteHosts(
        in text: String, places: [Place], vault: inout SafePasteVault
    ) {
        guard places.contains(where: \.isNew) else { return }
        let bytes = Array(text.utf8)
        var next = 0
        for address in SafePasteLinks.addresses(in: text) {
            while next < places.count, places[next].range.upperBound <= address.range.lowerBound {
                next += 1
            }
            let inside = places[next...].prefix {
                $0.range.lowerBound < address.range.upperBound
            }
            if !inside.isEmpty {
                if inside.allSatisfy(\.isNew) { vault.note(hosts: [address.host]) }
                continue
            }
            guard !address.isBareHost else { continue }
            let isNear = [next > 0 ? places[next - 1] : nil, next < places.count ? places[next] : nil]
                .contains { place in
                    guard let place, place.isNew else { return false }
                    let gap =
                        place.range.upperBound <= address.range.lowerBound
                        ? place.range.upperBound..<address.range.lowerBound
                        : min(address.range.upperBound, place.range.lowerBound)..<place.range
                            .lowerBound
                    return gap.count <= maximumLine
                        && !bytes[gap].contains { $0 == 0x0A || $0 == 0x0D }
                }
            if isNear { vault.note(hosts: [address.host]) }
        }
    }

    /// The text, with the placeholders it already holds set apart.
    private static func pieces(of text: String, vault: SafePasteVault) -> [Piece] {
        guard !vault.isEmpty else { return [.text(Array(text.utf8))] }
        var pieces: [Piece] = []
        var cursor = text.startIndex
        let known = SafePastePlaceholder.occurrences(in: text) { vault.entry(for: $0) != nil }
        for occurrence in known where vault.entry(for: occurrence.placeholder) != nil {
            pieces.append(.text(Array(text.utf8[cursor..<occurrence.range.lowerBound])))
            pieces.append(.placeholder(String(text[occurrence.range]), isNew: false))
            cursor = occurrence.range.upperBound
        }
        pieces.append(.text(Array(text.utf8[cursor...])))
        return pieces
    }

    /// One reading of the text; nil when it holds nothing to replace any more.
    private func replacing(
        in pieces: [Piece], avoiding tags: Set<UInt64>, vault: inout SafePasteVault, now: Date
    ) -> [Piece]? {
        let bytes = pieces.reduce(into: [UInt8]()) { result, piece in
            switch piece {
            case .text(let part): result += part
            case .placeholder: result += Self.standIn
            }
        }
        let text = String(decoding: bytes, as: UTF8.self)
        var findings = scan(text).map { finding in
            (
                range: text.utf8.distance(
                    from: text.startIndex, to: finding.range.lowerBound)..<text.utf8.distance(
                        from: text.startIndex, to: finding.range.upperBound),
                label: finding.label
            )
        }
        // A known value is replaced as a whole, also where a rule sees only a part of it.
        findings = Self.united(findings + vault.knownValues(in: bytes).map { ($0.range, $0.label) })

        var result: [Piece] = []
        var changed = false
        var offset = 0
        var index = 0
        for piece in pieces {
            guard case .text(let part) = piece else {
                result.append(piece)
                offset += Self.standIn.count
                continue
            }
            let end = offset + part.count
            var cursor = offset
            while index < findings.count, findings[index].range.upperBound <= offset { index += 1 }
            var next = index
            while next < findings.count, findings[next].range.lowerBound < end {
                let range = findings[next].range.clamped(to: offset..<end)
                next += 1
                let value = bytes[range]
                guard Self.isWorthReplacing(value, all: range == findings[next - 1].range) else {
                    continue
                }
                result.append(.text(Array(bytes[cursor..<range.lowerBound])))
                let placeholder = vault.placeholder(
                    for: String(decoding: value, as: UTF8.self), label: findings[next - 1].label,
                    avoiding: tags, now: now)
                result.append(.placeholder(placeholder.text, isNew: true))
                cursor = range.upperBound
                changed = true
            }
            result.append(.text(Array(bytes[cursor..<end])))
            offset = end
        }
        return changed ? result : nil
    }

    private typealias ByteFinding = (range: Range<Int>, label: String)

    /// Findings that overlap become one, under the label of one that covers it all.
    private static func united(_ findings: [ByteFinding]) -> [ByteFinding] {
        var result: [ByteFinding] = []
        for finding in findings.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard let last = result.last, finding.range.lowerBound < last.range.upperBound else {
                result.append(finding)
                continue
            }
            let union =
                last.range.lowerBound..<max(last.range.upperBound, finding.range.upperBound)
            let label =
                last.range == union ? last.label : finding.range == union ? finding.label : "SECRET"
            result[result.count - 1] = (union, label)
        }
        return result
    }

    /// What is left of a finding next to a placeholder counts when it holds a letter or digit.
    private static func isWorthReplacing(_ value: ArraySlice<UInt8>, all: Bool) -> Bool {
        !value.isEmpty
            && (all
                || value.contains {
                    (0x30...0x39).contains($0) || (0x61...0x7A).contains($0 | 0x20) || $0 >= 0x80
                })
    }

    private static func joined(_ pieces: [Piece]) -> String {
        String(
            decoding: pieces.reduce(into: [UInt8]()) { result, piece in
                switch piece {
                case .text(let part): result += part
                case .placeholder(let text, _): result += Array(text.utf8)
                }
            }, as: UTF8.self)
    }

    // MARK: - Restore

    /// Puts the values back. A placeholder that is not exactly one of the vault stays as it is:
    /// a missing value can be seen, a wrong one cannot.
    ///
    /// - Parameter checksLinks: whether a link to an unknown host is refused.
    public func restore(_ text: String, vault: SafePasteVault, checksLinks: Bool = true)
        -> Restoration
    {
        guard !vault.isEmpty else {
            return .init(text: text, restored: 0, unresolved: [], withheld: [])
        }
        let occurrences = SafePastePlaceholder.occurrences(in: text) { vault.entry(for: $0) != nil }
        guard !occurrences.isEmpty else {
            return .init(text: text, restored: 0, unresolved: [], withheld: [])
        }
        let addresses = checksLinks ? SafePasteLinks.addresses(in: text) : []
        var firstAddress = 0
        let scalars = text.unicodeScalars
        var result = String.UnicodeScalarView()
        var cursor = text.startIndex
        var restored = 0
        var unresolved: [String] = []
        var withheld: [String] = []
        for occurrence in occurrences {
            guard let entry = vault.entry(for: occurrence.placeholder),
                Self.isWhole(occurrence, of: entry)
            else {
                unresolved.append(String(text[occurrence.range]))
                continue
            }
            while firstAddress < addresses.count,
                addresses[firstAddress].range.upperBound <= occurrence.bytes.lowerBound
            {
                firstAddress += 1
            }
            let isRefused = addresses[firstAddress...]
                .prefix { $0.range.lowerBound < occurrence.bytes.upperBound }
                .contains {
                    !SafePasteLinks.mayReceive(
                        occurrence.placeholder.label, at: occurrence.bytes.lowerBound, in: $0,
                        knownHosts: vault.hosts)
                }
            if isRefused {
                withheld.append(String(text[occurrence.range]))
                continue
            }
            result.append(contentsOf: scalars[cursor..<occurrence.range.lowerBound])
            result.append(contentsOf: entry.value.unicodeScalars)
            cursor = occurrence.range.upperBound
            restored += 1
        }
        result.append(contentsOf: scalars[cursor...])
        return .init(
            text: String(result), restored: restored, unresolved: unresolved, withheld: withheld)
    }

    private static func isWhole(
        _ occurrence: SafePastePlaceholder.Occurrence, of entry: SafePasteVault.Entry
    ) -> Bool {
        (occurrence.gluedBefore.map(entry.gluedBefore.unicodeScalars.contains) ?? true)
            && (occurrence.gluedAfter.map(entry.gluedAfter.unicodeScalars.contains) ?? true)
    }
}
