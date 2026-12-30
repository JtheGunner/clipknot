import Foundation
import Testing

@testable import ClipKnotCore

/// Cleaning what earlier versions stored: a placeholder followed by the rest of the value.
@Suite struct SnippetRemainderCleanupTests {
    private static let leftOver = "DB_PASSWORD=\"<VALUE> correct horse\" ./run.sh"
    private static let clean = "DB_PASSWORD=\"<VALUE>\" ./run.sh"

    private struct Fixture {
        let temp: TemporaryDatabase
        let database: Database
        let snippets: SnippetStore
        let anonymizer = SnippetAnonymizer()
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        init() throws {
            temp = try TemporaryDatabase()
            database = try temp.open()
            snippets = SnippetStore(database: database)
        }

        /// Stores `text` as it is, the way an earlier version left it.
        @discardableResult
        func store(
            _ text: String, language: SnippetLanguage = .shell, after seconds: Double = 0
        ) throws -> Int64 {
            let outcome = try snippets.add(
                text: text, language: language, origin: .auto, appName: nil,
                at: start.addingTimeInterval(seconds))
            switch outcome {
            case .inserted(let id), .bumped(let id), .unchanged(let id): return id
            case .rejected:
                Issue.record("rejected")
                return 0
            }
        }

        func affected() throws -> Int {
            try snippets.countSnippetsWithRemainders(using: anonymizer)
        }

        @discardableResult
        func cleanUp() throws -> SnippetRemainderReport {
            try snippets.removeRemainders(using: anonymizer)
        }

        func hashes() throws -> [String] {
            try database.read { connection in
                try connection.query("SELECT hash FROM snippet_variants") { $0.text(0) }
            }
        }
    }

    /// macOS replaced typed quotes, and earlier versions did not read a password in those.
    @Test func aValueInTypographicQuotesIsCleaned() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try fixture.store("DB_PASSWORD=“Fake0 pass phrase” ./run.sh")
        try fixture.store("DB_PASSWORD=„<VALUE> pass phrase“ ./other --flag")
        #expect(try fixture.affected() == 2)

        #expect(try fixture.cleanUp() == SnippetRemainderReport(cleaned: 2, needingReview: 0))

