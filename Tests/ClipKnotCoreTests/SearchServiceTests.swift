import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct SearchServiceTests {
    private struct Fixture {
        let temp: TemporaryDatabase
        let store: ContentStore
        let search: SearchService
        let database: Database

        init() throws {
            temp = try TemporaryDatabase()
            database = try temp.open()
            store = ContentStore(database: database)
            search = SearchService(database: database)
        }
    }

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func substringInsideAnIdentifierIsFound() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.store.record(text: "func getUserData() -> User")
        _ = try fixture.store.record(text: "something unrelated")

        let hits = try fixture.search.search("serDa")

        #expect(hits.map(\.text) == ["func getUserData() -> User"])
    }

    @Test func searchIgnoresCase() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.store.record(text: "Hello World")

        #expect(try fixture.search.search("hello wor").count == 1)
    }

    @Test func allTermsMustMatch() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.store.record(text: "docker compose up")
        _ = try fixture.store.record(text: "docker build")

        let hits = try fixture.search.search("docker compose")

        #expect(hits.map(\.text) == ["docker compose up"])
    }

    @Test func shortTermsFallBackToSubstringMatch() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.store.record(text: "ls -la /tmp")
        _ = try fixture.store.record(text: "cd /var")

        #expect(try fixture.search.search("ls").map(\.text) == ["ls -la /tmp"])
        #expect(try fixture.search.search("ls tmp").map(\.text) == ["ls -la /tmp"])
    }

    @Test func queryOperatorsStayLiteral() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.store.record(text: "a OR b NOT c \"quoted\" (x*)")

        #expect(try fixture.search.search("\"quoted\"").count == 1)
        #expect(try fixture.search.search("OR b NOT").count == 1)
        #expect(try fixture.search.search("x*)").count == 1)
        #expect(try fixture.search.search("\"").count == 1)
    }

    @Test func emptyQueryReturnsNewestFirst() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.store.record(text: "old", copiedAt: base)
        _ = try fixture.store.record(text: "new", copiedAt: base.addingTimeInterval(100))

        #expect(try fixture.search.search("").map(\.text) == ["new", "old"])
    }

    @Test func betterMatchesRankFirst() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let filler = String(repeating: "lorem ipsum dolor sit amet ", count: 20)
        _ = try fixture.store.record(text: filler + "needle " + filler, copiedAt: base)
        _ = try fixture.store.record(text: "needle", copiedAt: base)

        #expect(try fixture.search.search("needle").first?.text == "needle")
    }

    @Test func filtersByAppAndTimeAndKind() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let safari = CopyContext(appBundleID: "com.apple.Safari", appName: "Safari")
        let xcode = CopyContext(appBundleID: "com.apple.dt.Xcode", appName: "Xcode")
        _ = try fixture.store.record(text: "alpha one", copiedAt: base, context: safari)
        _ = try fixture.store.record(
            text: "alpha two", copiedAt: base.addingTimeInterval(1000), context: xcode)

        let bySafari = try fixture.search.search(
            "alpha", filter: SearchFilter(appBundleID: "com.apple.Safari"))
        let late = try fixture.search.search(
            "alpha", filter: SearchFilter(copiedAfter: base.addingTimeInterval(500)))
        let early = try fixture.search.search(
            "alpha", filter: SearchFilter(copiedBefore: base.addingTimeInterval(500)))
        let combined = try fixture.search.search(
            "alpha",
            filter: SearchFilter(
                appBundleID: "com.apple.Safari", copiedAfter: base.addingTimeInterval(500)))
        let wrongKind = try fixture.search.search("alpha", filter: SearchFilter(kind: "url"))

        #expect(bySafari.map(\.text) == ["alpha one"])
        #expect(late.map(\.text) == ["alpha two"])
        #expect(early.map(\.text) == ["alpha one"])
        #expect(combined.isEmpty)
        #expect(wrongKind.isEmpty)
    }

    @Test func filtersBySession() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let recorded = try fixture.store.record(text: "in a session", copiedAt: base)
        _ = try fixture.store.record(text: "outside a session", copiedAt: base)
        try fixture.database.write {
            try $0.execute("INSERT INTO sessions (id, started_at, ended_at) VALUES (7, 0, 0)")
            try $0.execute(
                "UPDATE copy_events SET session_id = 7 WHERE id = ?", [.int(recorded.eventID)])
        }

        let hits = try fixture.search.search("session", filter: SearchFilter(sessionID: 7))

        #expect(hits.map(\.text) == ["in a session"])
    }

    @Test func hitCarriesOccurrencesAndLatestContext() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.store.record(
            text: "repeated", copiedAt: base, context: CopyContext(appName: "Old"))
        _ = try fixture.store.record(
            text: "repeated", copiedAt: base.addingTimeInterval(60),
            context: CopyContext(appName: "Safari", windowTitle: "Docs", url: "https://a.example"))

        let hit = try #require(try fixture.search.search("repeated").first)

        #expect(hit.occurrenceCount == 2)
        #expect(hit.lastAppName == "Safari")
        #expect(hit.lastWindowTitle == "Docs")
        #expect(hit.lastURL == "https://a.example")
        #expect(hit.lastCopiedAt == base.addingTimeInterval(60))
    }

    @Test(arguments: ["", "deploy", "de"])
    func filtersByEntityKindAndValue(query: String) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let hit = try fixture.store.record(text: "deploy hit")
        let otherKind = try fixture.store.record(text: "deploy other kind")
        let otherValue = try fixture.store.record(text: "deploy other value")
        _ = try fixture.store.record(text: "deploy without entity")
        let deleted = try fixture.store.record(text: "deploy deleted")
        try fixture.database.write { connection in
            for (contentID, kind, value) in [
                (hit.contentID, "ticket", "OPS-1"), (otherKind.contentID, "repo", "OPS-1"),
                (otherValue.contentID, "ticket", "OPS-2"), (deleted.contentID, "ticket", "OPS-1"),
            ] {
                try connection.execute(
                    "INSERT INTO entities (content_id, kind, value) VALUES (?, ?, ?)",
                    [.int(contentID), .text(kind), .text(value)])
            }
        }
        _ = try ItemActions(database: fixture.database).delete(contentID: deleted.contentID)

        let matching = try fixture.search.search(
            query, filter: SearchFilter(entity: EntityFilter(kind: "ticket", value: "OPS-1")))
        let unknown = try fixture.search.search(
            query, filter: SearchFilter(entity: EntityFilter(kind: "ticket", value: "OPS-9")))

        #expect(matching.map(\.text) == ["deploy hit"])
        #expect(unknown.isEmpty)
    }

    @Test func limitIsHonored() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        for index in 0..<10 { _ = try fixture.store.record(text: "common text \(index)") }

        #expect(try fixture.search.search("common", filter: SearchFilter(limit: 3)).count == 3)
    }

    @Test func deletedAndUpdatedContentLeavesTheIndex() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try fixture.store.record(text: "findable phrase")
        let second = try fixture.store.record(text: "before edit")

        try fixture.database.write {
            try $0.execute("DELETE FROM contents WHERE id = ?", [.int(first.contentID)])
            try $0.execute(
                "UPDATE contents SET text = 'after edit', search_text = 'after edit' WHERE id = ?",
                [.int(second.contentID)])
        }

        #expect(try fixture.search.search("findable").isEmpty)
        #expect(try fixture.search.search("before").isEmpty)
        #expect(try fixture.search.search("after").count == 1)
    }

    @Test func existingRowsAreIndexedWhenMigratingFromVersionOne() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open(migrated: false)
        try Migrator(migrations: [Schema.migrations[0]]).migrate(database)
        try database.write {
            try $0.execute(
                "INSERT INTO contents (hash, normalized_hash, text, first_seen_at) VALUES ('h', 'n', 'legacy entry', 0)"
            )
        }

        try Schema.migrator.migrate(database)

        #expect(try SearchService(database: database).search("legacy").count == 1)
    }

    @Test func literalAndUnicodeEdgeCasesBehave() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.store.record(text: "Größe Übung ÄÖ")
        _ = try fixture.store.record(text: "Mu\u{0308}ller und Müller")

        #expect(try fixture.search.search("üb").count == 1)
        #expect(try fixture.search.search("äö").count == 1)
        #expect(try fixture.search.search("ÜBUNG").count == 1)
        #expect(try fixture.search.search("Müller").count == 1)
        #expect(try fixture.search.search("mül").count == 1)
        #expect(try fixture.search.search("a\u{0}bcd").isEmpty)
        #expect(try fixture.search.search("\u{0}").count == 2)
    }

    @Test func nonPositiveLimitReturnsNothing() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.store.record(text: "something")

        #expect(try fixture.search.search("", filter: SearchFilter(limit: 0)).isEmpty)
        #expect(try fixture.search.search("", filter: SearchFilter(limit: -5)).isEmpty)
    }

    @Test func replaceConflictsKeepTheIndexConsistent() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let recorded = try fixture.store.record(text: "original replaceable")

        try fixture.database.write {
            try $0.execute(
                """
                INSERT OR REPLACE INTO contents
                    (id, hash, normalized_hash, text, search_text, first_seen_at)
                VALUES (?, 'new', 'new', 'brandnew', 'brandnew', 0)
                """, [.int(recorded.contentID)])
        }

        #expect(try fixture.search.search("original").isEmpty)
        #expect(try fixture.search.search("brandnew").count == 1)
        try fixture.database.write {
            try $0.execute("INSERT INTO contents_fts(contents_fts) VALUES ('integrity-check')")
        }
    }

    private let words = [
        "alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel",
    ]
    private let apps = ["com.apple.Safari", "com.apple.dt.Xcode", "com.apple.Terminal"]

    private struct MeasuredQuery {
        let name: String
        let text: String
        var filter = SearchFilter()
        let growth: SQLiteGrowth
        /// About one and a half times today's steps with all rows: catches more work per row,
        /// which growth alone does not show.
        let maximumSteps: Int
    }

    /// The queries of the large database when it holds `rows` items.
    private func measuredQueries(rows: Int) -> [MeasuredQuery] {
        let safari = SearchFilter(appBundleID: "com.apple.Safari")
        return [
            MeasuredQuery(
                name: "unique term", text: "item-\(rows - 1)", growth: .bounded,
                maximumSteps: 1_600),
            // The constant score column keeps the listing from using the time index.
            MeasuredQuery(name: "empty query", text: "", growth: .linear, maximumSteps: 5_000_000),
            MeasuredQuery(name: "short term", text: "a", growth: .linear, maximumSteps: 5_500_000),
            MeasuredQuery(
                name: "common term (1 in 8 items)", text: "alpha", growth: .linear,
                maximumSteps: 750_000),
            MeasuredQuery(
                name: "empty + app filter", text: "", filter: safari, growth: .linear,
                maximumSteps: 3_500_000),
            MeasuredQuery(
                name: "term + app filter", text: "alpha", filter: safari, growth: .linear,
                maximumSteps: 1_000_000),
            // Ranks all rows: the worst case.
            MeasuredQuery(
                name: "term in every item", text: "payload", growth: .linear,
                maximumSteps: 3_000_000),
        ]
    }

    /// Adds the items `rows`, each copied twice. In SQL, because preparing 300,000 single inserts
    /// takes far longer than all searches. The texts are lowercase ASCII, so folding them for the
    /// search would not change them.
    private func fill(_ database: Database, rows: Range<Int>) throws {
        func pick(_ values: [String], _ index: String) -> String {
            let cases = values.enumerated().map { "WHEN \($0.offset) THEN '\($0.element)'" }
            return "CASE (\(index)) % \(values.count) \(cases.joined(separator: " ")) END"
        }
        let series =
            "WITH RECURSIVE r(n) AS (SELECT ?1 UNION ALL SELECT n + 1 FROM r WHERE n < ?2)"
        let bounds: [SQLValue] = [
            .int(Int64(rows.lowerBound)), .int(Int64(rows.upperBound - 1)),
        ]
        try database.write { connection in
            try connection.execute(
                """
                \(series)
                INSERT INTO contents
                    (id, hash, normalized_hash, text, search_text, first_seen_at, last_copied_at)
                SELECT n + 1, 'h' || n, 'n' || n, t, t, n, n FROM (
                    SELECT n, \(pick(words, "n")) || ' ' || \(pick(words, "n / 8"))
                        || ' item-' || n || ' payload' AS t
                    FROM r)
                """, bounds)
            try connection.execute(
                """
                \(series)
                INSERT INTO copy_events (content_id, copied_at, app_bundle_id, app_name)
                SELECT n + 1, n + c.copy, \(pick(apps, "n")), 'App'
                FROM r, (SELECT 0 AS copy UNION ALL SELECT 1) c
                ORDER BY n, c.copy
                """, bounds)
        }
    }

    private func searchWork(_ fixture: Fixture, _ query: MeasuredQuery) throws -> SQLiteWork {
        var hits: [SearchHit] = []
        let work = try SQLiteStepCounter.work(on: fixture.database) {
            hits = try fixture.search.search(query.text, filter: query.filter)
        }
        #expect(!hits.isEmpty, "\(query.name) finds nothing")
        return work
    }

    @Test func realisticLargeDatabaseStaysFast() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try fill(fixture.database, rows: 0..<50_000)
        let single = try measuredQueries(rows: 50_000).map { try searchWork(fixture, $0) }
        try fill(fixture.database, rows: 50_000..<100_000)

        for (query, before) in zip(measuredQueries(rows: 100_000), single) {
            let after = try searchWork(fixture, query)
            query.growth.expect(from: before, to: after, query.name)
            #expect(after.steps <= query.maximumSteps, "\(query.name): \(after)")
        }
    }
}
