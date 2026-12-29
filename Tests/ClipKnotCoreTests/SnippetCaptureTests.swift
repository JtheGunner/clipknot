import Foundation
import Testing

@testable import ClipKnotCore

private final class ErrorCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var errors: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

@Suite struct SnippetCaptureTests {
    private static let sql = "SELECT id, name FROM users WHERE active = 1 ORDER BY name;"
    private static let secretShell =
        "DB_PASSWORD=hunter2hunter2 ./scripts/test.sh --filter Core"
    private static let plainText = "public.utf8-plain-text"
    private static let phpClass = "class User extends Model\n{\n    \(indentedPHPMethod)\n}"
    private static let indentedPHPMethod = phpMethod.replacingOccurrences(of: "\n", with: "\n    ")
    private static let phpMethod =
        "public function name(): string\n{\n    return $this->name ?? 'Guest';\n}"
    private static let phpFile =
        "<?php\n\nnamespace App\\Models;\n\nuse App\\Support\\Foo;\n\nclass User\n{\n}"
    private static let secretPHP =
        "<?php\n\n$password = 'hunter2hunter2';\n$this->connect($password);"
    /// An anonymiser that lets the value through simulates a redaction that missed a secret.
    private static let lenientAnonymizer = SnippetAnonymizer(
        detector: SecretDetector(allowedHashes: [ContentHashing.exactHash("hunter2hunter2")]))

    private struct Fixture {
        let temp: TemporaryDatabase
        let database: Database
        let snippets: SnippetStore
        let counter = ErrorCounter()
        let pipeline: CapturePipeline

        init(
            snippetControl: SnippetCaptureControl = SnippetCaptureControl(),
            control: CaptureControl = CaptureControl(),
            anonymizer: SnippetAnonymizer = SnippetAnonymizer()
        ) throws {
            temp = try TemporaryDatabase()
            database = try temp.open()
            snippets = SnippetStore(database: database)
            let counter = self.counter
            pipeline = CapturePipeline(
                store: ContentStore(database: database), control: control,
                snippets: SnippetCapture(
                    store: snippets, control: snippetControl, anonymizer: anonymizer,
                    onError: { _ in counter.add() }))
        }

        func copy(
            _ text: String, types: Set<String> = [SnippetCaptureTests.plainText],
            app: CopyContext = CopyContext(appBundleID: "com.example.terminal", appName: "Terminal")
        ) throws -> CaptureOutcome {
            try pipeline.process(
                PasteboardSnapshot(changeCount: 1, types: types, text: text), source: app)
        }
    }

    private func expectRecorded(_ outcome: CaptureOutcome) {
        guard case .recorded = outcome else {
            Issue.record("expected recorded, got \(outcome)")
            return
        }
    }

