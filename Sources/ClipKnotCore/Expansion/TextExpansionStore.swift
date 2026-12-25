import Foundation

/// The element an abbreviation belongs to.
public enum ExpansionOwner: Hashable, Sendable {
    case snippet(Int64)
    case template(Int64)
}

public struct TextExpansion: Sendable, Equatable {
    public let abbreviation: String
    public let owner: ExpansionOwner
}

/// The abbreviation that stands in the way of another one, and who holds it.
public struct AbbreviationConflict: Sendable, Equatable {
    public let abbreviation: String
    public let owner: ExpansionOwner
    /// The first line of the snippet or the name of the template.
    public let ownerTitle: String

    public init(abbreviation: String, owner: ExpansionOwner, ownerTitle: String) {
        self.abbreviation = abbreviation
        self.owner = owner
        self.ownerTitle = ownerTitle
    }
}

public enum TextExpansionOutcome: Sendable, Equatable {
    case saved
    case removed
    case invalid(AbbreviationError)
    case conflict(AbbreviationConflict)
    /// The snippet or template does not exist.
    case ownerNotFound
}

/// What an abbreviation expands into.
public enum ExpansionContent: Sendable, Equatable {
    /// The representative text of a snippet.
    case snippet(text: String)
    case template(name: String, body: String)
}

/// The abbreviations of snippets and templates, one shared namespace.
public struct TextExpansionStore: Sendable {
    private let database: Database

    public init(database: Database) {
        self.database = database
    }

    /// Runs `observer`, on the writing thread, after every committed change of an abbreviation:
    /// by any instance on the same database, also when its snippet or template is deleted.
    public func observe(_ observer: @escaping @Sendable () -> Void) {
        database.observeChanges(of: "text_expansions", observer)
    }

    public func all() throws -> [TextExpansion] {
        try database.read { try Self.all($0) }
    }

    public func abbreviations() throws -> [ExpansionOwner: String] {
        Dictionary(
            try all().map { ($0.owner, $0.abbreviation) }, uniquingKeysWith: { first, _ in first })
    }

    public func abbreviation(for owner: ExpansionOwner) throws -> String? {
        try all().first { $0.owner == owner }?.abbreviation
    }

    /// The abbreviation of another element that `text` would collide with.
    public func conflict(
        for text: String, ignoring owner: ExpansionOwner?
    ) throws -> AbbreviationConflict? {
        try database.read {
            try Self.conflict($0, for: Abbreviation.normalised(text), ignoring: owner)
        }
    }

    /// Gives the element this abbreviation, replacing the one it had; blank text removes it.
    @discardableResult
    public func set(_ text: String, for owner: ExpansionOwner) throws -> TextExpansionOutcome {
        let abbreviation = Abbreviation.normalised(text)
        if !abbreviation.isEmpty, let problem = Abbreviation.problem(in: abbreviation) {
            return .invalid(problem)
        }
        let (column, id) = Self.column(of: owner)
        return try database.write { connection in
            guard try Self.title(connection, of: owner) != nil else { return .ownerNotFound }
            if abbreviation.isEmpty {
                try connection.execute(
                    "DELETE FROM text_expansions WHERE \(column) = ?", [.int(id)])
                return .removed
            }
            if let conflict = try Self.conflict(connection, for: abbreviation, ignoring: owner) {
                return .conflict(conflict)
            }
            try connection.execute("DELETE FROM text_expansions WHERE \(column) = ?", [.int(id)])
            try connection.execute(
                "INSERT INTO text_expansions (abbreviation, \(column)) VALUES (?, ?)",
                [.text(abbreviation), .int(id)])
            return .saved
        }
    }

    /// What `abbreviation` expands into now; nil when nothing holds it any more.
    public func content(for abbreviation: String) throws -> ExpansionContent? {
        try database.read { connection in
            try connection.query(
                """
                SELECT s.text, t.name, t.body FROM text_expansions e
                LEFT JOIN snippets s ON s.id = e.snippet_id
                LEFT JOIN templates t ON t.id = e.template_id
                WHERE e.abbreviation = ?
                """, [.text(abbreviation)]
            ) { row -> ExpansionContent in
                if let text = row.optionalText(0) { return .snippet(text: text) }
                return .template(name: row.text(1), body: row.text(2))
            }.first
        }
    }

    private static func all(_ connection: Connection) throws -> [TextExpansion] {
        try connection.query(
            "SELECT abbreviation, snippet_id, template_id FROM text_expansions ORDER BY id"
        ) { row in
            TextExpansion(
                abbreviation: row.text(0),
                owner: row.isNull(1) ? .template(row.int(2)) : .snippet(row.int(1)))
        }
    }

    private static func conflict(
        _ connection: Connection, for abbreviation: String, ignoring owner: ExpansionOwner?
    ) throws -> AbbreviationConflict? {
        let colliding = try all(connection).first {
            $0.owner != owner && Abbreviation.conflict($0.abbreviation, abbreviation)
        }
        guard let colliding else { return nil }
        return AbbreviationConflict(
            abbreviation: colliding.abbreviation, owner: colliding.owner,
            ownerTitle: try title(connection, of: colliding.owner) ?? "")
    }

    private static func title(
        _ connection: Connection, of owner: ExpansionOwner
    ) throws -> String? {
        switch owner {
        case .snippet(let id):
            try connection.query("SELECT text FROM snippets WHERE id = ?", [.int(id)]) {
                PaletteRow.title(of: $0.text(0))
            }.first
        case .template(let id):
            try connection.query("SELECT name FROM templates WHERE id = ?", [.int(id)]) {
                $0.text(0)
            }.first
        }
    }

    private static func column(of owner: ExpansionOwner) -> (name: String, id: Int64) {
        switch owner {
        case .snippet(let id): ("snippet_id", id)
        case .template(let id): ("template_id", id)
        }
    }
}
