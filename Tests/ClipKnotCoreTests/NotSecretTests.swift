import Foundation
import Testing

@testable import ClipKnotCore

private final class MemoryVault: SecretVault, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: String] = [:]
    var failDelete = false
    func store(_ secret: String, key: String) throws { lock.withLock { items[key] = secret } }
    func read(key: String) throws -> String? { lock.withLock { items[key] } }
    func delete(key: String) throws {
        if failDelete { throw SecretVaultError.keychain(-1) }
        lock.withLock { _ = items.removeValue(forKey: key) }
    }
    func keys() throws -> [String] { lock.withLock { Array(items.keys) } }
    var parkedCount: Int {
        lock.withLock { items.keys.filter { $0 != SecretParker.fingerprintKeyName }.count }
    }
}

private final class ParkedLog: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: [Int64] = []
    func add(_ id: Int64) { lock.withLock { ids.append(id) } }
    var all: [Int64] { lock.withLock { ids } }
}

@Suite struct NotSecretTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private let browser = CopyContext(
        appBundleID: "com.apple.Safari", appName: "Safari", url: "https://console.example.com/keys")
    private var secret: String { "sk-ant-api03-" + String(repeating: "aB3dE6gH9k", count: 8) }

    private struct Fixture {
        let temp: TemporaryDatabase
        let database: Database
        let vault = MemoryVault()
        let parked = ParkedLog()
        let store: ContentStore
        let parker: SecretParker
        let pipeline: CapturePipeline

        init() throws {
            temp = try TemporaryDatabase()
            database = try temp.open()
            store = ContentStore(database: database)
            let parked = parked
            parker = SecretParker(
                database: database, store: store, vault: vault, onParked: { parked.add($0.id) })
            pipeline = CapturePipeline(store: store, secretSink: parker)
        }

        func contents() throws -> [(text: String, kind: String)] {
            try database.read {
                try $0.query("SELECT text, kind FROM contents ORDER BY id") {
                    ($0.text(0), $0.text(1))
                }
            }
        }

        func events(text: String) throws -> Int64 {
            try database.read {
                try $0.query(
                    """
                    SELECT count(*) FROM copy_events e JOIN contents c ON c.id = e.content_id
                    WHERE c.text = ?
                    """, [.text(text)]
                ) { $0.int(0) }.first ?? 0
            }
        }

        func copy(_ text: String, at date: Date, context: CopyContext) throws -> CaptureOutcome {
            try pipeline.process(
                PasteboardSnapshot(changeCount: 1, text: text), source: context, at: date)
        }
    }

    @Test func takingASecretBackChangesTheClipboardChangeToken() async throws {
        let fixture = try Fixture()
        let clipboard = ClipboardBrowser(database: fixture.database)
        _ = try fixture.copy(secret, at: base, context: self.browser)
        let parked = try #require(try fixture.parker.pending().first)
        let before = try clipboard.changeToken()

        try fixture.parker.markNotSecret(id: parked.id)

        #expect(try clipboard.changeToken() != before)
    }

    @Test func undoingRestoresTheEntryWithAllItsCopies() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        _ = try fixture.copy(secret, at: base.addingTimeInterval(60), context: browser)
        let parked = try #require(try fixture.parker.pending().first)

        try fixture.parker.markNotSecret(id: parked.id)

        let contents = try fixture.contents()
        #expect(contents.count == 1)
        #expect(contents.first?.text == secret)
        #expect(contents.first?.kind != ContentKind.secret.rawValue)
        #expect(try fixture.events(text: secret) == 2)
        // Back to a normal entry: out of the Keychain and out of the transfer queue.
        #expect(fixture.vault.parkedCount == 0)
        #expect(try fixture.parker.pending().isEmpty)
        // With its original context.
        let context = try fixture.database.read {
            try $0.query("SELECT app_name, url FROM copy_events ORDER BY copied_at LIMIT 1") {
                ($0.text(0), $0.text(1))
            }
        }
        #expect(context.first?.0 == "Safari")
        #expect(context.first?.1 == "https://console.example.com/keys")
    }

    @Test func aPlaceholderEntryLeadsBackToItsParkedSecret() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        let parked = try #require(try fixture.parker.pending().first)
        let contentID = try #require(parked.contentID)

        #expect(try fixture.parker.secret(forContentID: contentID)?.id == parked.id)
        #expect(try fixture.parker.secret(forContentID: contentID + 1_000) == nil)
    }

    @Test func theTextIsNotParkedAgainAfterwards() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        let parked = try #require(try fixture.parker.pending().first)
        try fixture.parker.markNotSecret(id: parked.id)

        let outcome = try fixture.copy(secret, at: base.addingTimeInterval(120), context: browser)
        guard case .recorded = outcome else {
            Issue.record("expected the copy to be recorded")
            return
        }
        #expect(fixture.vault.parkedCount == 0)
        #expect(try fixture.events(text: secret) == 2)
        #expect(fixture.parked.all.count == 1)
    }

    @Test func otherSecretsAreStillParked() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        try fixture.parker.markNotSecret(id: try #require(try fixture.parker.pending().first).id)
        let other = "sk-ant-api03-" + String(repeating: "Zz9yY8xX7w", count: 8)
        let outcome = try fixture.copy(other, at: base.addingTimeInterval(5), context: browser)
        #expect(outcome == .skipped(.secret))
        #expect(try fixture.parker.pending().count == 1)
    }

    @Test func exceptionsAreListedWithoutTheTextAndCanBeRemoved() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        try fixture.parker.markNotSecret(id: try #require(try fixture.parker.pending().first).id)

        let exceptions = try fixture.parker.exceptions()
        #expect(exceptions.count == 1)
        #expect(!(exceptions.first?.label.contains("aB3dE6gH9k") ?? true))
        #expect(fixture.parker.isException(secret))

        try fixture.parker.removeException(id: try #require(exceptions.first).id)
        #expect(try fixture.parker.exceptions().isEmpty)
        #expect(!fixture.parker.isException(secret))
        // The text counts as a secret again.
        let outcome = try fixture.copy(secret, at: base.addingTimeInterval(300), context: browser)
        #expect(outcome == .skipped(.secret))
        #expect(try fixture.parker.pending().count == 1)
    }

    @Test func theDatabaseNeverHoldsTheTextInTheExceptionList() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        try fixture.parker.markNotSecret(id: try #require(try fixture.parker.pending().first).id)
        let stored = try fixture.database.read {
            try $0.query("SELECT fingerprint, label FROM secret_exceptions") {
                $0.text(0) + $0.text(1)
            }
        }
        #expect(stored.allSatisfy { !$0.contains(secret) })
    }

    @Test func undoingNeedsTheValueOnceItMovedToBitwarden() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        let parked = try #require(try fixture.parker.pending().first)
        try fixture.parker.markTransferred(id: parked.id)
        try fixture.parker.deleteFromVault(id: parked.id)

        #expect(throws: ParkingError.vaultItemMissing) {
            try fixture.parker.markNotSecret(id: parked.id)
        }
        try fixture.parker.markNotSecret(id: parked.id, value: secret)
        #expect(try fixture.events(text: secret) == 1)
        #expect(fixture.parker.isException(secret))
    }

    @Test func undoingAnUnknownSecretFails() async throws {
        let fixture = try Fixture()
        #expect(throws: ParkingError.notFound) { try fixture.parker.markNotSecret(id: 42) }
    }

    @Test func aCopyFetchedBackFromBitwardenCreatesNoNewEntry() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        let parked = try #require(try fixture.parker.pending().first)
        try fixture.parker.markTransferred(id: parked.id)
        try fixture.parker.deleteFromVault(id: parked.id)
        let entries = try fixture.contents().count

        let outcome = try fixture.copy(secret, at: base.addingTimeInterval(900), context: browser)
        #expect(outcome == .skipped(.secret))
        #expect(try fixture.parker.pending().isEmpty)
        #expect(fixture.vault.parkedCount == 0)
        #expect(try fixture.contents().count == entries)
        #expect(fixture.parked.all.count == 1)
    }

    @Test func theCallbackFiresOncePerNewSecret() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        _ = try fixture.copy(secret, at: base.addingTimeInterval(10), context: browser)
        #expect(fixture.parked.all.count == 1)
    }

    @Test func undoingKeepsSessionsAndTimesConsistent() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy("let x = 1", at: base, context: browser)
        _ = try fixture.copy(secret, at: base.addingTimeInterval(30), context: browser)
        _ = try fixture.copy(secret, at: base.addingTimeInterval(90), context: browser)
        _ = try fixture.copy("let y = 2", at: base.addingTimeInterval(120), context: browser)
        try fixture.parker.markNotSecret(id: try #require(try fixture.parker.pending().first).id)

        let times = try fixture.database.read {
            try $0.query(
                "SELECT first_seen_at, last_copied_at FROM contents WHERE text = ?", [.text(secret)]
            ) {
                ($0.double(0), $0.double(1))
            }
        }
        #expect(times.first?.0 == base.addingTimeInterval(30).timeIntervalSince1970)
        #expect(times.first?.1 == base.addingTimeInterval(90).timeIntervalSince1970)
        let dangling = try fixture.database.read {
            try $0.query("SELECT count(*) FROM copy_events WHERE session_id IS NULL") { $0.int(0) }
                .first ?? 0
        }
        #expect(dangling == 0)
        #expect(try fixture.events(text: secret) == 2)
    }

    @Test func aPlaceholderSharedWithAnotherSecretIsLeftAlone() async throws {
        let fixture = try Fixture()
        // Two different keys copied in the same second from the same page share one label.
        let other = "sk-ant-api03-" + String(repeating: "Zz9yY8xX7w", count: 8)
        _ = try fixture.copy(secret, at: base, context: browser)
        _ = try fixture.copy(other, at: base, context: browser)
        let all = try fixture.parker.pending()
        #expect(all.count == 2)
        #expect(all[0].contentID == all[1].contentID)

        try fixture.parker.markNotSecret(id: all[0].id)
        #expect(try fixture.parker.pending().count == 1)
        let placeholders = try fixture.database.read {
            try $0.query("SELECT count(*) FROM contents WHERE kind = 'secret'") { $0.int(0) }.first
                ?? 0
        }
        #expect(placeholders == 1)
        #expect(try fixture.events(text: secret) == 1)
    }

    // MARK: - Marks and pasteboards

    private struct Marks: Equatable {
        var pinned: Bool
        var starred: Bool
        var feedback: Int64
        var pastes: Int64
    }

    private func marks(of contentID: Int64, in fixture: Fixture) throws -> Marks? {
        try fixture.database.read {
            try $0.query(
                """
                SELECT pinned, starred, feedback,
                    (SELECT count(*) FROM paste_events WHERE content_id = contents.id)
                FROM contents WHERE id = ?
                """, [.int(contentID)]
            ) {
                Marks(
                    pinned: $0.int(0) == 1, starred: $0.int(1) == 1, feedback: $0.int(2),
                    pastes: $0.int(3))
            }.first
        }
    }

    private func contentID(of text: String, in fixture: Fixture) throws -> Int64 {
        try #require(
            try fixture.database.read {
                try $0.query("SELECT id FROM contents WHERE text = ?", [.text(text)]) { $0.int(0) }
            }.first)
    }

    private func addPaste(of contentID: Int64, in fixture: Fixture) throws {
        try fixture.database.write {
            try $0.execute(
                "INSERT INTO paste_events (content_id, pasted_at) VALUES (?, ?)",
                [.int(contentID), SQLValue(base)])
        }
    }

    @Test func undoingKeepsMarksFeedbackAndPastes() throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        let parked = try #require(try fixture.parker.pending().first)
        let placeholder = try #require(parked.contentID)
        let actions = ItemActions(database: fixture.database)
        try actions.setPinned(true, contentID: placeholder)
        try actions.setStarred(true, contentID: placeholder)
        try actions.moreLikeThis(contentID: placeholder)
        try addPaste(of: placeholder, in: fixture)

        try fixture.parker.markNotSecret(id: parked.id)

        let id = try contentID(of: secret, in: fixture)
        #expect(
            try marks(of: id, in: fixture)
                == Marks(pinned: true, starred: true, feedback: 1, pastes: 1))
        #expect(try actions.events(contentID: id).map(\.action) == [.pin, .star, .more])
    }

    @Test func undoingKeepsPasteboardsWithShortcutAndOrder() throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        let parked = try #require(try fixture.parker.pending().first)
        let placeholder = try #require(parked.contentID)
        let boards = PasteboardStore(database: fixture.database)
        let work = try boards.create(name: "Work")
        let home = try boards.create(name: "Home")
        for (offset, text) in ["older", "newer"].enumerated() {
            let id = try fixture.store.record(text: text, copiedAt: base).contentID
            try boards.add(
                contentID: id, to: work.id, now: base.addingTimeInterval(Double(offset) * 20))
        }
        try boards.add(contentID: placeholder, to: work.id, now: base.addingTimeInterval(10))
        try boards.setShortcut("key", contentID: placeholder, in: work.id)
        try boards.add(contentID: placeholder, to: home.id, now: base)

        try fixture.parker.markNotSecret(id: parked.id)

        let entries = try boards.entries(in: work.id)
        #expect(entries.map(\.text) == ["newer", secret, "older"])
        #expect(entries.map(\.shortcut) == [nil, "key", nil])
        #expect(try boards.entry(forShortcut: "key")?.text == secret)
        #expect(try boards.entries(in: home.id).map(\.text) == [secret])
    }

    /// The text can be a normal entry already, from before the detector knew the key format.
    @Test func undoingMergesWithAnEntryThatHasTheTextAlready() throws {
        let fixture = try Fixture()
        let normal = try fixture.store.record(text: secret, copiedAt: base).contentID
        _ = try fixture.copy(secret, at: base.addingTimeInterval(60), context: browser)
        let parked = try #require(try fixture.parker.pending().first)
        let placeholder = try #require(parked.contentID)
        let actions = ItemActions(database: fixture.database)
        try actions.setPinned(true, contentID: normal)
        try actions.setStarred(true, contentID: placeholder)
        for id in [normal, placeholder] {
            for _ in 0..<2 { try actions.moreLikeThis(contentID: id) }
            try addPaste(of: id, in: fixture)
        }
        let boards = PasteboardStore(database: fixture.database)
        // Shared by both, with a shortcut on the placeholder, on both, and only one of them in it.
        let one = try boards.create(name: "One")
        let both = try boards.create(name: "Both")
        let only = try boards.create(name: "Only")
        for board in [one, both] {
            try boards.add(contentID: normal, to: board.id, now: base)
            try boards.add(contentID: placeholder, to: board.id, now: base.addingTimeInterval(5))
        }
        try boards.add(contentID: placeholder, to: only.id, now: base)
        try boards.setShortcut("one", contentID: placeholder, in: one.id)
        try boards.setShortcut("mine", contentID: normal, in: both.id)
        try boards.setShortcut("other", contentID: placeholder, in: both.id)

        try fixture.parker.markNotSecret(id: parked.id)

        #expect(try fixture.contents().map(\.text) == [secret])
        #expect(
            try marks(of: normal, in: fixture)
                == Marks(
                    pinned: true, starred: true, feedback: Int64(ItemActions.feedbackLimit),
                    pastes: 2))
        #expect(try fixture.events(text: secret) == 2)
        for (board, shortcut) in [(one, "one"), (both, "mine"), (only, nil)] {
            let entries = try boards.entries(in: board.id)
            #expect(entries.map(\.contentID) == [normal], "\(board.name)")
            #expect(entries.map(\.shortcut) == [shortcut], "\(board.name)")
            #expect(entries.map(\.addedAt) == [base], "\(board.name)")
        }
    }

    @Test func aSharedPlaceholderKeepsItsMarksAndPasteboards() throws {
        let fixture = try Fixture()
        let other = "sk-ant-api03-" + String(repeating: "Zz9yY8xX7w", count: 8)
        _ = try fixture.copy(secret, at: base, context: browser)
        _ = try fixture.copy(other, at: base, context: browser)
        let parked = try #require(try fixture.parker.pending().first)
        let placeholder = try #require(parked.contentID)
        let actions = ItemActions(database: fixture.database)
        try actions.setPinned(true, contentID: placeholder)
        try actions.setStarred(true, contentID: placeholder)
        let boards = PasteboardStore(database: fixture.database)
        let work = try boards.create(name: "Work")
        try boards.add(contentID: placeholder, to: work.id, now: base)
        try boards.setShortcut("key", contentID: placeholder, in: work.id)
        let before = try boards.entries(in: work.id)

        try fixture.parker.markNotSecret(id: parked.id)

        #expect(try boards.entries(in: work.id) == before)
        #expect(
            try marks(of: placeholder, in: fixture)
                == Marks(pinned: true, starred: true, feedback: 0, pastes: 0))
    }

    @Test func aCopyWaitingForTheLockIsNotParkedAfterTheException() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        try fixture.parker.markNotSecret(id: try #require(try fixture.parker.pending().first).id)
        // What the pipeline would do after it checked the exception too early.
        fixture.parker.handle(
            secret: secret, context: browser, copiedAt: base.addingTimeInterval(1))
        #expect(try fixture.parker.pending().isEmpty)
        #expect(fixture.vault.parkedCount == 0)
    }

    @Test func aFailedKeychainDeleteIsFinishedLater() async throws {
        let fixture = try Fixture()
        _ = try fixture.copy(secret, at: base, context: browser)
        let id = try #require(try fixture.parker.pending().first).id
        fixture.vault.failDelete = true
        try fixture.parker.markNotSecret(id: id)
        #expect(fixture.vault.parkedCount == 1)
        #expect(try fixture.parker.pending().isEmpty)

        fixture.vault.failDelete = false
        _ = try fixture.parker.reconcile()
        #expect(fixture.vault.parkedCount == 0)
    }

    @Test func anExceptionAddedByHandStoresTheTextAsANormalEntry() throws {
        let fixture = try Fixture()
        #expect(try fixture.parker.addException(text: "  \(secret)\n"))

        _ = try fixture.copy(secret, at: base, context: browser)

        let contents = try fixture.contents()
        #expect(contents.map(\.text) == [secret])
        #expect(contents.first?.kind != ContentKind.secret.rawValue)
        #expect(fixture.vault.parkedCount == 0)
        #expect(try fixture.parker.pending().isEmpty)
    }

    @Test func theListShowsAPlaceholderAndNeverTheText() throws {
        let fixture = try Fixture()
        try fixture.parker.addException(text: secret)
        let listed = try fixture.parker.exceptions()
        #expect(listed.count == 1)
        #expect(!listed[0].label.contains(secret))
        let stored = try fixture.database.read {
            try $0.query("SELECT fingerprint, label FROM secret_exceptions") {
                $0.text(0) + $0.text(1)
            }
        }
        #expect(stored.allSatisfy { !$0.contains(secret) })
    }

    @Test func anEmptyOrKnownExceptionIsNotAddedAgain() throws {
        let fixture = try Fixture()
        #expect(try !fixture.parker.addException(text: " \n "))
        #expect(try fixture.parker.addException(text: secret))
        #expect(try !fixture.parker.addException(text: secret))
        #expect(try fixture.parker.exceptions().count == 1)
    }

    @Test func removingAHandAddedExceptionParksTheTextAgain() throws {
        let fixture = try Fixture()
        try fixture.parker.addException(text: secret)
        try fixture.parker.removeException(
            id: try #require(try fixture.parker.exceptions().first).id)

        _ = try fixture.copy(secret, at: base, context: browser)

        #expect(try fixture.parker.pending().count == 1)
    }
}
