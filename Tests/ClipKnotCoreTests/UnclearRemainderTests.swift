import Foundation
import Testing

@testable import ClipKnotCore

/// Which places behind a placeholder are left to the user, as they can be the rest of a value or
/// ordinary text.
@Suite struct UnclearRemainderPlaceTests {
    private let anonymizer = SnippetAnonymizer()

    private func places(_ text: String, ignoringCase: Bool = false) -> [String] {
        anonymizer.unclearRemainders(in: text, ignoringPlaceholderCase: ignoringCase)
            .map { String(text[$0]) }
    }

    /// `places` in the order they stand in, joined by `|`.
    @Test(arguments: [
        // A closing quote that nothing opens. Earlier versions removed these without asking.
        ("DB_PASSWORD=<VALUE> battery staple” ./run.sh", " battery staple”"),
        ("DB_PASSWORD=<VALUE> battery staple“ ./run.sh", " battery staple“"),
        ("password=<VALUE> it’s staple’ x", " it’s staple’"),
        ("mysql -p<VALUE> pass phrase” db", " pass phrase”"),
        ("A=<VALUE> B=<TOKEN> pass phrase» db", " pass phrase»"),
        ("DB_PASSWORD=<VALUE> pass phrase” echo “x y”", " pass phrase”"),
        ("echo “a b”; DB_PASSWORD=<VALUE> pass phrase” ls", " pass phrase”"),
        ("echo “a\nb”\nDB_PASSWORD=<VALUE> pass phrase” ls", " pass phrase”"),
        ("bash -c “DB_PASSWORD=<VALUE> pass phrase’ ls”", " pass phrase’"),
        ("DB_PASSWORD=<VALUE> battery <TOKEN>” ls", " battery <TOKEN>”"),
        ("DB_PASSWORD=<VALUE> battery <TOKEN> staple” ls", " battery <TOKEN> staple”"),
        ("DB_PASSWORD=<VALUE> pass phrase”tail ls", " pass phrase”tail"),
        ("DB_PASSWORD=<VALUE> pass phrase”tail; ls", " pass phrase”tail"),
        ("DB_PASSWORD=<VALUE> pass phrase;” ls", " pass phrase;”"),
        ("DB_PASSWORD=<VALUE> pass phrase,“ ls", " pass phrase,“"),
        ("DB_PASSWORD=<VALUE> pass phrase=”", " pass phrase=”"),
        ("DB_PASSWORD=<VALUE> pass phrase ” ls", " pass phrase ”"),
        // A stray closing quote in ordinary text.
        ("export TOKEN=<TOKEN> then restart the server” and wait", " then restart the server”"),
        // `’` behind an `s`: a rest or an apostrophe.
        ("DB_PASSWORD=<VALUE> battery horses’ ./run.sh", " battery horses’"),
        ("DB_PASSWORD=<VALUE> BATTERY HORSES’ ./run.sh", " BATTERY HORSES’"),
        ("password=<VALUE> before the users’ login", " before the users’"),
        // The opening quote stands on an earlier line.
        ("echo “never closed\nDB_PASSWORD=<VALUE> battery staple” ls", " battery staple”"),
        ("echo “never closed\n\n\nDB_PASSWORD=<VALUE> battery staple” ls", " battery staple”"),
        ("echo ‘never closed\nDB_PASSWORD=<VALUE> battery horses’ ls", " battery horses’"),
        ("echo “never closed\r\nDB_PASSWORD=<VALUE> battery staple” ls", " battery staple”"),
        ("bash -c “export A=1\nDB_PASSWORD=<VALUE> ./run.sh”", " ./run.sh”"),
        ("x „a\n\nDB_PASSWORD=<VALUE> ./run.sh“ y", " ./run.sh“"),
        // Several places. Together they are what used to be removed.
        ("DB_PASSWORD=<VALUE> battery horses’ staple” ls", " battery horses’| staple”"),
        ("A=<VALUE> one two” B=<VALUE> three four” ls", " one two”| three four”"),
        ("A=<VALUE> one two”\nB=<VALUE> three four” ls", " one two”| three four”"),
    ])
    func unclearPlacesAreFoundAndNothingIsRemoved(text: String, expected: String) {
        #expect(places(text).joined(separator: "|") == expected)
        #expect(anonymizer.removingRemainders(from: text) == text)
        #expect(
            places(text.lowercased(), ignoringCase: true).joined(separator: "|")
                == expected.lowercased())
    }

    @Test(arguments: [
        "DB_PASSWORD=<VALUE> ./run.sh “x y” ‘z’", "bash -c “DB_PASSWORD=<VALUE> ./run.sh”",
        "say „DB_PASSWORD=<VALUE> ./run.sh“ now", "DB_PASSWORD=<VALUE> don’t",
        "DB_PASSWORD=<VALUE> echo ‘all users’ now",
        "DB_PASSWORD=<VALUE>\necho staple”", "DB_PASSWORD=“<VALUE>” ./run.sh", "echo staple”",
        "DB_PASSWORD=<VALUE> echo x=“y z”", "DB_PASSWORD=<VALUE> echo a“b c”",
        "DB_PASSWORD=<VALUE> echo “ y z”", "DB_PASSWORD=<VALUE> echo x=“ y”",
        "DB_PASSWORD=<VALUE> echo „a“b", "DB_PASSWORD=<VALUE> echo ”y z”",
        "the users’ login", "DB_PASSWORD=<VALUE>\nthe users’ login",
        // A pair on the line, although another quote is open further up.
        "echo “never closed\nDB_PASSWORD=<VALUE> echo “x y”",
        "ls -la /tmp",
    ])
    func pairsOnALineAndApostrophesInAWordAreNoPlaces(text: String) {
        #expect(places(text).isEmpty)
        #expect(anonymizer.removingRemainders(from: text) == text)
    }

    /// What the cleaning removes without the user is not asked about.
    @Test(arguments: [
        "DB_PASSWORD=\"<VALUE> correct horse\" ./run.sh", "password=<VALUE>;staple",
        "DB_PASSWORD=“Fake0 pass phrase” ./run.sh", "DB_PASSWORD=\"<VALUE> correct horse”\" ls",
    ])
    func clearRemaindersAreNotUnclear(text: String) {
        #expect(places(text).isEmpty)
        #expect(anonymizer.removingRemainders(from: text) != text)
    }

    /// A value behind an option with `—` is replaced without the user, also next to an unclear place.
    @Test(arguments: [
        ("tool —password Fake0passphrase x", "tool —password <VALUE> x", ""),
        ("tool —password “Fake0 pass phrase” x", "tool —password “<VALUE>” x", ""),
        (
            "tool —password Fake0passphrase; DB_PASSWORD=<VALUE> battery staple” ls",
            "tool —password <VALUE>; DB_PASSWORD=<VALUE> battery staple” ls", " battery staple”"
        ),
        (
            "DB_PASSWORD=<VALUE> battery staple” tool —password Fake0passphrase",
            "DB_PASSWORD=<VALUE> battery staple” tool —password <VALUE>", " battery staple”"
        ),
    ])
    func valuesBehindAnEmDashAreClear(text: String, cleaned: String, unclear: String) {
        #expect(anonymizer.removingRemainders(from: text) == cleaned)
        #expect(places(text).joined(separator: "|") == unclear)
        #expect(places(cleaned).joined(separator: "|") == unclear)
    }
}

