import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct SessionSegmenterTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(
        _ id: Int64, minute: Double, app: String? = nil, context: String? = nil
    ) -> SessionEvent {
        SessionEvent(
            id: id, time: base.addingTimeInterval(minute * 60), appBundleID: app, context: context)
    }

    @Test func noEventsGiveNoSessions() {
        #expect(SessionSegmenter.segment([]).isEmpty)
    }

    @Test func oneEventIsOneSessionStartingFirst() {
        let drafts = SessionSegmenter.segment([event(1, minute: 0)])
        #expect(drafts.count == 1)
        #expect(drafts[0].start == .first)
        #expect(drafts[0].firstEventID == 1)
    }

    @Test func aGapJustOverTheThresholdSplitsAndExactlyTheThresholdDoesNot() {
        let exact = SessionSegmenter.segment([event(1, minute: 0), event(2, minute: 25)])
        #expect(exact.count == 1)
        let over = SessionSegmenter.segment([event(1, minute: 0), event(2, minute: 25.5)])
        #expect(over.count == 2)
        #expect(over[1].start == .gap(minutes: 25))
    }

    @Test func thresholdIsConfigurable() {
        let configuration = SessionConfiguration(gapMinutes: 5)
        let drafts = SessionSegmenter.segment(
            [event(1, minute: 0), event(2, minute: 4), event(3, minute: 10)],
            configuration: configuration)
        #expect(drafts.map { $0.events.map(\.id) } == [[1, 2], [3]])
    }

    @Test func unsortedInputIsOrderedByTimeThenID() {
        let drafts = SessionSegmenter.segment([
            event(3, minute: 2), event(1, minute: 0), event(2, minute: 0),
        ])
        #expect(drafts.count == 1)
        #expect(drafts[0].events.map(\.id) == [1, 2, 3])
    }

    @Test func appSwitchOnlySplitsAfterALongEnoughPause() {
        let quick = SessionSegmenter.segment([
            event(1, minute: 0, app: "a"), event(2, minute: 1, app: "b"),
        ])
        #expect(quick.count == 1)
        let paused = SessionSegmenter.segment([
            event(1, minute: 0, app: "a"), event(2, minute: 12, app: "b"),
        ])
        #expect(paused.count == 2)
        #expect(paused[1].start == .appSwitch(from: "a", to: "b", minutes: 12))
    }

    @Test func unknownAppsNeverTriggerAnAppSwitch() {
        let drafts = SessionSegmenter.segment([
            event(1, minute: 0, app: "a"), event(2, minute: 12), event(3, minute: 24, app: "a"),
        ])
        #expect(drafts.count == 1)
    }

    @Test func confirmedContextSwitchSplitsAtTheFirstNewEvent() {
        let drafts = SessionSegmenter.segment([
            event(1, minute: 0, context: "org/api"), event(2, minute: 1, context: "org/api"),
            event(3, minute: 2, context: "org/web"), event(4, minute: 3, context: "org/web"),
        ])
        #expect(drafts.map { $0.events.map(\.id) } == [[1, 2], [3, 4]])
        #expect(drafts[1].start == .contextSwitch(from: "org/api", to: "org/web"))
    }

    @Test func aSingleStrayContextDoesNotSplit() {
        let drafts = SessionSegmenter.segment([
            event(1, minute: 0, context: "org/api"), event(2, minute: 1, context: "other.com"),
            event(3, minute: 2, context: "org/api"), event(4, minute: 3, context: "org/api"),
        ])
        #expect(drafts.count == 1)
    }

    @Test func contextSwitchAtTheEndWithoutConfirmationDoesNotSplit() {
        let drafts = SessionSegmenter.segment([
            event(1, minute: 0, context: "org/api"), event(2, minute: 1, context: "org/web"),
        ])
        #expect(drafts.count == 1)
    }

    @Test func missingContextNeverSplitsAndAdoptsTheFirstKnownOne() {
        let drafts = SessionSegmenter.segment([
            event(1, minute: 0), event(2, minute: 1, context: "org/api"),
            event(3, minute: 2), event(4, minute: 3, context: "org/api"),
        ])
        #expect(drafts.count == 1)
    }

    @Test func confirmationCanBeRaised() {
        let configuration = SessionConfiguration(contextConfirmations: 3)
        let events = [
            event(1, minute: 0, context: "a"), event(2, minute: 1, context: "b"),
            event(3, minute: 2, context: "b"), event(4, minute: 3, context: "a"),
        ]
        #expect(SessionSegmenter.segment(events, configuration: configuration).count == 1)
    }

    @Test func everyEventLandsInExactlyOneSession() {
        var events: [SessionEvent] = []
        for index in 0..<200 {
            events.append(
                event(
                    Int64(index), minute: Double(index * 7),
                    app: index % 3 == 0 ? "a" : "b", context: index % 5 < 2 ? "x" : "y"))
        }
        let drafts = SessionSegmenter.segment(events)
        #expect(drafts.flatMap(\.events).map(\.id) == events.map(\.id))
        #expect(drafts.allSatisfy { !$0.events.isEmpty })
        #expect(SessionSegmenter.segment(events) == drafts)
    }

    @Test func explanationsAreReadableAndRoundTrip() {
        let starts: [SessionStart] = [
            .first, .gap(minutes: 40), .appSwitch(from: "a", to: "b", minutes: 12),
            .contextSwitch(from: "x", to: "y"),
        ]
        for start in starts {
            #expect(!start.explanation.isEmpty)
            #expect(SessionStart(code: start.code, detail: start.detail) == start)
        }
        #expect(SessionStart(code: "bogus", detail: "") == nil)
    }
}

@Suite struct SessionServiceTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private struct Fixture {
        let store: ContentStore
        let service: SessionService
        let database: Database
        let temp: TemporaryDatabase

