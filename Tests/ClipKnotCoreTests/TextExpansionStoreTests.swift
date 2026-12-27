import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct TextExpansionStoreTests {
    private struct Fixture {
        let temp: TemporaryDatabase
        let database: Database
        let expansions: TextExpansionStore
        let snippets: SnippetStore
        let templates: TemplateStore

        init() throws {
            temp = try TemporaryDatabase()
            database = try temp.open()
            expansions = TextExpansionStore(database: database)
            snippets = SnippetStore(database: database)
            templates = TemplateStore(database: database)
        }

        func snippet(_ text: String) throws -> Int64 {
            guard
                case .inserted(let id) = try snippets.add(
                    text: text, language: .shell, origin: .manual, appName: nil)
            else { throw TemplateError.notFound }
            return id
        }

        func template(_ name: String, body: String = "body") throws -> Int64 {
            try templates.add(name: name, body: body).id
        }
    }

    @Test(arguments: [
        ("a", AbbreviationError.tooShort),
        (String(repeating: "a", count: 33), .tooLong),
        ("a b", .containsWhitespace),
        ("a\tb", .containsWhitespace),
        ("a\u{1}b", .containsControlCharacter),
    ])
    func invalidAbbreviationsAreRejected(text: String, error: AbbreviationError) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.template("A")

        #expect(try fixture.expansions.set(text, for: .template(id)) == .invalid(error))
        #expect(try fixture.expansions.all().isEmpty)
    }

    @Test func twoAndThirtyTwoCharactersArePermittedWithPunctuation() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try fixture.template("A")
        let second = try fixture.template("B")

        #expect(try fixture.expansions.set(";x", for: .template(first)) == .saved)
        #expect(
            try fixture.expansions.set(String(repeating: "b", count: 32), for: .template(second))
                == .saved)
    }

    @Test func surroundingWhitespaceIsTrimmedAndTheTextStoredComposed() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.template("A")

        _ = try fixture.expansions.set(" ;gru\u{0308} \n", for: .template(id))

        let stored = try #require(try fixture.expansions.abbreviation(for: .template(id)))
        #expect(Array(stored.unicodeScalars) == Array(";gr\u{00FC}".unicodeScalars))
    }

    @Test(arguments: [";gk", ";gkx", "x;gk", ";g"])
    func equalAndContainedAbbreviationsConflictAcrossTheSharedNamespace(second: String) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let snippet = try fixture.snippet("docker ps")
        let template = try fixture.template("Gruss")
        _ = try fixture.expansions.set(";gk", for: .snippet(snippet))

        let outcome = try fixture.expansions.set(second, for: .template(template))

        #expect(
            outcome
                == .conflict(
                    AbbreviationConflict(
                        abbreviation: ";gk", owner: .snippet(snippet), ownerTitle: "docker ps")))
        #expect(try fixture.expansions.abbreviation(for: .template(template)) == nil)
    }

    @Test func theConflictNamesATemplate() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let template = try fixture.template("Gruss")
        let snippet = try fixture.snippet("docker ps")
        _ = try fixture.expansions.set(";gruss", for: .template(template))

        let conflict = try fixture.expansions.conflict(for: ";gruss", ignoring: .snippet(snippet))

        #expect(conflict?.ownerTitle == "Gruss")
        #expect(conflict?.owner == .template(template))
    }

    @Test func differentCaseDoesNotConflict() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try fixture.template("A")
        let second = try fixture.template("B")
        _ = try fixture.expansions.set(";gk", for: .template(first))

        #expect(try fixture.expansions.set(";GK", for: .template(second)) == .saved)
    }

    @Test func anOwnerCanReplaceItsOwnAbbreviation() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.template("A")
        _ = try fixture.expansions.set(";gk", for: .template(id))

        #expect(try fixture.expansions.set(";gkx", for: .template(id)) == .saved)
        #expect(try fixture.expansions.all().map(\.abbreviation) == [";gkx"])
    }

    @Test func anEmptyTextRemovesTheAbbreviation() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.template("A")
        _ = try fixture.expansions.set(";gk", for: .template(id))

        #expect(try fixture.expansions.set("  ", for: .template(id)) == .removed)
        #expect(try fixture.expansions.all().isEmpty)
    }

    @Test func aMissingOwnerIsReported() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }

        #expect(try fixture.expansions.set(";gk", for: .snippet(99)) == .ownerNotFound)
    }

    @Test func deletingTheElementFreesItsAbbreviation() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let snippet = try fixture.snippet("docker ps")
        let template = try fixture.template("A")
        _ = try fixture.expansions.set(";dp", for: .snippet(snippet))
        _ = try fixture.expansions.set(";tp", for: .template(template))

        _ = try fixture.snippets.delete(id: snippet)
        try fixture.templates.delete(id: template)

        #expect(try fixture.expansions.all().isEmpty)
    }

    @Test func aSnippetExpandsToItsRepresentativeText() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.snippet("ls -la /a/")
        let newer = try fixture.snippets.add(
            text: "ls -la /b/", language: .shell, origin: .manual, appName: nil,
            at: Date(timeIntervalSinceNow: 60))
        #expect(newer == .bumped(id))
        _ = try fixture.expansions.set(";kl", for: .snippet(id))

        #expect(try fixture.expansions.content(for: ";kl") == .snippet(text: "ls -la /b/"))
    }

    @Test func aTemplateExpandsToItsNameAndBody() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.template("Gruss", body: "Hallo {{name}}")
        _ = try fixture.expansions.set(";hi", for: .template(id))

        #expect(
            try fixture.expansions.content(for: ";hi")
                == .template(name: "Gruss", body: "Hallo {{name}}"))
        #expect(try fixture.expansions.content(for: ";nope") == nil)
    }

    @Test func theTableAllowsExactlyOneOwner() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let snippet = try fixture.snippet("docker ps")
        let template = try fixture.template("A")

        for values: [SQLValue] in [
            [.text(";a1"), .null, .null],
            [.text(";a2"), .int(snippet), .int(template)],
        ] {
            #expect(throws: DatabaseError.self) {
                try fixture.database.write {
                    try $0.execute(
                        """
                        INSERT INTO text_expansions (abbreviation, snippet_id, template_id)
                        VALUES (?, ?, ?)
                        """, values)
                }
            }
        }
    }

    private final class Counter: @unchecked Sendable {
        var value = 0
    }

    @Test func everyChangeOfAnAbbreviationIsReported() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let snippet = try fixture.snippet("docker ps")
        let template = try fixture.template("A")
        let changes = Counter()
        // Another instance on the same database, as the areas and the import use their own.
        TextExpansionStore(database: fixture.database).observe { changes.value += 1 }

        try fixture.expansions.set(";dp", for: .snippet(snippet))
        #expect(changes.value == 1)
        try fixture.expansions.set(";dq", for: .snippet(snippet))
        #expect(changes.value == 2)
        try fixture.expansions.set(";aa", for: .template(template))
        #expect(changes.value == 3)
        try fixture.expansions.set("", for: .template(template))
        #expect(changes.value == 4)
        _ = try fixture.snippets.delete(id: snippet)
        #expect(changes.value == 5)
    }

    @Test func deletingATemplateReportsItsAbbreviation() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let template = try fixture.template("A")
        try fixture.expansions.set(";aa", for: .template(template))
        let changes = Counter()
        fixture.expansions.observe { changes.value += 1 }

        try fixture.templates.delete(id: template)

        #expect(changes.value == 1)
    }

    @Test func nothingIsReportedWithoutAChangedAbbreviation() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let template = try fixture.template("A")
        try fixture.expansions.set(";aa", for: .template(template))
        let changes = Counter()
        fixture.expansions.observe { changes.value += 1 }

        _ = try fixture.template("B")
        _ = try fixture.expansions.set(";aa", for: .template(try fixture.template("C")))
        #expect(throws: TemplateError.self) {
            try fixture.database.write { connection in
                try connection.execute("DELETE FROM text_expansions")
                throw TemplateError.notFound
            }
        }

        #expect(changes.value == 0)
    }

    @Test func migrationTwentyFourAddsTheTableToAnExistingDatabase() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open(migrated: false)
        try Migrator(migrations: Schema.migrations.filter { $0.version < 24 }).migrate(database)
        let template = try TemplateStore(database: database).add(name: "A", body: "eins")

        try Schema.migrator.migrate(database)

        let store = TextExpansionStore(database: database)
        #expect(try store.set(";aa", for: .template(template.id)) == .saved)
        #expect(Schema.latestVersion == 24)
    }
}