/// Finding and removing the unclear places of the stored snippets.
@Suite struct UnclearRemainderStoreTests {
    private static let unclear = "DB_PASSWORD=<VALUE> battery staple” ./run.sh"
    private static let cleaned = "DB_PASSWORD=<VALUE> ./run.sh"

    private struct Fixture {
        let temp: TemporaryDatabase
        let database: Database
        let snippets: SnippetStore
        let anonymizer = SnippetAnonymizer()

        init() throws {
            temp = try TemporaryDatabase()
            database = try temp.open()
            snippets = SnippetStore(database: database)
        }

        @discardableResult
        func store(_ text: String, language: SnippetLanguage = .shell) throws -> Int64 {
            let outcome = try snippets.add(
                text: text, language: language, origin: .auto, appName: nil,
                at: Date(timeIntervalSince1970: 1_700_000_000))
            switch outcome {
            case .inserted(let id), .bumped(let id), .unchanged(let id): return id
            case .rejected:
                Issue.record("rejected")
                return 0
            }
        }

        /// Stores `texts` as the variants of one snippet, whatever their structure.
        func storeVariants(_ texts: [String]) throws -> Int64 {
            let ids = try texts.map { try store($0) }
            for id in ids.dropFirst() {
                try database.write { connection in
                    try connection.execute(
                        "UPDATE snippet_variants SET snippet_id = ? WHERE snippet_id = ?",
                        [.int(ids[0]), .int(id)])
                    try connection.execute("DELETE FROM snippets WHERE id = ?", [.int(id)])
                }
            }
            return ids[0]
        }

        func places() throws -> [UnclearRemainder] {
            try snippets.unclearRemainders(using: anonymizer)
        }

        func texts(of id: Int64) throws -> Set<String> {
            Set(try snippets.variants(of: id).map(\.text))
        }

