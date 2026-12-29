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
        case placeholder(String)
    }

    /// - Parameter trustsHosts: false for a text the user did not write, such as an answer: a host
    ///   named in it must not become one that may receive a secret.
    public func protect(
        _ original: String, vault: inout SafePasteVault, now: Date = Date(),
        trustsHosts: Bool = true
    ) -> Protection {
        var text = original
        text.makeContiguousUTF8()
        var pieces = Self.pieces(of: text, vault: vault)
        var isSettled = false
        for _ in 0..<Self.maximumRounds {
            let next = replacing(in: pieces, of: text, vault: &vault, now: now)
            guard let next else {
                isSettled = true
                break
            }
            pieces = next
        }
        let blocked = Protection(text: "", placeholders: [], isBlocked: true)
        guard isSettled else { return blocked }

        let result = Self.joined(pieces)
        let occurrences = SafePastePlaceholder.occurrences(in: result) {
            vault.entry(for: $0) != nil
        }
        var issued: [SafePastePlaceholder] = []
        for occurrence in occurrences where vault.entry(for: occurrence.placeholder) != nil {
            issued.append(occurrence.placeholder)
            vault.note(glueOf: occurrence)
        }
        guard !issued.isEmpty else {
            return .init(text: original, placeholders: [], isBlocked: false)
        }
        if trustsHosts {
            vault.note(hosts: SafePasteLinks.hosts(in: result))
            // As the engine reads them: a value may reach over the host of its address.
            vault.note(hosts: SafePasteLinks.addresses(in: result).map(\.host))
        }
        // The way back is checked before anything leaves. A host that is not trusted would keep the
        // values out of its links there, which says nothing about the text.
        let back = restore(result, vault: vault, checksLinks: trustsHosts).text
        let expected = restore(text, vault: vault, checksLinks: trustsHosts).text
        guard back.utf8.elementsEqual(expected.utf8)
        else { return blocked }
        return .init(text: result, placeholders: issued, isBlocked: false)
    }

    /// The text, with the placeholders it already holds set apart.
    private static func pieces(of text: String, vault: SafePasteVault) -> [Piece] {
        guard !vault.isEmpty else { return [.text(Array(text.utf8))] }
        var pieces: [Piece] = []
        var cursor = text.startIndex
        let known = SafePastePlaceholder.occurrences(in: text) { vault.entry(for: $0) != nil }
        for occurrence in known where vault.entry(for: occurrence.placeholder) != nil {
            pieces.append(.text(Array(text.utf8[cursor..<occurrence.range.lowerBound])))
            pieces.append(.placeholder(String(text[occurrence.range])))
            cursor = occurrence.range.upperBound
        }
        pieces.append(.text(Array(text.utf8[cursor...])))
        return pieces
    }

    /// One reading of the text; nil when it holds nothing to replace any more.
    private func replacing(
        in pieces: [Piece], of original: String, vault: inout SafePasteVault, now: Date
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
        // A known value inside a longer finding belongs to that; the rest is added.
        let known = vault.knownValues(in: bytes).filter { candidate in
            !findings.contains { $0.range.overlaps(candidate.range) }
        }
        findings = (findings + known).sorted { $0.range.lowerBound < $1.range.lowerBound }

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
                    avoiding: original, now: now)
                result.append(.placeholder(placeholder.text))
                cursor = range.upperBound
                changed = true
            }
            result.append(.text(Array(bytes[cursor..<end])))
            offset = end
        }
        return changed ? result : nil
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
                case .placeholder(let text): result += Array(text.utf8)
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
            let isRefused = addresses.contains {
                $0.range.overlaps(occurrence.range)
                    && !SafePasteLinks.mayReceive(
                        occurrence.placeholder.label, host: $0.host, knownHosts: vault.hosts)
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
