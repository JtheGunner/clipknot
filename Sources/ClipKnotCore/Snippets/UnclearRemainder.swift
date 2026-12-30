import Foundation

/// A place in a stored snippet that may be the rest of a value or ordinary text, so only the user can
/// tell whether to remove it. It can hold a part of a password: never log it.
public struct UnclearRemainder: Sendable, Equatable, Identifiable {
    /// Where in the snippet the place is.
    public enum Field: Sendable, Hashable {
        case variant(Int64)
        case comment
        case topic
    }

    /// The position in the list the place came with.
    public let id: Int
    public let snippetID: Int64
    /// The text the snippet is shown with.
    public let snippetText: String
    public let variantCount: Int
    public let field: Field
    /// The text of the field as it was checked. The place is only removed while it is still stored.
    public let checkedText: String
    /// The place in `checkedText`.
    public let range: Range<String.Index>

    public var removedText: String { String(checkedText[range]) }

    /// The place with what stands around it on its line.
    public struct Excerpt: Sendable, Equatable {
        /// How many characters are shown on each side. The place itself is never cut.
        public static let maximumContext = 60

        public let before: String
        public let removed: String
        public let after: String
    }

    public var excerpt: Excerpt {
        let head = checkedText[..<range.lowerBound]
        let lineStart = head.lastIndex(where: \.isNewline).map(head.index(after:))
        let before = head[(lineStart ?? head.startIndex)...]
        let after = checkedText[range.upperBound...].prefix { !$0.isNewline }
        let maximum = Excerpt.maximumContext
        return Excerpt(
            before: before.count > maximum ? "…" + before.suffix(maximum) : String(before),
            removed: removedText,
            after: after.count > maximum ? after.prefix(maximum) + "…" : String(after))
    }
}

/// What became of the unclear places the user decided about, counted in places.
public struct UnclearRemainderReport: Sendable, Equatable {
    public let cleaned: Int
    /// Places the user kept, and those whose text changed after the check.
    public let open: Int
    /// Places that were left, because the cleaned text would equal a text of another snippet.
    public let needingReview: Int

    public init(cleaned: Int, open: Int, needingReview: Int) {
        self.cleaned = cleaned
        self.open = open
        self.needingReview = needingReview
    }
}

extension SnippetStore {
    /// The unclear places of all snippets, or of those in `snippetIDs`, ordered by snippet. Changes
    /// nothing.
    public func unclearRemainders(
        using anonymizer: SnippetAnonymizer, in snippetIDs: Set<Int64>? = nil
    ) throws -> [UnclearRemainder] {
        try database.read { connection in
            var found: [Int64: [UnclearPlaces]] = [:]
            func check(_ text: String, of snippetID: Int64, in field: UnclearRemainder.Field) {
                guard snippetIDs?.contains(snippetID) ?? true else { return }
                var text = text
                text.makeContiguousUTF8()
                let ranges = anonymizer.unclearRemainders(
                    in: text, ignoringPlaceholderCase: field == .topic)
                guard !ranges.isEmpty else { return }
                found[snippetID, default: []].append(
                    UnclearPlaces(field: field, text: text, ranges: ranges))
            }

            let variants = try connection.query(
                "SELECT id, snippet_id, text FROM snippet_variants ORDER BY id"
            ) { (id: $0.int(0), snippetID: $0.int(1), text: $0.text(2)) }
            for variant in variants {
                check(variant.text, of: variant.snippetID, in: .variant(variant.id))
            }
            let notes = try connection.query(
                """
                SELECT id, comment, topic_override FROM snippets
                WHERE comment IS NOT NULL OR topic_override IS NOT NULL
                """
            ) { (id: $0.int(0), comment: $0.optionalText(1), topic: $0.optionalText(2)) }
            for note in notes {
                if let comment = note.comment { check(comment, of: note.id, in: .comment) }
                if let topic = note.topic { check(topic, of: note.id, in: .topic) }
            }

            var places: [UnclearRemainder] = []
            for (snippetID, fields) in found.sorted(by: { $0.key < $1.key }) {
                let owner = try connection.query(
                    """
                    SELECT text, (SELECT count(*) FROM snippet_variants WHERE snippet_id = ?1)
                    FROM snippets WHERE id = ?1
                    """, [.int(snippetID)]
                ) { (text: $0.text(0), variantCount: Int($0.int(1))) }.first
                guard let owner else { continue }
                for field in fields {
                    for range in field.ranges {
                        places.append(
                            UnclearRemainder(
                                id: places.count, snippetID: snippetID, snippetText: owner.text,
                                variantCount: owner.variantCount, field: field.field,
                                checkedText: field.text, range: range))
                    }
                }
            }
            return places
        }
    }