        init() throws {
            temp = try TemporaryDatabase()
            database = try temp.open()
            store = ContentStore(database: database)
            service = SessionService(database: database)
        }
    }

    private func at(_ minute: Double) -> Date { base.addingTimeInterval(minute * 60) }

    @discardableResult
    private func copy(
        _ fixture: Fixture, _ text: String, minute: Double, app: String? = "com.apple.Terminal",
        url: String? = nil
    ) throws -> RecordedCopy {
        try fixture.store.record(
            text: text, copiedAt: at(minute), context: CopyContext(appBundleID: app, url: url))
    }

    @Test func incrementalAssignmentCutsOnGaps() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "first copy", minute: 0)
        try copy(fixture, "second copy", minute: 5)
        try copy(fixture, "after a long break", minute: 60)

        let sessions = try fixture.service.sessions()
        #expect(sessions.count == 2)
        #expect(sessions[0].eventCount == 1)
        #expect(sessions[0].start == .gap(minutes: 55))
        #expect(sessions[1].eventCount == 2)
        #expect(sessions[1].start == .first)
        #expect(sessions[0].explanation.contains("55"))
        let unassigned = try fixture.database.read {
            try $0.query("SELECT count(*) FROM copy_events WHERE session_id IS NULL") { $0.int(0) }
        }
        #expect(unassigned == [0])
    }

    @Test func rebuildIsIdempotentAndKeepsIdsAndTopics() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        for (index, minute) in [0.0, 3, 90, 95, 200].enumerated() {
            try copy(fixture, "copy number \(index)", minute: minute)
        }
        let before = try fixture.service.sessions()
        try fixture.database.write { connection in
            try connection.execute("INSERT INTO topics (label, created_at) VALUES ('t', 0)")
            try connection.execute(
                "UPDATE sessions SET topic_id = ?", [.int(connection.lastInsertRowID)])
        }
        #expect(try fixture.service.rebuild() == 3)
        #expect(try fixture.service.rebuild() == 3)
        let after = try fixture.service.sessions()
        #expect(after.map(\.id) == before.map(\.id))
        #expect(after.map(\.eventCount) == before.map(\.eventCount))
        #expect(after.allSatisfy { $0.topicID != nil })
    }

    @Test func rebuildMatchesIncrementalAssignment() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let apps = ["com.apple.Terminal", "com.apple.Safari", "com.apple.Terminal"]
        for index in 0..<60 {
            try copy(
                fixture, "snippet \(index)", minute: Double(index * 13), app: apps[index % 3])
        }
        func shape() throws -> [[String]] {
            try fixture.service.sessions(limit: 100).map {
                [String($0.eventCount), $0.start.code, $0.start.detail]
            }
        }
        let incremental = try shape()
        try fixture.service.rebuild()
        #expect(try shape() == incremental)
    }

    @Test func lateArrivingEventIsPlacedByTimeWithAFullRebuild() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "newer one", minute: 100)
        try copy(fixture, "newer two", minute: 101)
        try copy(fixture, "imported older", minute: 0)
        let sessions = try fixture.service.sessions()
        #expect(sessions.count == 2)
        #expect(sessions.map(\.eventCount) == [2, 1])
    }

    @Test func contextSwitchByRepoIsExplained() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "see https://github.com/acme/api/issues/1", minute: 0)
        try copy(fixture, "also https://github.com/acme/api/pull/2", minute: 1)
        try copy(fixture, "now https://github.com/acme/web/issues/3", minute: 2)
        try copy(fixture, "and https://github.com/acme/web/pull/4", minute: 3)
        let sessions = try fixture.service.sessions()
        #expect(sessions.count == 2)
        #expect(
            sessions[0].start
                == .contextSwitch(from: "github.com/acme/api", to: "github.com/acme/web"))
        #expect(sessions[0].explanation.contains("github.com/acme/web"))
    }

    @Test func metadataListsDominantAppsAndEntities() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "git status", minute: 0, app: "com.apple.Terminal")
        try copy(
            fixture, "git log https://github.com/acme/api", minute: 1, app: "com.apple.Terminal")
        try copy(
            fixture, "docs https://github.com/acme/api/wiki", minute: 2, app: "com.apple.Safari")
        let session = try #require(try fixture.service.sessions().first)
        #expect(session.dominantApps.first == .init(bundleID: "com.apple.Terminal", count: 2))
        #expect(session.dominantApps.count == 2)
        #expect(
            session.topEntities.contains(
                .init(kind: "repo", value: "github.com/acme/api", count: 2)))
    }

    @Test func deletedItemsDoNotAppearInSessionMetadata() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let secretish = try copy(fixture, "visit https://private.example.org/x", minute: 0)
        try copy(fixture, "plain text", minute: 1)
        try ItemActions(database: fixture.database).delete(contentID: secretish.contentID)
        try fixture.service.rebuild()
        let session = try #require(try fixture.service.sessions().first)
        #expect(session.topEntities.allSatisfy { $0.value != "private.example.org" })
        // Only live items count, and the deleted host neither appears in the entities nor in a cut.
        #expect(session.eventCount == 1)
    }

    @Test func browserHostIsUsedAsContextWhenThereIsNoRepo() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "a", minute: 0, url: "https://www.a.example/page")
        try copy(fixture, "b", minute: 1, url: "https://a.example/other")
        try copy(fixture, "c", minute: 2, url: "https://b.example/page")
        try copy(fixture, "d", minute: 3, url: "https://b.example/next")
        let sessions = try fixture.service.sessions()
        #expect(sessions.count == 2)
        #expect(sessions[0].start == .contextSwitch(from: "a.example", to: "b.example"))
    }

    @Test func bulkModeSkipsAssignmentUntilRebuild() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let store = ContentStore(database: database, sessions: nil)
        _ = try store.record(text: "bulk one", copiedAt: at(0))
        _ = try store.record(text: "bulk two", copiedAt: at(100))
        let service = SessionService(database: database)
        #expect(try service.sessions().isEmpty)
        #expect(try service.rebuild() == 2)
    }

    @Test func listingPagesBackwardsAndHandlesLimits() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        for index in 0..<4 { try copy(fixture, "page \(index)", minute: Double(index * 100)) }
        let all = try fixture.service.sessions(limit: 10)
        #expect(all.count == 4)
        #expect(try fixture.service.sessions(limit: 0).isEmpty)
        let older = try fixture.service.sessions(limit: 10, after: all[1])
        #expect(older.map(\.id) == Array(all.dropFirst(2)).map(\.id))
        let firstPage = try fixture.service.sessions(limit: 2)
        #expect(
            try fixture.service.sessions(limit: 2, after: firstPage[1]).map(\.id)
                == all.dropFirst(2).map(\.id))
    }

    @Test func searchFiltersBySessionAfterAssignment() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "morning note", minute: 0)
        try copy(fixture, "evening note", minute: 600)
        let evening = try #require(try fixture.service.sessions().first)
        let hits = try SearchService(database: fixture.database)
            .search("note", filter: SearchFilter(sessionID: evening.id))
        #expect(hits.map(\.text) == ["evening note"])
    }

    private func shape(_ service: SessionService) throws -> [[String]] {
        try service.sessions(limit: 1_000).map {
            [String($0.eventCount), $0.start.code, $0.start.detail]
        }
    }

    @Test func laterCopiesKeepTheStartReasonOfTheTailSession() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "zero", minute: 0)
        try copy(fixture, "sixty", minute: 60)
        try copy(fixture, "sixty one", minute: 61)
        let incremental = try shape(fixture.service)
        #expect(incremental == [["2", "gap", "60"], ["1", "first", ""]])
        try fixture.service.rebuild()
        #expect(try shape(fixture.service) == incremental)
    }

    @Test func incrementalEqualsRebuildOnAMixedStream() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let apps = ["com.apple.Terminal", "com.apple.Safari", "com.apple.Notes"]
        let repos = [
            "https://github.com/acme/api/issues/", "https://github.com/acme/web/issues/",
            "plain text ",
        ]
        var minute = 0.0
        for index in 0..<120 {
            minute += [1.0, 2, 3, 12, 30, 1, 1][index % 7]
            try copy(
                fixture, "\(repos[(index / 6) % 3])\(index)", minute: minute, app: apps[index % 3])
        }
        let incremental = try shape(fixture.service)
        #expect(incremental.count > 5)
        try fixture.service.rebuild()
        #expect(try shape(fixture.service) == incremental)
        #expect(incremental.compactMap { Int($0[0]) }.reduce(0, +) == 120)
    }

    @Test func lateEventInsideTheTailMatchesARebuild() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let api = "https://github.com/acme/api/issues/"
        let web = "https://github.com/acme/web/issues/"
        try copy(fixture, api + "1", minute: 0)
        try copy(fixture, api + "2", minute: 1)
        try copy(fixture, web + "3", minute: 2)
        try copy(fixture, web + "4", minute: 4)
        try copy(fixture, api + "5", minute: 3)
        let incremental = try shape(fixture.service)
        try fixture.service.rebuild()
        #expect(try shape(fixture.service) == incremental)
        #expect(incremental.count == 1)
    }

    @Test func equalTimestampsAreOrderedByEventID() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        for index in 0..<4 { try copy(fixture, "same time \(index)", minute: 5) }
        try copy(fixture, "later", minute: 60)
        let incremental = try shape(fixture.service)
        try fixture.service.rebuild()
        #expect(try shape(fixture.service) == incremental)
        #expect(incremental.map { $0[0] } == ["1", "4"])
    }

    @Test func purgingEventsLeavesNoGhostSessions() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "a one", minute: 0)
        try copy(fixture, "a two", minute: 1)
        let b1 = try copy(fixture, "b one", minute: 60)
        try copy(fixture, "b two", minute: 61)
        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: b1.contentID, now: at(100))
        try actions.purgeDeleted(olderThanDays: 0, now: at(100))
        try copy(fixture, "c", minute: 64)

        let sessions = try fixture.service.sessions()
        let stored = try fixture.database.read { connection in
            try connection.query(
                "SELECT s.event_count, (SELECT count(*) FROM copy_events WHERE session_id = s.id) FROM sessions s"
            ) { ($0.int(0), $0.int(1)) }
        }
        #expect(sessions.count == 2)
        #expect(stored.allSatisfy { $0.0 == $0.1 && $0.1 > 0 })
    }

    @Test func retentionAlsoRepairsSessions() throws {
        let configuration = RankingConfiguration(policy: TierPolicy(archiveRetentionDays: 100))
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let store = ContentStore(database: database, ranking: configuration)
        let old = at(-200 * 24 * 60)
        _ = try store.record(text: "ancient one", copiedAt: old)
        _ = try store.record(text: "recent one", copiedAt: at(0))
        let ranking = RankingService(database: database, configuration: configuration)
        #expect(try ranking.applyRetention(now: at(10)) == 1)
        let service = SessionService(database: database)
        #expect(try service.sessions().map(\.eventCount) == [1])
    }

    @Test func deletedHostsNeitherCutNorExplainSessions() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "x", minute: 0, url: "https://a.example/p")
        try copy(fixture, "y", minute: 1, url: "https://a.example/q")
        let p1 = try copy(fixture, "z", minute: 2, url: "https://private.example.org/1")
        let p2 = try copy(fixture, "w", minute: 3, url: "https://private.example.org/2")
        #expect(try fixture.service.sessions().count == 2)
        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: p1.contentID)
        try actions.delete(contentID: p2.contentID)
        try fixture.service.rebuild()
        let sessions = try fixture.service.sessions()
        #expect(sessions.count == 1)
        #expect(sessions.allSatisfy { !$0.explanation.contains("private.example.org") })
    }

    @Test func deleteAndRestoreRefreshSessionMetadata() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "keep https://github.com/acme/api", minute: 0)
        let removed = try copy(fixture, "drop https://github.com/acme/web", minute: 1)
        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: removed.contentID)
        var session = try #require(try fixture.service.sessions().first)
        #expect(session.eventCount == 1)
        #expect(session.topEntities.allSatisfy { $0.value != "github.com/acme/web" })
        try actions.restore(contentID: removed.contentID)
        session = try #require(try fixture.service.sessions().first)
        #expect(session.eventCount == 2)
        #expect(session.topEntities.contains { $0.value == "github.com/acme/web" })
    }

    @Test func deletingRecutsSessionsAndDropsTheDeletedContextFromExplanations() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "x", minute: 0, url: "https://a.example/p")
        try copy(fixture, "y", minute: 1, url: "https://a.example/q")
        let p1 = try copy(fixture, "z", minute: 2, url: "https://private.example.org/1")
        let p2 = try copy(fixture, "w", minute: 3, url: "https://private.example.org/2")
        #expect(
            try fixture.service.sessions().map(\.explanation).contains {
                $0.contains("private.example.org")
            })

        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: p1.contentID)
        try actions.delete(contentID: p2.contentID)
        let afterDelete = try fixture.service.sessions()
        #expect(afterDelete.count == 1)
        #expect(afterDelete.allSatisfy { !$0.explanation.contains("private.example.org") })

        try actions.restore(contentID: p1.contentID)
        try actions.restore(contentID: p2.contentID)
        #expect(try fixture.service.sessions().count == 2)
    }

    private func fullState(_ fixture: Fixture) throws -> [String] {
        try fixture.database.read { connection in
            try connection.query(
                """
                SELECT id, started_at, event_count, start_reason, start_detail, topic_id
                FROM sessions ORDER BY started_at, first_event_id
                """
            ) { row in
                (0..<6).map { column in
                    row.isNull(Int32(column))
                        ? "-" : (column == 1 ? String(row.double(1)) : row.text(Int32(column)))
                }.joined(separator: "|")
            }
        }
    }

    /// Context switch whose confirmation arrives only after several app-switch sessions.
    private func lookaheadStream(_ fixture: Fixture) throws -> RecordedCopy {
        try copy(fixture, "a1", minute: 0, app: "T", url: "https://a.example/1")
        try copy(fixture, "a2", minute: 1, app: "T", url: "https://a.example/2")
        try copy(fixture, "b1", minute: 2, app: "T", url: "https://secret.example/1")
        try copy(fixture, "n1", minute: 13, app: "X")
        try copy(fixture, "n2", minute: 24, app: "Z")
        return try copy(fixture, "b2", minute: 25, app: "Z", url: "https://secret.example/2")
    }

    @Test func incrementalAssignmentMatchesARebuildWhenAContextIsConfirmedLate() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try lookaheadStream(fixture)
        let incremental = try shape(fixture.service)
        try fixture.service.rebuild()
        #expect(try shape(fixture.service) == incremental)
    }

    @Test func deleteRecutEqualsARebuildEvenWhenTheLookaheadReachesFarBack() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let confirming = try lookaheadStream(fixture)
        try fixture.service.rebuild()
        try ItemActions(database: fixture.database).delete(contentID: confirming.contentID)
        let recut = try fullState(fixture)
        try fixture.service.rebuild()
        #expect(try fullState(fixture) == recut)
    }

    @Test func restoreRecutEqualsARebuildEvenWhenTheLookaheadReachesFarBack() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let confirming = try lookaheadStream(fixture)
        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: confirming.contentID)
        try fixture.service.rebuild()
        try actions.restore(contentID: confirming.contentID)
        let recut = try fullState(fixture)
        try fixture.service.rebuild()
        #expect(try fullState(fixture) == recut)
    }

    @Test func recutOfALateSessionKeepsEarlierSessionsAndTopicsUntouched() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        var late: RecordedCopy?
        for block in 0..<4 {
            let base = Double(block * 200)
            try copy(
                fixture, "block \(block) one", minute: base, url: "https://site\(block).example/a")
            late = try copy(
                fixture, "block \(block) two", minute: base + 1,
                url: "https://site\(block).example/b")
        }
        try fixture.database.write { connection in
            try connection.execute("INSERT INTO topics (label, created_at) VALUES ('t', 0)")
            try connection.execute(
                "UPDATE sessions SET topic_id = ?", [.int(connection.lastInsertRowID)])
        }
        let before = try fullState(fixture)
        try ItemActions(database: fixture.database).delete(contentID: try #require(late).contentID)
        let after = try fullState(fixture)
        #expect(after.count == before.count)
        #expect(Array(after.dropLast()) == Array(before.dropLast()))
        try fixture.service.rebuild()
        #expect(try fullState(fixture).dropLast() == after.dropLast())
    }

    @Test func aFailingRecutDoesNotBlockTheDeleteAndFlagsARebuild() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try copy(fixture, "one", minute: 0)
        try copy(fixture, "two", minute: 1)
        try fixture.database.write { connection in
            // A trigger that makes every session update fail simulates a broken re-cut.
            try connection.execute(
                "CREATE TRIGGER fail_session_update BEFORE UPDATE ON sessions BEGIN SELECT RAISE(ABORT, 'boom'); END"
            )
        }
        #expect(try ItemActions(database: fixture.database).delete(contentID: first.contentID))
        let deletedAt = try fixture.database.read {
            try $0.query("SELECT deleted_at FROM contents WHERE id = ?", [.int(first.contentID)]) {
                $0.optionalText(0)
            }
        }
        #expect(deletedAt.first.flatMap { $0 } != nil)
        try fixture.database.write { try $0.execute("DROP TRIGGER fail_session_update") }
        #expect(try fixture.service.rebuildIfNeeded())
    }

    // MARK: - Topic links across re-cuts

    /// Topic fields of every session, oldest first.
    private struct StoredLink: Equatable {
        let sessionID: Int64
        let topicID: Int64?
        let isLocked: Bool
        let reason: String
    }

    private func links(_ fixture: Fixture) throws -> [StoredLink] {
        try fixture.database.read { connection in
            try connection.query(
                """
                SELECT id, topic_id, topic_locked, topic_reason
                FROM sessions ORDER BY started_at, first_event_id
                """
            ) {
                StoredLink(
                    sessionID: $0.int(0), topicID: $0.isNull(1) ? nil : $0.int(1),
                    isLocked: $0.int(2) != 0, reason: $0.text(3))
            }
        }
    }

    /// Gives the session of a copy a topic of its own and returns the topic's id.
    @discardableResult
    private func link(_ fixture: Fixture, _ copy: RecordedCopy, locked: Bool) throws -> Int64 {
        try fixture.database.write { connection in
            try connection.execute("INSERT INTO topics (label, created_at) VALUES ('t', 0)")
            let topicID = connection.lastInsertRowID
            try connection.execute(
                """
                UPDATE sessions SET topic_id = ?, topic_locked = ?, topic_reason = ?
                WHERE id = (SELECT session_id FROM copy_events WHERE content_id = ?)
                """,
                [
                    .int(topicID), .int(locked ? 1 : 0), .text("reason \(topicID)"),
                    .int(copy.contentID),
                ])
            return topicID
        }
    }

    private func purge(_ fixture: Fixture, _ copies: RecordedCopy...) throws {
        let actions = ItemActions(database: fixture.database)
        for copy in copies { try actions.delete(contentID: copy.contentID, now: at(1_000)) }
        try actions.purgeDeleted(olderThanDays: 0, now: at(1_000))
    }

    /// Rebuilds twice; neither run may change a session or its topic fields.
    private func expectStableRebuild(_ fixture: Fixture) throws {
        let state = try fullState(fixture)
        let stored = try links(fixture)
        for _ in 0..<2 {
            try fixture.service.rebuild()
            #expect(try fullState(fixture) == state)
            #expect(try links(fixture) == stored)
        }
    }

    @Test func purgingTheFirstEventKeepsTheRowAndTakesTheNewStartReason() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "earlier", minute: 0)
        let first = try copy(fixture, "first", minute: 60)
        try copy(fixture, "second", minute: 65)
        let topic = try link(fixture, first, locked: true)
        let before = try links(fixture)

        try purge(fixture, first)

        #expect(try links(fixture) == before)
        #expect(try links(fixture).last?.topicID == topic)
        #expect(try fixture.service.sessions().first?.start == .gap(minutes: 65))
        try expectStableRebuild(fixture)
    }

    @Test func aMissingFirstEventAlsoKeepsTheRowOnTheNextCopy() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "earlier", minute: 0)
        let first = try copy(fixture, "first", minute: 60)
        try copy(fixture, "second", minute: 61)
        try link(fixture, first, locked: true)
        let before = try links(fixture)
        // The event is gone, but no rebuild ran yet.
        try fixture.database.write {
            try $0.execute("DELETE FROM contents WHERE id = ?", [.int(first.contentID)])
        }
        try copy(fixture, "third", minute: 62)
        #expect(try links(fixture) == before)
        try fixture.service.rebuild()
        try expectStableRebuild(fixture)
    }

    @Test func everyPartOfASplitLockedSessionKeepsItsTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try copy(fixture, "one", minute: 0)
        let bridge = try copy(fixture, "bridge", minute: 20)
        try copy(fixture, "two", minute: 40)
        let topic = try link(fixture, first, locked: true)
        let row = try #require(try links(fixture).first)

        try purge(fixture, bridge)

        let parts = try links(fixture)
        #expect(parts.count == 2)
        #expect(parts.first == row)
        #expect(parts.allSatisfy { $0.topicID == topic && $0.isLocked && $0.reason == row.reason })
        try expectStableRebuild(fixture)
    }

    @Test func theEarliestPartKeepsTheRowWhenTheFirstEventIsGone() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try copy(fixture, "one", minute: 0)
        try copy(fixture, "two", minute: 20)
        let bridge = try copy(fixture, "bridge", minute: 40)
        try copy(fixture, "three", minute: 60)
        let topic = try link(fixture, first, locked: true)
        let row = try #require(try links(fixture).first)

        try purge(fixture, first, bridge)

        let parts = try links(fixture)
        #expect(parts.count == 2)
        #expect(parts.first == row)
        #expect(parts.last?.topicID == topic && parts.last?.isLocked == true)
        try expectStableRebuild(fixture)
    }

    @Test func aSplitOffPartWithoutVisibleEntriesGetsNoTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try copy(fixture, "one", minute: 0)
        let bridge = try copy(fixture, "bridge", minute: 20)
        let hidden = try copy(fixture, "hidden", minute: 40)
        let topic = try link(fixture, first, locked: true)
        // Deleted too recently to be purged together with the bridge.
        try ItemActions(database: fixture.database)
            .delete(contentID: hidden.contentID, now: at(2_000))

        try purge(fixture, bridge)

        #expect(try links(fixture).map(\.topicID) == [topic, nil])
        #expect(try links(fixture).map(\.isLocked) == [true, false])
        try expectStableRebuild(fixture)
    }

    @Test func aSplitAutomaticSessionKeepsTheTopicOnlyOnItsRow() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try copy(fixture, "one", minute: 0)
        let bridge = try copy(fixture, "bridge", minute: 20)
        try copy(fixture, "two", minute: 40)
        let topic = try link(fixture, first, locked: false)

        try purge(fixture, bridge)

        #expect(try links(fixture).map(\.topicID) == [topic, nil])
        #expect(try links(fixture).allSatisfy { !$0.isLocked })
        try expectStableRebuild(fixture)
    }

    /// Which of two merged sessions passes on its topic.
    enum MergeWinner { case earlier, later }

    @Test(arguments: [
        (true, true, MergeWinner.earlier), (true, false, .earlier), (false, true, .later),
        (false, false, .earlier),
    ])
    func mergedSessionsPreferTheLockedTopic(
        earlierLocked: Bool, laterLocked: Bool, winner: MergeWinner
    ) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let earlier = try copy(fixture, "earlier", minute: 0)
        let later = try copy(fixture, "later", minute: 40)
        let earlierTopic = try link(fixture, earlier, locked: earlierLocked)
        let laterTopic = try link(fixture, later, locked: laterLocked)
        let row = try #require(try links(fixture).first)

        // A late copy closes the pause between the two.
        try copy(fixture, "between", minute: 20)

        let merged = try #require(try links(fixture).first)
        #expect(try links(fixture).count == 1)
        #expect(merged.sessionID == row.sessionID)
        #expect(merged.topicID == (winner == .earlier ? earlierTopic : laterTopic))
        #expect(merged.isLocked == (earlierLocked || laterLocked))
        try expectStableRebuild(fixture)
    }

    @Test func aLockedTopicAlsoWinsOverASessionWithoutTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "earlier", minute: 0)
        let later = try copy(fixture, "later", minute: 40)
        let topic = try link(fixture, later, locked: true)
        try copy(fixture, "between", minute: 20)
        #expect(try links(fixture).map(\.topicID) == [topic])
        #expect(try links(fixture).map(\.isLocked) == [true])
        try expectStableRebuild(fixture)
    }

    @Test(arguments: [true, false])
    func aSessionWithoutVisibleEntriesPassesOnNoTopic(laterLocked: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let earlier = try copy(fixture, "earlier", minute: 0)
        let later = try copy(fixture, "later", minute: 40)
        try link(fixture, earlier, locked: true)
        let laterTopic = try link(fixture, later, locked: laterLocked)
        try ItemActions(database: fixture.database).delete(contentID: earlier.contentID)

        try copy(fixture, "between", minute: 20)

        #expect(try links(fixture).map(\.topicID) == [laterTopic])
        #expect(try links(fixture).map(\.isLocked) == [laterLocked])
        try expectStableRebuild(fixture)
    }

    @Test func aPartWhoseRowIsTakenGetsANewRowInsteadOfTheNextSessions() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try copy(fixture, "one", minute: 0)
        let bridge = try copy(fixture, "bridge", minute: 20)
        try copy(fixture, "two", minute: 40)
        let later = try copy(fixture, "later", minute: 80)
        let topic = try link(fixture, first, locked: true)
        try link(fixture, later, locked: true)
        let before = try links(fixture)
        // One rebuild both splits the first session and joins its second part with the later one.
        try fixture.database.write {
            try $0.execute("DELETE FROM contents WHERE id = ?", [.int(bridge.contentID)])
        }
        try copy(fixture, "between", minute: 60)

        let after = try links(fixture)
        #expect(after.count == 2)
        #expect(after.first == before.first)
        #expect(!before.map(\.sessionID).contains(try #require(after.last).sessionID))
        #expect(after.last?.topicID == topic && after.last?.isLocked == true)
        try expectStableRebuild(fixture)
    }

    @Test func deletingAWholeLockedSessionLeavesTheMergedOneToTheNextTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let a1 = try copy(fixture, "a1", minute: 0, url: "https://a.example/1")
        let a2 = try copy(fixture, "a2", minute: 1, url: "https://a.example/2")
        let b1 = try copy(fixture, "b1", minute: 2, url: "https://b.example/1")
        try copy(fixture, "b2", minute: 3, url: "https://b.example/2")
        let lost = try link(fixture, a1, locked: true)
        let kept = try link(fixture, b1, locked: true)
        let row = try #require(try links(fixture).first).sessionID
        #expect(try links(fixture).map(\.topicID) == [lost, kept])

        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: a1.contentID)
        #expect(try links(fixture).map(\.topicID) == [lost, kept])
        try actions.delete(contentID: a2.contentID)
        #expect(try links(fixture).map(\.sessionID) == [row])
        #expect(try links(fixture).map(\.topicID) == [kept])
        #expect(try links(fixture).map(\.isLocked) == [true])
        try expectStableRebuild(fixture)

        // Undo: the parts separate again and both carry the topic of the merged session.
        try actions.restore(contentID: a1.contentID)
        try actions.restore(contentID: a2.contentID)
        #expect(try links(fixture).map(\.topicID) == [kept, kept])
        #expect(try links(fixture).map(\.isLocked) == [true, true])
        try expectStableRebuild(fixture)
    }

    @Test func aContextSwitchWhileCopyingDoesNotPassOnTheLockedTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let a1 = try copy(fixture, "a1", minute: 0, url: "https://a.example/1")
        try copy(fixture, "a2", minute: 1, url: "https://a.example/2")
        let topic = try link(fixture, a1, locked: true)
        let row = try #require(try links(fixture).first)

        // The first copy of a new website still joins the running session, the second one cuts.
        try copy(fixture, "b1", minute: 2, url: "https://b.example/1")
        #expect(try links(fixture) == [row])
        try copy(fixture, "b2", minute: 3, url: "https://b.example/2")
        try copy(fixture, "c1", minute: 4, url: "https://c.example/1")
        try copy(fixture, "c2", minute: 5, url: "https://c.example/2")

        #expect(try links(fixture).first == row)
        #expect(try links(fixture).map(\.topicID) == [topic, nil, nil])
        #expect(try links(fixture).map(\.isLocked) == [true, false, false])
        try expectStableRebuild(fixture)
    }

    @Test func aContextConfirmedAfterAnAppSwitchDoesNotPassOnTheLockedTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let a1 = try copy(fixture, "a1", minute: 0, app: "T", url: "https://a.example/1")
        try copy(fixture, "a2", minute: 1, app: "T", url: "https://a.example/2")
        try copy(fixture, "b1", minute: 2, app: "T", url: "https://b.example/1")
        let topic = try link(fixture, a1, locked: true)
        let note = try copy(fixture, "n1", minute: 13, app: "X")
        let noteTopic = try link(fixture, note, locked: true)

        // Cuts b1 off, although the new copy itself lands in the last session.
        try copy(fixture, "b2", minute: 14, app: "X", url: "https://b.example/2")

        #expect(try links(fixture).map(\.topicID) == [topic, nil, noteTopic])
        #expect(try links(fixture).map(\.isLocked) == [true, false, true])
        try expectStableRebuild(fixture)
    }

    @Test func aNewCopyAfterAMissingBridgeKeepsTheTopicOnBothParts() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = try copy(fixture, "one", minute: 0)
        let bridge = try copy(fixture, "bridge", minute: 20)
        try copy(fixture, "two", minute: 40)
        let topic = try link(fixture, first, locked: true)
        // The deletion splits the session, but the next copy is the first to re-cut it.
        try fixture.database.write {
            try $0.execute("DELETE FROM contents WHERE id = ?", [.int(bridge.contentID)])
        }
        try copy(fixture, "three", minute: 41)
        #expect(try links(fixture).map(\.topicID) == [topic, topic])
        #expect(try links(fixture).map(\.isLocked) == [true, true])
        try expectStableRebuild(fixture)
    }

    @Test func copyingADeletedTextAgainDoesNotPassOnTheLockedTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let a1 = try copy(fixture, "a1", minute: 0, url: "https://a.example/1")
        try copy(fixture, "a2", minute: 1, url: "https://a.example/2")
        let topic = try link(fixture, a1, locked: true)
        let b1 = try copy(fixture, "b1", minute: 2, url: "https://b.example/1")
        try ItemActions(database: fixture.database).delete(contentID: b1.contentID)
        try copy(fixture, "b2", minute: 3, url: "https://b.example/2")
        #expect(try links(fixture).map(\.topicID) == [topic])

        // Brings the first b1 back as well, so the switch is confirmed from there on.
        try copy(fixture, "b1", minute: 4, url: "https://b.example/1")

        #expect(try links(fixture).map(\.topicID) == [topic, nil])
        #expect(try links(fixture).map(\.isLocked) == [true, false])
        #expect(try fixture.service.sessions().map(\.eventCount) == [3, 2])
        try expectStableRebuild(fixture)
    }

    @Test func copyingADeletedTextAgainSeparatesTheNeighbourWithoutTheLockedTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let (topic, b1) = try lockedSessionWithUnlockedNeighbour(fixture)
        try ItemActions(database: fixture.database).delete(contentID: b1.contentID)
        #expect(try links(fixture).map(\.topicID) == [topic])

        try copy(fixture, "b1", minute: 4, url: "https://b.example/1")

        #expect(try links(fixture).map(\.topicID) == [topic, nil])
        #expect(try links(fixture).map(\.isLocked) == [true, false])
        try expectStableRebuild(fixture)
    }

    @Test func aDeletedTextCopiedAgainLeavesTheTopicOfTheEntriesAfterItAlone() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let x = try copy(fixture, "x", minute: 0, url: "https://a.example/1")
        try ItemActions(database: fixture.database).delete(contentID: x.contentID)
        let b1 = try copy(fixture, "b1", minute: 1, url: "https://b.example/1")
        try copy(fixture, "b2", minute: 2, url: "https://b.example/2")
        let topic = try link(fixture, b1, locked: true)
        #expect(try links(fixture).count == 1)

        // The old x gets its website back, which separates it from b1 and b2.
        try copy(fixture, "x", minute: 3, url: "https://a.example/1")

        #expect(try links(fixture).map(\.topicID) == [topic, topic])
        #expect(try links(fixture).map(\.isLocked) == [true, true])
        try expectStableRebuild(fixture)
    }

    @Test func aDeletedRemainderOfALockedSessionPassesOnNoTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "p", minute: 0)
        let r1 = try copy(fixture, "r1", minute: 30)
        let bridge = try copy(fixture, "bridge", minute: 50)
        let r2 = try copy(fixture, "r2", minute: 70)
        try copy(fixture, "s", minute: 100)
        let topic = try link(fixture, r1, locked: true)
        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: bridge.contentID, now: at(1_000))
        // Deleted too recently to be purged together with the bridge.
        try actions.delete(contentID: r2.contentID, now: at(2_000))
        // An import joins r1 with p and r2 with s; the purge separates r1 from r2.
        let bulk = ContentStore(database: fixture.database, sessions: nil)
        _ = try bulk.record(text: "imported one", copiedAt: at(15))
        _ = try bulk.record(text: "imported two", copiedAt: at(85))
        try actions.purgeDeleted(olderThanDays: 0, now: at(1_000))

        #expect(try links(fixture).map(\.topicID) == [topic, nil])
        #expect(try links(fixture).map(\.isLocked) == [true, false])
        try expectStableRebuild(fixture)
    }

    /// Known limit: once the sessions are joined, nothing stored tells the neighbour's entries
    /// from those of the locked session, so an undo separates them like any locked session that
    /// falls apart.
    @Test func undoingADeletionThatJoinedTheNeighbourLocksTheNeighbourToo() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let (topic, b1) = try lockedSessionWithUnlockedNeighbour(fixture)
        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: b1.contentID)
        #expect(try links(fixture).map(\.topicID) == [topic])

        try actions.restore(contentID: b1.contentID)

        #expect(try links(fixture).map(\.topicID) == [topic, topic])
        #expect(try links(fixture).map(\.isLocked) == [true, true])
        try expectStableRebuild(fixture)
    }

    /// [a1, a2] locked to the returned topic, directly followed by [b1, b2] without a topic.
    private func lockedSessionWithUnlockedNeighbour(
        _ fixture: Fixture
    ) throws -> (topic: Int64, b1: RecordedCopy) {
        let a1 = try copy(fixture, "a1", minute: 0, url: "https://a.example/1")
        try copy(fixture, "a2", minute: 1, url: "https://a.example/2")
        let b1 = try copy(fixture, "b1", minute: 2, url: "https://b.example/1")
        try copy(fixture, "b2", minute: 3, url: "https://b.example/2")
        let topic = try link(fixture, a1, locked: true)
        #expect(try links(fixture).map(\.topicID) == [topic, nil])
        return (topic, b1)
    }

    @Test func aContextSwitchDuringABulkImportDoesNotPassOnTheLockedTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let a1 = try copy(fixture, "a1", minute: 0, url: "https://a.example/1")
        try copy(fixture, "a2", minute: 1, url: "https://a.example/2")
        try copy(fixture, "b1", minute: 2, url: "https://b.example/1")
        let topic = try link(fixture, a1, locked: true)
        // The import is still running: its entry has no session yet.
        _ = try ContentStore(database: fixture.database, sessions: nil)
            .record(text: "imported", copiedAt: at(3))

        try copy(fixture, "b2", minute: 4, url: "https://b.example/2")

        #expect(try links(fixture).map(\.topicID) == [topic, nil])
        #expect(try links(fixture).map(\.isLocked) == [true, false])
        try expectStableRebuild(fixture)
    }

    /// How a copy older than the newest one gets into the history.
    enum LateArrival: CaseIterable { case record, bulkImport }

    @Test(arguments: LateArrival.allCases)
    func aContextConfirmedByAnOlderCopyKeepsTheTopicOfStoredEntries(arrival: LateArrival) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let a1 = try copy(fixture, "a1", minute: 0, url: "https://a.example/1")
        try copy(fixture, "a2", minute: 1, url: "https://a.example/2")
        try copy(fixture, "b1", minute: 2, url: "https://b.example/1")
        let topic = try link(fixture, a1, locked: true)
        try copy(fixture, "much later", minute: 200)

        let context = CopyContext(url: "https://b.example/2")
        switch arrival {
        case .record:
            _ = try fixture.store.record(text: "b2", copiedAt: at(3), context: context)
        case .bulkImport:
            _ = try ContentStore(database: fixture.database, sessions: nil)
                .record(text: "b2", copiedAt: at(3), context: context)
            try fixture.service.rebuild()
        }

        #expect(try links(fixture).map(\.topicID) == [topic, topic, nil])
        #expect(try links(fixture).map(\.isLocked) == [true, true, false])
        try expectStableRebuild(fixture)
    }

    /// Known consequence: the merged session takes the topic of the visible entries, and an undo
    /// does not bring back the topic that was set by hand.
    @Test(arguments: [true, false])
    func undoingADeletionAfterAMergeDoesNotBringBackTheLockedTopic(
        neighbourHasTopic: Bool
    ) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let a1 = try copy(fixture, "a1", minute: 0, url: "https://a.example/1")
        let b1 = try copy(fixture, "b1", minute: 1, url: "https://b.example/1")
        try copy(fixture, "b2", minute: 2, url: "https://b.example/2")
        try link(fixture, a1, locked: true)
        let neighbour = neighbourHasTopic ? try link(fixture, b1, locked: false) : nil
        #expect(try links(fixture).map(\.isLocked) == [true, false])

        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: a1.contentID)
        #expect(try links(fixture).map(\.topicID) == [neighbour])
        #expect(try links(fixture).map(\.isLocked) == [false])

        try actions.restore(contentID: a1.contentID)
        #expect(try links(fixture).map(\.topicID) == [neighbour, nil])
        #expect(try links(fixture).map(\.isLocked) == [false, false])
        try expectStableRebuild(fixture)
    }

    /// Known consequence: a copy made between the deletion and its undo takes over the session
    /// without a topic, and the undo does not bring the topic back.
    @Test func undoingADeletionAfterANewCopyDoesNotBringBackTheLockedTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let only = try copy(fixture, "only", minute: 0)
        try link(fixture, only, locked: true)
        let row = try #require(try links(fixture).first).sessionID

        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: only.contentID)
        try copy(fixture, "new", minute: 5)
        try actions.restore(contentID: only.contentID)

        #expect(
            try links(fixture) == [
                StoredLink(sessionID: row, topicID: nil, isLocked: false, reason: "")
            ])
        #expect(try fixture.service.sessions().map(\.eventCount) == [2])
        try expectStableRebuild(fixture)
    }

    @Test func undoingTheDeletionOfAStandaloneSessionKeepsItsTopic() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let only = try copy(fixture, "only", minute: 0)
        try copy(fixture, "other", minute: 60)
        try link(fixture, only, locked: true)
        let before = try links(fixture)
        let actions = ItemActions(database: fixture.database)
        try actions.delete(contentID: only.contentID)
        try actions.restore(contentID: only.contentID)
        #expect(try links(fixture) == before)
    }

    @Test func contextConfirmationSkipsCopiesWithoutContext() {
        let events = [
            SessionEvent(id: 1, time: Date(timeIntervalSince1970: 0), context: "a"),
            SessionEvent(id: 2, time: Date(timeIntervalSince1970: 60), context: "b"),
            SessionEvent(id: 3, time: Date(timeIntervalSince1970: 120)),
            SessionEvent(id: 4, time: Date(timeIntervalSince1970: 180), context: "b"),
        ]
        #expect(SessionSegmenter.segment(events).map { $0.events.map(\.id) } == [[1], [2, 3, 4]])
    }

    @Test func sessionsStartingAtTheSameTimeAreAllPaged() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try copy(fixture, "https://github.com/acme/api/1", minute: 0)
        try copy(fixture, "https://github.com/acme/web/2", minute: 0)
        try copy(fixture, "https://github.com/acme/web/3", minute: 0)
        let all = try fixture.service.sessions()
        #expect(all.count == 2)
        let paged = try fixture.service.sessions(limit: 1)
        #expect(try fixture.service.sessions(limit: 1, after: paged[0]).map(\.id) == [all[1].id])
    }

    @Test func rebuildIfNeededRepairsUnassignedEventsAndFlags() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let bulk = ContentStore(database: database, sessions: nil)
        _ = try bulk.record(text: "imported one", copiedAt: at(0))
        _ = try bulk.record(text: "imported two", copiedAt: at(200))
        let service = SessionService(database: database)
        #expect(try service.rebuildIfNeeded())
        #expect(try service.sessions().count == 2)
        #expect(try service.rebuildIfNeeded() == false)
        try database.write { try SessionService.markDirty(in: $0) }
        #expect(try service.rebuildIfNeeded())
        #expect(try service.rebuildIfNeeded() == false)
    }

    @Test func aFreshCopyAfterABulkImportRebuildsInsteadOfLeavingGaps() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        _ = try ContentStore(database: database, sessions: nil).record(
            text: "bulk", copiedAt: at(0))
        _ = try ContentStore(database: database).record(text: "live", copiedAt: at(5))
        let unassigned = try database.read {
            try $0.query("SELECT count(*) FROM copy_events WHERE session_id IS NULL") { $0.int(0) }
        }
        #expect(unassigned == [0])
    }

    @Test func configurationEdgesAreClamped() {
        let zero = SessionConfiguration(gapMinutes: 0)
        #expect(zero.gap == 0 && zero.appSwitchGap == 0)
        #expect(SessionConfiguration(gapMinutes: 5, appSwitchGapMinutes: 50).appSwitchGap == 300)
        #expect(SessionConfiguration(contextConfirmations: 0).contextConfirmations == 1)
    }
}