        func clean(_ places: [UnclearRemainder]) throws -> UnclearRemainderReport {
            try snippets.resolveUnclearRemainders(places, cleaning: Set(places.map(\.id)))
        }
    }

    @Test func theCleaningLeavesUnclearPlacesAndCountsOnlyClearOnes() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store(Self.unclear)
        try fixture.store("DB_PASSWORD=\"<VALUE> correct horse\" ./other --flag")

        #expect(try fixture.snippets.countSnippetsWithRemainders(using: fixture.anonymizer) == 1)
        #expect(
            try fixture.snippets.removeRemainders(using: fixture.anonymizer)
                == SnippetRemainderReport(cleaned: 1, needingReview: 0))

        #expect(try fixture.snippets.snippet(id: id)?.text == Self.unclear)
        #expect(try fixture.places().map(\.removedText) == [" battery staple”"])
    }

    @Test func aPlaceNamesItsSnippetFieldAndText() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store("# login\n" + Self.unclear)
        _ = try fixture.snippets.setComment(id: id, comment: "password=<VALUE> the users’ login")
        _ = try fixture.snippets.setTopic(id: id, topic: "password=<VALUE> horse”")

        let places = try fixture.places()

        let variant = try #require(try fixture.snippets.variants(of: id).first)
        #expect(places.map(\.field) == [.variant(variant.id), .comment, .topic])
        #expect(places.map(\.removedText) == [" battery staple”", " the users’", " horse”"])
        #expect(places.allSatisfy { $0.snippetID == id })
        #expect(places.allSatisfy { $0.snippetText == variant.text && $0.variantCount == 1 })
        #expect(Set(places.map(\.id)).count == 3)
    }

    @Test func onlyTheChosenPlacesAreRemoved() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store(
            "A=<VALUE> one two”\nB=<VALUE> three four”\nC=<VALUE> five six” ls")
        let places = try fixture.places()
        #expect(places.count == 3)

        let report = try fixture.snippets.resolveUnclearRemainders(
            places, cleaning: [places[0].id, places[2].id])

        #expect(report == UnclearRemainderReport(cleaned: 2, open: 1, needingReview: 0))
        let snippet = try #require(try fixture.snippets.snippet(id: id))
        #expect(snippet.text == "A=<VALUE>\nB=<VALUE> three four”\nC=<VALUE> ls")
        #expect(snippet.shapeHash == SnippetShape.hash(of: snippet.text, language: .shell))
        #expect(!snippet.searchText.contains("five"))
        #expect(try fixture.places().map(\.removedText) == [" three four”"])
    }

    @Test func keepingEveryPlaceChangesNothing() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store(Self.unclear)

        let report = try fixture.snippets.resolveUnclearRemainders(
            try fixture.places(), cleaning: [])

        #expect(report == UnclearRemainderReport(cleaned: 0, open: 1, needingReview: 0))
        #expect(try fixture.snippets.snippet(id: id)?.text == Self.unclear)
    }

    @Test func commentAndTopicAreCleaned() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store("ls -la /tmp")
        _ = try fixture.snippets.setComment(id: id, comment: "password=<VALUE> battery horses’ x")
        _ = try fixture.snippets.setTopic(id: id, topic: "password=<VALUE> staple”")

        let report = try fixture.clean(try fixture.places())

        #expect(report == UnclearRemainderReport(cleaned: 2, open: 0, needingReview: 0))
        let snippet = try #require(try fixture.snippets.snippet(id: id))
        #expect(snippet.comment == "password=<VALUE> x")
        #expect(snippet.topicOverride == "password=<value>")
        #expect(!snippet.searchText.contains("battery"))
        #expect(try fixture.places().isEmpty)
    }

    @Test func aTextThatChangedMeanwhileIsSkippedAndStaysOpen() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let changed = try fixture.store(Self.unclear)
        let other = try fixture.store("psql -h db; X_TOKEN=<TOKEN> pass phrase” ls")
        _ = try fixture.snippets.setComment(id: other, comment: "password=<VALUE> the users’ login")
        let places = try fixture.places()
        #expect(places.count == 3)
        let edited = "DB_PASSWORD=<VALUE> new words staple” ./run.sh"
        let variant = try #require(try fixture.snippets.variants(of: changed).first)
        #expect(try fixture.snippets.replaceText(ofVariant: variant.id, with: edited) == .saved)
        _ = try fixture.snippets.setComment(id: other, comment: "password=<VALUE> all users’ login")

        let report = try fixture.clean(places)

        #expect(report == UnclearRemainderReport(cleaned: 1, open: 2, needingReview: 0))
        #expect(try fixture.snippets.snippet(id: changed)?.text == edited)
        let kept = try #require(try fixture.snippets.snippet(id: other))
        #expect(kept.text == "psql -h db; X_TOKEN=<TOKEN> ls")
        #expect(kept.comment == "password=<VALUE> all users’ login")
    }

    /// `é` as one character or as two reads the same, but the checked positions would be wrong.
    @Test func aTextThatOnlyLooksTheSameIsSkipped() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store("ls -la /tmp")
        _ = try fixture.snippets.setComment(id: id, comment: "caf\u{E9} password=<VALUE> pass” x")
        let places = try fixture.places()
        let lookalike = "cafe\u{301} password=<VALUE> pass” x"
        _ = try fixture.snippets.setComment(id: id, comment: lookalike)

        #expect(try fixture.clean(places).open == 1)
        #expect(
            try fixture.snippets.snippet(id: id)?.comment?.utf8.elementsEqual(lookalike.utf8)
                == true)
    }

    @Test func aDeletedSnippetIsSkipped() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.store(Self.unclear)
        _ = try fixture.snippets.setComment(id: id, comment: "password=<VALUE> the users’ login")
        let places = try fixture.places()
        #expect(try fixture.snippets.delete(id: id))

        #expect(
            try fixture.clean(places)
                == UnclearRemainderReport(cleaned: 0, open: 2, needingReview: 0))
        #expect(try fixture.snippets.count() == 0)
    }

    @Test func aTextAnotherSnippetHoldsNeedsReview() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try fixture.store(Self.cleaned, language: .plaintext)
        let id = try fixture.store(Self.unclear, language: .plaintext)

        #expect(
            try fixture.clean(try fixture.places())
                == UnclearRemainderReport(cleaned: 0, open: 0, needingReview: 1))
        #expect(try fixture.snippets.snippet(id: id)?.text == Self.unclear)
        #expect(try fixture.snippets.count() == 2)
    }

    @Test func variantsThatBecomeIdenticalAreMerged() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.storeVariants([
            "export A=<VALUE> correct horse”", "export A=<VALUE> battery staple”",
        ])

        let places = try fixture.places()
        #expect(places.map(\.variantCount) == [2, 2])
        #expect(
            try fixture.clean(places)
                == UnclearRemainderReport(cleaned: 2, open: 0, needingReview: 0))

        #expect(try fixture.texts(of: id) == ["export A=<VALUE>"])
        #expect(try fixture.snippets.snippet(id: id)?.copyCount == 2)
    }

    /// Cleaning one variant can give it the text another one still has to be cleaned from. The two
    /// are merged first, and the place is then cleaned in the one that is left.
    @Test func aPlaceInAVariantThatWasMergedIsStillCleaned() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        let id = try fixture.storeVariants(["export A=<VALUE> x” y”", "export A=<VALUE> x”"])
        let places = try fixture.places()
        #expect(places.map(\.removedText) == [" x”", " y”", " x”"])

        let report = try fixture.snippets.resolveUnclearRemainders(
            places, cleaning: [places[1].id, places[2].id])

        #expect(report == UnclearRemainderReport(cleaned: 2, open: 1, needingReview: 0))
        #expect(try fixture.texts(of: id) == ["export A=<VALUE>"])
    }
}