        let texts = try fixture.database.read { connection in
            try connection.query("SELECT text FROM snippet_variants ORDER BY id") { $0.text(0) }
        }
        #expect(
            texts == ["DB_PASSWORD=“<VALUE>” ./run.sh", "DB_PASSWORD=„<VALUE>“ ./other --flag"])
        #expect(try fixture.affected() == 0)
    }

    @Test(arguments: [
        ("DB_PASSWORD=“Fake0passphrase”Rest9 ./run.sh", "DB_PASSWORD=“<VALUE>” ./run.sh"),
        ("mysql -p“Fake0 pass phrase” db", "mysql -p“<VALUE>” db"),
        ("bash -c “X_TOKEN=‘Fake0 pass phrase’; ls”", "bash -c “X_TOKEN=‘<VALUE>’; ls”"),
        ("x=“abc\nDB_PASSWORD=Fake0passphrase", "x=“abc\nDB_PASSWORD=Fake0passphrase"),
        ("x=“a „b“ „c“\nDB_PASSWORD=Fake0passphrase", "x=“a „b“ „c“\nDB_PASSWORD=Fake0passphrase"),
    ])
    func cleaningCoversWhatTouchesTypographicQuotes(text: String, expected: String) {
        #expect(SnippetAnonymizer().removingRemainders(from: text) == expected)
    }

    /// Earlier versions took the opening quote for a part of the first word and replaced only that.
    @Test(arguments: [
        ("DB_PASSWORD=<VALUE> battery staple” ./run.sh", "DB_PASSWORD=<VALUE> ./run.sh"),
        ("DB_PASSWORD=<VALUE> battery staple“ ./run.sh", "DB_PASSWORD=<VALUE> ./run.sh"),
        ("password=<VALUE> it’s staple’ x", "password=<VALUE> x"),
        ("mysql -p<VALUE> pass phrase” db", "mysql -p<VALUE> db"),
        ("A=<VALUE> B=<TOKEN> pass phrase» db", "A=<VALUE> B=<TOKEN> db"),
        ("DB_PASSWORD=<VALUE> pass phrase” echo “x y”", "DB_PASSWORD=<VALUE> echo “x y”"),
        ("echo “a b”; DB_PASSWORD=<VALUE> pass phrase” ls", "echo “a b”; DB_PASSWORD=<VALUE> ls"),
        ("echo “a\nb”\nDB_PASSWORD=<VALUE> pass phrase” ls", "echo “a\nb”\nDB_PASSWORD=<VALUE> ls"),
        ("bash -c “DB_PASSWORD=<VALUE> pass phrase’ ls”", "bash -c “DB_PASSWORD=<VALUE> ls”"),
        // Another placeholder in the rest.
        ("DB_PASSWORD=<VALUE> battery <TOKEN>” ls", "DB_PASSWORD=<VALUE> ls"),
        ("DB_PASSWORD=<VALUE> battery <TOKEN> staple” ls", "DB_PASSWORD=<VALUE> ls"),
        // What is glued to the closing quote belongs to the value.
        ("DB_PASSWORD=<VALUE> pass phrase”tail ls", "DB_PASSWORD=<VALUE> ls"),
        ("DB_PASSWORD=<VALUE> pass phrase”tail; ls", "DB_PASSWORD=<VALUE>; ls"),
        // The value ends with a punctuation mark or a blank.
        ("DB_PASSWORD=<VALUE> pass phrase;” ls", "DB_PASSWORD=<VALUE> ls"),
        ("DB_PASSWORD=<VALUE> pass phrase=”", "DB_PASSWORD=<VALUE>"),
        ("DB_PASSWORD=<VALUE> pass phrase ” ls", "DB_PASSWORD=<VALUE> ls"),
        ("DB_PASSWORD=<VALUE> pass phrase,“ ls", "DB_PASSWORD=<VALUE> ls"),
    ])
    func theRestInFrontOfALoneClosingQuoteIsCleaned(text: String, expected: String) {
        #expect(SnippetAnonymizer().removingRemainders(from: text) == expected)
        #expect(
            SnippetAnonymizer().removingRemainders(
                from: text.lowercased(), ignoringPlaceholderCase: true) == expected.lowercased())
    }

    @Test(arguments: [
        "DB_PASSWORD=<VALUE> ./run.sh “x y” ‘z’", "bash -c “DB_PASSWORD=<VALUE> ./run.sh”",
        "say „DB_PASSWORD=<VALUE> ./run.sh“ now", "DB_PASSWORD=<VALUE> don’t",
        "DB_PASSWORD=<VALUE>\necho staple”", "DB_PASSWORD=“<VALUE>” ./run.sh", "echo staple”",
        "DB_PASSWORD=<VALUE> echo x=“y z”",
        "DB_PASSWORD=<VALUE> echo “ y z”", "DB_PASSWORD=<VALUE> echo a“b c”",
        // Opened on an earlier line.
        "bash -c “export A=1\nDB_PASSWORD=<VALUE> ./run.sh”",
        "x „a\n\nDB_PASSWORD=<VALUE> ./run.sh“ y",
        // An apostrophe at the end of a word.
        "password=<VALUE> before the users’ login",
        "DB_PASSWORD=<VALUE> echo x=“ y”", "DB_PASSWORD=<VALUE> echo „a“b",
        "DB_PASSWORD=<VALUE> echo ”y z”",
    ])
    func textBehindAPlaceholderStaysWithoutALoneClosingQuote(text: String) {
        #expect(SnippetAnonymizer().removingRemainders(from: text) == text)
    }

    @Test(arguments: [
        "DB_PASSWORD=\"Fake0 pass phrase\" ./run.sh", "echo “hello world”",
        "echo “x y”; DB_PASSWORD=Fake0passphrase",
    ])
    func cleaningLeavesValuesOutsideTypographicQuotes(text: String) {
        #expect(SnippetAnonymizer().removingRemainders(from: text) == text)
    }

    /// macOS replaced a typed `--` as well, and earlier versions did not read an option behind `—`.
    @Test(arguments: [
        ("tool —password Fake0passphrase x", "tool —password <VALUE> x"),
        ("tool —password \"Fake0 pass phrase\" x", "tool —password \"<VALUE>\" x"),
        ("tool —password 'Fake0 pass phrase' x", "tool —password '<VALUE>' x"),
        ("tool —password “Fake0 pass phrase” x", "tool —password “<VALUE>” x"),
        ("tool —password “Fake0 \"it's\" phrase” x", "tool —password “<VALUE>” x"),
        ("tool —password=Fake0passphrase x", "tool —password=<VALUE> x"),
        ("tool —password=\"Fake0 pass phrase\" x", "tool —password=\"<VALUE>\" x"),
        ("tool —password=“Fake0 pass phrase” x", "tool —password=“<VALUE>” x"),
        ("tool —password $'Fake0passphrase' x", "tool —password $'<VALUE>' x"),
        ("tool —password \\\n  Fake0passphrase", "tool —password \\\n  <VALUE>"),
        ("mysql —password=Ab1!xy db", "mysql —password=<VALUE> db"),
        ("mysql —password='Ab1!xy' db", "mysql —password='<VALUE>' db"),
        ("curl —user admin:Ab1!xy url", "curl —user admin:<VALUE> url"),
        ("curl —user=\"admin:Ab1!xy\" url", "curl —user=\"admin:<VALUE>\" url"),
        ("curl —user “admin:Ab1!xy” url", "curl —user “admin:<VALUE>” url"),
        (
            "curl —proxy-user p:Ab1!xy —user admin:Cd2!zw url",
            "curl —proxy-user p:<VALUE> —user admin:<VALUE> url"
        ),
        // A known key within the value.
        (
            "tool —password ab,AKIAQWERTYUIOPAS1234,cd x",
            "tool —password <VALUE><AWS_ACCESS_KEY_ID><VALUE> x"
        ),
        // Only the value behind the option goes.
        (
            "DB_PASSWORD=Fake0passphrase tool —password Fake1passphrase",
            "DB_PASSWORD=Fake0passphrase tool —password <VALUE>"
        ),
        (
            "tool --password Fake0passphrase; tool —password Fake1passphrase",
            "tool --password Fake0passphrase; tool —password <VALUE>"
        ),
    ])
    func aValueBehindAnOptionWithAnEmDashIsCleaned(text: String, expected: String) {
        let anonymizer = SnippetAnonymizer()
        #expect(anonymizer.removingRemainders(from: text) == expected)
        #expect(anonymizer.removingRemainders(from: expected) == expected)
    }

    @Test(arguments: [
        "tool --password Fake0passphrase x", "tool --password \"Fake0 pass phrase\" x",
        "Login — password vergessen", "Login —password vergessen",
        "tool —password \"$DB_PASSWORD\" x", "tool —password; DB_PASSWORD=Fake0passphrase",
        "tool —api-key=Fake0passphrase", "tool —user token:Fake0passphrase",
        "tool –password \"Fake0 pass phrase\" x", "word—password=Fake0passphrase x",
    ])
    func cleaningLeavesWhatStandsBehindNoSuchOption(text: String) {
        #expect(SnippetAnonymizer().removingRemainders(from: text) == text)
    }

    @Test func aStoredValueBehindAnEmDashIsCleaned() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store("tool —password \"Fake0 pass phrase\" x")
        _ = try fixture.snippets.setComment(id: id, comment: "curl —user me:Ab1!xy url")
        _ = try fixture.snippets.setTopic(id: id, topic: "tool —password Fake0passphrase")
        #expect(try fixture.affected() == 1)

        #expect(try fixture.cleanUp() == SnippetRemainderReport(cleaned: 1, needingReview: 0))

        let snippet = try #require(try fixture.snippets.snippet(id: id))
        #expect(snippet.text == "tool —password \"<VALUE>\" x")
        #expect(snippet.comment == "curl —user me:<VALUE> url")
        #expect(snippet.topicOverride == "tool —password <value>")
        #expect(try fixture.affected() == 0)
    }

    @Test func countingChangesNothing() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store(Self.leftOver)
        try fixture.store("ls -la /tmp")

        #expect(try fixture.affected() == 1)
        #expect(try fixture.snippets.snippet(id: id)?.text == Self.leftOver)
    }

    @Test func cleansTextCommentTopicAndSearchText() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store(Self.leftOver)
        _ = try fixture.snippets.setComment(id: id, comment: "password=<VALUE>;staple")
        _ = try fixture.snippets.setTopic(id: id, topic: "password=<VALUE>;battery")

        let report = try fixture.cleanUp()

        #expect(report == SnippetRemainderReport(cleaned: 1, needingReview: 0))
        let snippet = try #require(try fixture.snippets.snippet(id: id))
        #expect(snippet.text == Self.clean)
        #expect(snippet.comment == "password=<VALUE>")
        #expect(snippet.topicOverride == "password=<value>")
        #expect(snippet.shapeHash == SnippetShape.hash(of: Self.clean, language: .shell))
        #expect(try fixture.hashes() == [ContentHashing.canonicalHash(Self.clean)])
        for word in ["horse", "staple", "battery"] {
            #expect(!snippet.searchText.contains(word))
            #expect(try fixture.snippets.search(word, limit: 10).isEmpty)
        }
        #expect(try fixture.affected() == 0)
        #expect(try fixture.cleanUp() == SnippetRemainderReport(cleaned: 0, needingReview: 0))
    }

    @Test func aSnippetWithOnlyACommentRemainderIsCounted() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store("ls -la /tmp")
        _ = try fixture.snippets.setComment(id: id, comment: "password=<VALUE>;staple")

        #expect(try fixture.affected() == 1)
        #expect(try fixture.cleanUp().cleaned == 1)
        let snippet = try #require(try fixture.snippets.snippet(id: id))
        #expect(snippet.comment == "password=<VALUE>")
        #expect(snippet.text == "ls -la /tmp")
    }

    @Test func variantsThatBecomeIdenticalAreMerged() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let first = "export DB_PASSWORD=\"<VALUE> correct horse\""
        let second = "export DB_PASSWORD=\"<VALUE> battery staple\""
        let merged = "export DB_PASSWORD=\"<VALUE>\""
        let id = try fixture.store(first)
        try fixture.store(first, after: 10)
        let joined = try fixture.store(second, after: 20)
        #expect(joined == id)

        #expect(try fixture.cleanUp() == SnippetRemainderReport(cleaned: 1, needingReview: 0))

        let variants = try fixture.snippets.variants(of: id)
        #expect(variants.map(\.text) == [merged])
        #expect(variants.first?.copyCount == 3)
        #expect(variants.first?.createdAt == fixture.start)
        #expect(variants.first?.lastCopiedAt == fixture.start.addingTimeInterval(20))
        let snippet = try #require(try fixture.snippets.snippet(id: id))
        #expect(snippet.copyCount == 3)
        #expect(snippet.variantCount == 1)
        #expect(snippet.shapeHash == SnippetShape.hash(of: merged, language: .shell))
    }

    @Test func aTextAnotherSnippetHoldsIsLeftForReview() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let kept = try fixture.store(Self.clean, language: .plaintext)
        let leftOver = try fixture.store(Self.leftOver, language: .plaintext)

        #expect(try fixture.cleanUp() == SnippetRemainderReport(cleaned: 0, needingReview: 1))

        #expect(try fixture.snippets.count() == 2)
        #expect(try fixture.snippets.snippet(id: kept)?.text == Self.clean)
        #expect(try fixture.snippets.snippet(id: leftOver)?.text == Self.leftOver)
    }

    @Test func theShapeStaysWhenAnotherSnippetHoldsTheNewOne() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let owner = try fixture.store("export DB_PASSWORD=\"<VALUE>\"")
        let id = try fixture.store("export DB_PASSWORD='<VALUE> horse'")
        #expect(owner != id)
        let before = try #require(try fixture.snippets.snippet(id: id)).shapeHash
        let cleaned = "export DB_PASSWORD='<VALUE>'"
        // Give the owner the very shape the cleaned text has.
        let taken = SnippetShape.hash(of: cleaned, language: .shell)
        try fixture.database.write { connection in
            try connection.execute(
                "UPDATE snippets SET shape_hash = ? WHERE id = ?", [.text(taken), .int(owner)])
        }

        #expect(try fixture.cleanUp().cleaned == 1)

        let snippet = try #require(try fixture.snippets.snippet(id: id))
        #expect(snippet.text == cleaned)
        #expect(snippet.shapeHash == before)
        #expect(try fixture.snippets.count() == 2)
    }

    @Test(arguments: [
        (leftOver, clean),
        ("tool —password “Fake0 pass phrase” x", "tool —password “<VALUE>” x"),
        ("tool —password Fake0passphrase x", "tool —password <VALUE> x"),
        ("mysql —password=Ab1!xy db", "mysql —password=<VALUE> db"),
    ])
    func importingABackupCleansRemainders(text: String, expected: String) throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let date = fixture.start
        var document = ExportDocument(
            exportedAt: date, withheldSecrets: 0, clipboard: [], snippets: [], notes: [],
            pasteboards: [], templates: [])
        document.snippets = [
            ExportDocument.Snippet(
                language: "shell", origin: "auto", createdAt: date,
                variants: [
                    ExportDocument.Variant(
                        text: text, origin: "auto", createdAt: date,
                        lastCopiedAt: date, copyCount: 1)
                ])
        ]
        let importer = BackupImporter(database: fixture.database)

        #expect(try importer.run(document).snippets == 1)
        #expect(try importer.run(document).snippets == 0)

        #expect(try fixture.snippets.list(limit: 10).map(\.text) == [expected])
    }
}