    @Test func codeCopyBecomesASnippetAndAHistoryEntry() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        expectRecorded(try fixture.copy(Self.sql))
        let stored = try fixture.snippets.list(limit: 10)
        #expect(stored.count == 1)
        #expect(stored.first?.text == Self.sql)
        #expect(stored.first?.language == .sql)
        #expect(stored.first?.origin == .auto)
        #expect(stored.first?.appName == "Terminal")
    }

    @Test func copyingTheSameCodeAgainBumpsTheSnippet() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.copy(Self.sql)
        _ = try fixture.copy(Self.sql)
        let stored = try fixture.snippets.list(limit: 10)
        #expect(stored.count == 1)
        #expect(stored.first?.copyCount == 2)
    }

    @Test func proseIsNotStoredAsASnippetButStaysInTheClipboard() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        expectRecorded(try fixture.copy("Let us meet tomorrow at noon to talk about the plan."))
        #expect(try fixture.snippets.count() == 0)
    }

    @Test(arguments: NewLanguageExamples.captured)
    func codeInAReleasedLanguageIsCaptured(example: LanguageExample) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }

        _ = try fixture.copy(example.text)

        let stored = try fixture.snippets.list(limit: 10)
        #expect(stored.map(\.text) == [example.text])
        #expect(stored.map(\.language) == [example.language])
        #expect(stored.map(\.origin) == [.auto])
        #expect(fixture.counter.errors == 0)
    }

    @Test(arguments: NewLanguageExamples.notCaptured)
    func singleLinesAndOtherLanguagesAreNotCaptured(example: LanguageExample) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }

        _ = try fixture.copy(example.text)

        #expect(try fixture.snippets.count() == 0)
        #expect(fixture.counter.errors == 0)
    }

    @Test(arguments: [phpClass, phpMethod, phpFile])
    func copiedPHPBecomesAPHPSnippet(text: String) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }

        expectRecorded(try fixture.copy(text))

        let stored = try fixture.snippets.list(limit: 10)
        #expect(stored.map(\.text) == [text])
        #expect(stored.map(\.language) == [.php])
    }

    @Test func onlyIdenticalPHPCountsAsAnotherCopy() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let renamed = Self.phpMethod.replacingOccurrences(of: "'Guest'", with: "'Visitor'")

        _ = try fixture.copy(Self.phpMethod)
        _ = try fixture.copy(Self.phpMethod)
        _ = try fixture.copy(renamed)

        let stored = try fixture.snippets.list(limit: 10)
        let counts = Dictionary(uniqueKeysWithValues: stored.map { ($0.text, $0.copyCount) })
        #expect(counts == [Self.phpMethod: 2, renamed: 1])
    }

    @Test func aSecretInPHPIsStoredAnonymised() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }

        #expect(try fixture.copy(Self.secretPHP) == .skipped(.secret))

        let stored = try fixture.snippets.list(limit: 10)
        #expect(stored.map(\.language) == [.php])
        #expect(stored.first?.text.contains("<VALUE>") == true)
        #expect(stored.first?.text.contains("hunter2") == false)
        #expect(try fixture.snippets.search("hunter2", limit: 10).isEmpty)
        #expect(fixture.counter.errors == 0)
    }

    @Test func phpWithAResidualSecretIsDropped() throws {
        let fixture = try Fixture(anonymizer: Self.lenientAnonymizer)
        defer { fixture.temp.remove() }
        // Only the residual check knows a password in a command line.
        let text = "<?php\n\nexec('mysql -phunter2hunter2 demo');\n$this->finish();"

        #expect(try fixture.copy(text) == .skipped(.secret))

        #expect(try fixture.snippets.count() == 0)
        #expect(fixture.counter.errors == 1)
    }

    /// The secret detection leaves a plain word alone, so the anonymiser would keep it.
    @Test(arguments: [
        "<?php\n\nreturn ['password' => 'geheim'];",
        "<?php\n\ndefine('DB_PASSWORD', 'geheim');",
        "import SwiftUI\n\nstruct Card: View {\n    let password: String = \"geheim\"\n}",
        // A recognised secret next to one that is not.
        secretPHP + "\n$options = ['api_key' => 'geheim'];",
    ])
    func codeWithAnUnrecognisedCredentialIsNotCaptured(text: String) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }

        _ = try fixture.copy(text)

        #expect(try fixture.snippets.count() == 0)
        #expect(fixture.counter.errors == 0)
    }

    @Test(arguments: [
        "<?php\n\nreturn ['password' => 'Ab3xyz9q'];",
        "import SwiftUI\n\nstruct Card: View {\n    let password: String = \"Ab3xyz9q\"\n}",
        secretPHP + "\n$options = ['api_key' => 'Ab3xyz9q'];",
    ])
    func aCredentialBehindAnyOperatorIsStoredAnonymised(text: String) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }

        #expect(try fixture.copy(text) == .skipped(.secret))

        let stored = try fixture.snippets.list(limit: 10)
        #expect(stored.count == 1)
        #expect(stored.first?.text.contains("<VALUE>") == true)
        #expect(stored.first?.text.contains("Ab3xyz9q") == false)
        #expect(stored.first?.text.contains("hunter2") == false)
        #expect(fixture.counter.errors == 0)
    }

    @Test func deletedPHPIsNotCapturedAgain() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.copy(Self.phpClass)
        let id = try #require(try fixture.snippets.list(limit: 1).first?.id)
        #expect(try fixture.snippets.delete(id: id))

        _ = try fixture.copy(Self.phpClass)

        #expect(try fixture.snippets.count() == 0)
    }

    @Test func secretBearingCodeIsStoredAnonymisedAndSkippedInTheClipboard() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        #expect(try fixture.copy(Self.secretShell) == .skipped(.secret))
        let stored = try fixture.snippets.list(limit: 10)
        #expect(stored.count == 1)
        #expect(stored.first?.text.contains("<VALUE>") == true)
        #expect(stored.first?.text.contains("hunter2hunter2") == false)
        #expect(fixture.counter.errors == 0)

        let searchTexts = try fixture.database.read { connection in
            try connection.query("SELECT search_text FROM snippets") { $0.text(0) }
        }
        #expect(searchTexts.count == 1)
        #expect(searchTexts.allSatisfy { !$0.contains("hunter2") })
        #expect(try fixture.snippets.search("hunter2", limit: 10).isEmpty)
    }

    @Test func aSnippetWithAResidualSecretIsDroppedAndTheClipboardContinues() throws {
        let fixture = try Fixture(anonymizer: Self.lenientAnonymizer)
        defer { fixture.temp.remove() }
        #expect(try fixture.copy(Self.secretShell) == .skipped(.secret))
        #expect(try fixture.snippets.count() == 0)
        let indexed = try fixture.database.read { connection in
            try connection.query("SELECT count(*) FROM snippets_fts") { $0.int(0) }
        }
        #expect(indexed == [0])
        #expect(fixture.counter.errors == 1)
    }

    @Test func aCodeCopyOverTheSizeCapIsNotASnippetButStaysInTheClipboard() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let huge = String(repeating: "git status\n", count: 20_000)
        expectRecorded(try fixture.copy(huge))
        #expect(try fixture.snippets.count() == 0)
    }

    @Test func aCorruptSnippetSettingFallsBackToCollectionOff() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let settings = SettingsStore(database: try temp.open())
        try settings.set("maybe", for: "snippets.captureEnabled")
        let reported = ErrorCounter()
        let control = SnippetCaptureControl.loadOrDisabled(
            settings: settings, onError: { _ in reported.add() })
        #expect(!control.isEnabled)
        #expect(reported.errors == 1)
    }

    @Test func nothingIsCapturedWhenPaused() throws {
        let fixture = try Fixture(control: CaptureControl(paused: true))
        defer { fixture.temp.remove() }
        #expect(try fixture.copy(Self.sql) == .skipped(.paused))
        #expect(try fixture.snippets.count() == 0)
    }

    @Test func nothingIsStoredWhenPausedAfterTheSnippetWasJudged() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let snippets = SnippetStore(database: try temp.open())
        let capture = SnippetCapture(
            store: snippets, control: SnippetCaptureControl(), onError: { _ in })
        let control = CaptureControl()
        let generation = control.pauseGeneration
        // The pause arrives after the text was anonymised and judged, right before the write.
        capture.capture(
            text: Self.sql, context: CopyContext(), at: Date(),
            shouldStore: {
                try? control.setPaused(true)
                return !control.isPaused && control.pauseGeneration == generation
            })
        #expect(try snippets.count() == 0)
    }

    @Test func nothingIsCapturedFromABlockedApp() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let blocked = CopyContext(appBundleID: "com.1password.1password", appName: "1Password")
        #expect(try fixture.copy(Self.sql, app: blocked) == .skipped(.blockedApp))
        #expect(try fixture.snippets.count() == 0)
    }

    @Test func nothingIsCapturedFromAnAppTheUserIgnores() throws {
        let fixture = try Fixture(
            control: CaptureControl(rules: IgnoreRules(apps: ["com.example.terminal"])))
        defer { fixture.temp.remove() }
        #expect(try fixture.copy(Self.sql) == .skipped(.blockedApp))
        #expect(try fixture.snippets.count() == 0)
    }

    @Test(arguments: [
        ("org.nspasteboard.ConcealedType", SkipReason.concealed),
        (OwnCopyWriter.markerType, SkipReason.ownCopy),
        ("org.nspasteboard.TransientType", SkipReason.transient),
    ])
    func nothingIsCapturedForMarkedCopies(marker: String, reason: SkipReason) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        #expect(try fixture.copy(Self.sql, types: [Self.plainText, marker]) == .skipped(reason))
        #expect(try fixture.snippets.count() == 0)
    }

    @Test func nothingIsCapturedWhenAnIgnoreRuleMatches() throws {
        let fixture = try Fixture(
            control: CaptureControl(rules: IgnoreRules(patterns: ["^SELECT"])))
        defer { fixture.temp.remove() }
        #expect(try fixture.copy(Self.sql) == .skipped(.ignoredByRule))
        #expect(try fixture.snippets.count() == 0)
    }

    @Test func nothingIsCapturedWhenSwitchedOff() throws {
        let fixture = try Fixture(snippetControl: SnippetCaptureControl(enabled: false))
        defer { fixture.temp.remove() }
        expectRecorded(try fixture.copy(Self.sql))
        #expect(try fixture.snippets.count() == 0)
    }

    @Test func aDeletedSnippetIsNotCapturedAgain() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        _ = try fixture.copy(Self.sql)
        let id = try #require(try fixture.snippets.list(limit: 1).first?.id)
        #expect(try fixture.snippets.delete(id: id))
        _ = try fixture.copy(Self.sql)
        #expect(try fixture.snippets.count() == 0)
    }

    @Test func aSnippetStoreFailureDoesNotBlockTheClipboard() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try fixture.database.write { try $0.execute("DROP TABLE snippets") }
        expectRecorded(try fixture.copy(Self.sql))
        #expect(fixture.counter.errors == 1)
    }

    @Test func controlPersistsAndRejectsCorruptValues() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let settings = SettingsStore(database: try temp.open())

        let first = try SnippetCaptureControl(settings: settings)
        #expect(first.isEnabled)
        try first.setEnabled(false)
        #expect(!first.isEnabled)
        #expect(try SnippetCaptureControl(settings: settings).isEnabled == false)
        try first.setEnabled(true)
        #expect(try SnippetCaptureControl(settings: settings).isEnabled)

        try settings.set("maybe", for: "snippets.captureEnabled")
        #expect(throws: CaptureControlError.corruptSetting("snippets.captureEnabled")) {
            _ = try SnippetCaptureControl(settings: settings)
        }
    }

    @Test func aFailedSaveKeepsTheCurrentState() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let control = try SnippetCaptureControl(settings: SettingsStore(database: database))
        try database.write { try $0.execute("DROP TABLE settings") }
        #expect(throws: (any Error).self) { try control.setEnabled(false) }
        #expect(control.isEnabled)
    }
}