    /// Removes the places in `chosen` and keeps the others, in one transaction. A place whose text
    /// is no longer the checked one is skipped and stays open. Like the cleaning of clear
    /// remainders, this merges variants of one snippet that become identical.
    ///
    /// - Parameter places: what `unclearRemainders` returned.
    public func resolveUnclearRemainders(
        _ places: [UnclearRemainder], cleaning chosen: Set<UnclearRemainder.ID>
    ) throws -> UnclearRemainderReport {
        try database.write { connection in
            var (cleaned, open, needingReview) = (0, 0, 0)
            var changedSnippets: Set<Int64> = []
            /// Where a variant went that was merged into another one.
            var merged: [Int64: Int64] = [:]
            for group in Self.grouped(places) {
                let ranges = group.places.filter { chosen.contains($0.id) }.map(\.range)
                open += group.places.count - ranges.count
                guard !ranges.isEmpty else { continue }
                var field = group.field
                if case .variant(var id) = field {
                    while let next = merged[id] { id = next }
                    field = .variant(id)
                }
                // Compared byte by byte: equal strings can differ in their bytes, and the places
                // are positions in the checked one.
                guard
                    let stored = try Self.storedText(
                        connection, of: field, in: group.snippetID),
                    stored.utf8.elementsEqual(group.text.utf8)
                else {
                    open += ranges.count
                    continue
                }
                let text = Self.removing(ranges, from: group.text)
                switch field {
                case .variant(let id):
                    guard
                        let rewritten = try Self.rewrite(
                            connection, variant: id, of: group.snippetID, to: text)
                    else {
                        needingReview += ranges.count
                        continue
                    }
                    if let gone = rewritten.merged { merged[gone] = rewritten.id }
                case .comment:
                    try connection.execute(
                        "UPDATE snippets SET comment = ? WHERE id = ?",
                        [SQLValue(Self.storedComment(text)), .int(group.snippetID)])
                case .topic:
                    try connection.execute(
                        "UPDATE snippets SET topic_override = ? WHERE id = ?",
                        [SQLValue(SnippetTopic.normalised(text)), .int(group.snippetID)])
                }
                cleaned += ranges.count
                changedSnippets.insert(group.snippetID)
            }
            for snippetID in changedSnippets.sorted() {
                try Self.refreshAggregates(connection, snippetID: snippetID)
                try Self.refreshShape(connection, snippetID: snippetID)
            }
            return UnclearRemainderReport(
                cleaned: cleaned, open: open, needingReview: needingReview)
        }
    }

    /// The unclear places of one field.
    private struct UnclearPlaces {
        let field: UnclearRemainder.Field
        let text: String
        let ranges: [Range<String.Index>]
    }

    /// The places of one field, which are removed together.
    private struct UnclearGroup {
        let snippetID: Int64
        let field: UnclearRemainder.Field
        let text: String
        var places: [UnclearRemainder]
    }

    /// `places` by field; those of one field follow each other.
    private static func grouped(_ places: [UnclearRemainder]) -> [UnclearGroup] {
        var groups: [UnclearGroup] = []
        for place in places {
            if let last = groups.last, last.snippetID == place.snippetID,
                last.field == place.field
            {
                groups[groups.count - 1].places.append(place)
            } else {
                groups.append(
                    UnclearGroup(
                        snippetID: place.snippetID, field: place.field, text: place.checkedText,
                        places: [place]))
            }
        }
        return groups
    }

    /// `ranges` are in order and do not overlap. The last is removed first, so the others stay valid.
    private static func removing(_ ranges: [Range<String.Index>], from text: String) -> String {
        var bytes = Array(text.utf8)
        for range in ranges.reversed() {
            let start = text.utf8.distance(from: text.startIndex, to: range.lowerBound)
            let count = text.utf8.distance(from: range.lowerBound, to: range.upperBound)
            bytes.removeSubrange(start..<start + count)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func storedText(
        _ connection: Connection, of field: UnclearRemainder.Field, in snippetID: Int64
    ) throws -> String? {
        let (sql, parameters): (String, [SQLValue]) =
            switch field {
            case .variant(let id):
                (
                    "SELECT text FROM snippet_variants WHERE id = ? AND snippet_id = ?",
                    [.int(id), .int(snippetID)]
                )
            case .comment: ("SELECT comment FROM snippets WHERE id = ?", [.int(snippetID)])
            case .topic: ("SELECT topic_override FROM snippets WHERE id = ?", [.int(snippetID)])
            }
        return try connection.query(sql, parameters) { $0.optionalText(0) }.first ?? nil
    }
}