/// What the user sees of a place before it is removed.
@Suite struct UnclearRemainderExcerptTests {
    private func excerpt(of text: String) throws -> UnclearRemainder.Excerpt {
        var text = text
        text.makeContiguousUTF8()
        let range = try #require(SnippetAnonymizer().unclearRemainders(in: text).first)
        return UnclearRemainder(
            id: 0, snippetID: 1, snippetText: text, variantCount: 1, field: .comment,
            checkedText: text, range: range
        ).excerpt
    }

    @Test func theExcerptIsTheLineAroundThePlace() throws {
        let excerpt = try excerpt(of: "ls\nDB_PASSWORD=<VALUE> battery staple” ./run.sh\necho x")

        #expect(excerpt.before == "DB_PASSWORD=<VALUE>")
        #expect(excerpt.removed == " battery staple”")
        #expect(excerpt.after == " ./run.sh")
    }

    @Test func theSurroundingsAreCutButNeverThePlace() throws {
        let long = String(repeating: "word ", count: 100)
        let excerpt = try excerpt(of: "\(long)A=<VALUE> \(long)end” \(long)")

        #expect(excerpt.removed == " \(long)end”")
        #expect(excerpt.before.hasPrefix("…") && excerpt.before.hasSuffix("A=<VALUE>"))
        #expect(excerpt.after.hasSuffix("…"))
        #expect(excerpt.before.count == UnclearRemainder.Excerpt.maximumContext + 1)
        #expect(excerpt.after.count == UnclearRemainder.Excerpt.maximumContext + 1)
    }
}
