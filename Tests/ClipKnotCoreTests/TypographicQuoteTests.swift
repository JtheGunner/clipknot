import Foundation
import Testing

@testable import ClipKnotCore

/// Passwords in the quotes macOS puts in place of typed straight ones.
@Suite struct TypographicQuoteTests {
    @Test(arguments: [
        ("“", "”"), ("„", "“"), ("„", "”"), ("”", "”"), ("‘", "’"), ("‚", "‘"), ("’", "’"),
        ("«", "»"), ("»", "«"), ("‹", "›"), ("›", "‹"),
    ])
    func aPassphraseInAnyPairIsReplacedAndTheQuotesStay(open: String, close: String) {
        let text = "DB_PASSWORD=\(open)Fake0 pass phrase\(close) ./run.sh"
        let expected = "DB_PASSWORD=\(open)<VALUE>\(close) ./run.sh"
        #expect(SnippetAnonymizer().anonymize(text) == expected)
        #expect(SnippetAnonymizer().anonymize(expected) == expected)
        #expect(found(in: text) == ["Fake0 pass phrase"])
    }

    @Test(arguments: [
        ("mysql -p“Fake0 pass phrase” db", "mysql -p“<VALUE>” db"),
        ("tool --password “Fake0 pass phrase” x", "tool --password “<VALUE>” x"),
        ("“password”: “Fake0 pass phrase”,", "“password”: “<VALUE>”,"),
        // Text in front of the value takes more bytes than its straight form.
        (
            "echo „Grüsse“ „ä“; DB_PASSWORD=„Fäke0 pass phrase“",
            "echo „Grüsse“ „ä“; DB_PASSWORD=„<VALUE>“"
        ),
        // An apostrophe closes nothing.
        ("password=‘it’s Fake0 pass’ x", "password=‘<VALUE>’ x"),
        ("password='it’s Fake0 pass' x", "password='<VALUE>' x"),
        // Straight quotes in the value, and around it.
        ("password=“Fake0 \"pass\" phrase” x", "password=“<VALUE>” x"),
        ("echo \"password=“Fake0 pass phrase”\" x", "echo \"password=“<VALUE>”\" x"),
        // Without a closing quote the value ends with its line.
        ("DB_PASSWORD=“Fake0 pass phrase\nls", "DB_PASSWORD=“<VALUE>\nls"),
        ("DB_PASSWORD=”Fake0 pass phrase\nls", "DB_PASSWORD=”<VALUE>\nls"),
        // Both straight quotes in the value, or one of them inside a string in the other.
        ("password=“Fake0 \"it's\" phrase” x", "password=“<VALUE>” x"),
        ("echo \"password=“Fake0 it's phrase”\" x", "echo \"password=“<VALUE>”\" x"),
        ("mysql -p“Fake0 \"it's\" phrase” db", "mysql -p“<VALUE>” db"),
        ("tool --password “Fake0 \"it's\" phrase” x", "tool --password “<VALUE>” x"),
        // The dash macOS put in place of `--`.
        ("tool —password “Fake0 pass phrase” x", "tool —password “<VALUE>” x"),
        ("tool —password ‘Fake0 pass phrase’ x", "tool —password ‘<VALUE>’ x"),
        ("tool —password=“Fake0 pass phrase” x", "tool —password=“<VALUE>” x"),
        ("mysql —password=“Ab1!xy” db", "mysql —password=“<VALUE>” db"),
        ("curl —user “admin:Ab1!xy” url", "curl —user “admin:<VALUE>” url"),
        ("curl —proxy-user admin:“Ab1!xy” url", "curl —proxy-user admin:“<VALUE>” url"),
        ("tool —password “Fake0 \"it's\" phrase” x", "tool —password “<VALUE>” x"),
        // An earlier quote without a partner on the line.
        ("say “hi; DB_PASSWORD=“Fake0 pass phrase\nls", "say “hi; DB_PASSWORD=“<VALUE>\nls"),
        ("x=“abc password=„Fake0 pass phrase“ y", "x=“abc password=„<VALUE>“ y"),
        // A pair in another one, as macOS writes `bash -c "export X='…'"`.
        (
            "bash -c “export DB_PASSWORD=‘Fake0 pass phrase’; ls”",
            "bash -c “export DB_PASSWORD=‘<VALUE>’; ls”"
        ),
        (
            "bash -c „export DB_PASSWORD=‚Fake0 pass phrase‘; ls“",
            "bash -c „export DB_PASSWORD=‚<VALUE>‘; ls“"
        ),
        (
            "bash -c «export DB_PASSWORD=‹Fake0 pass phrase›; ls»",
            "bash -c «export DB_PASSWORD=‹<VALUE>›; ls»"
        ),
        // The outer pair cannot be read here, the inner ones still are.
        (
            "say “\"it's\" DB_PASSWORD=‘Fake0 pass phrase’; ls”",
            "say “\"it's\" DB_PASSWORD=‘<VALUE>’; ls”"
        ),
        (
            "say “\"it's\" DB_PASSWORD=“Fake0 pass phrase” ls",
            "say “\"it's\" DB_PASSWORD=“<VALUE>” ls"
        ),
        // The closing quote of such a pair may be the opening one of a value.
        (
            "say ”\"it's\" DB_PASSWORD=”Fake0 pass phrase” ls",
            "say ”\"it's\" DB_PASSWORD=”<VALUE>” ls"
        ),
        (
            "say ’\"a\" 'b' DB_PASSWORD=’Fake0 pass phrase’ ls",
            "say ’\"a\" 'b' DB_PASSWORD=’<VALUE>’ ls"
        ),
        (
            "say „\"it's\" DB_PASSWORD=”Fake0 pass phrase” ls",
            "say „\"it's\" DB_PASSWORD=”<VALUE>” ls"
        ),
        ("say ”\"it's\" mysql -p”Fake0 pass phrase” ls", "say ”\"it's\" mysql -p”<VALUE>” ls"),
        // One that ends a word opens nothing.
        (
            "say ”\"it's\" --name” DB_PASSWORD=”Fake0 pass phrase” ls",
            "say ”\"it's\" --name” DB_PASSWORD=”<VALUE>” ls"
        ),
        // A single quote glued to a short option is no apostrophe.
        ("mysql -p‘Fake0 pass phrase’ db", "mysql -p‘<VALUE>’ db"),
        ("mysql -p’Fake0 pass phrase’ db", "mysql -p’<VALUE>’ db"),
        ("sshpass -p‘Fake0 pass phrase’ ssh host", "sshpass -p‘<VALUE>’ ssh host"),
        // What is glued to the closing quote goes too.
        ("DB_PASSWORD=“Fake0passphrase”Rest9 ./run.sh", "DB_PASSWORD=“<VALUE>” ./run.sh"),
    ])
    func theWholeValueIsReplaced(text: String, expected: String) {
        #expect(SnippetAnonymizer().anonymize(text) == expected)
        #expect(!found(in: text).isEmpty)
    }

    /// Pairs in pairs are read level by level, but not without end.
    @Test func deepNestingIsReadInBoundedTime() {
        let depth = 2_000
        let text =
            String(repeating: "x=“‘", count: depth) + "a" + String(repeating: "’”", count: depth)
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        _ = SnippetAnonymizer().anonymize(text)
        #expect(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9 < 10)
    }

    @Test(arguments: [
        "She said “the token is on the desk” and left.", "It’s John’s “password” field.",
        "echo “hello world” ‘x y’", "“", "’’’ „ “ ”", "«»",
    ])
    func harmlessTextStaysUnchanged(text: String) {
        #expect(found(in: text).isEmpty)
        #expect(SnippetAnonymizer().anonymize(text) == text)
    }

    /// Typographic quotes read like straight ones, also where those have limits of their own.
    @Test(arguments: [
        "Das Passwort ist \"Fake0 pass phrase\".", "Das Passwort ist \"Fake0pass!\".",
        "Authorization: \"Bearer abcd1234efgh5678\"", "{\"token\": \"$HOME is missing\"}",
        "mysql -p\"${DB_PASS}\" db", "PASSWORD=\"Ab3xyz9q\"-old x",
    ])
    func theResultIsThatOfStraightQuotes(straight: String) {
        var isOpen = false
        let typographic = String(
            straight.map { character -> Character in
                guard character == "\"" else { return character }
                isOpen.toggle()
                return isOpen ? "“" : "”"
            })
        let result = SnippetAnonymizer().anonymize(typographic)
            .replacing("“", with: "\"").replacing("”", with: "\"")
        #expect(result == SnippetAnonymizer().anonymize(straight))
    }

    /// A dash with a blank behind it is no option, so what the quotes behind it hold is read.
    @Test func aDashInASentenceStartsNoValue() {
        let text = "say — “\"it's\" DB_PASSWORD=‘Fake0 pass phrase’; ls”"
        let expected = "say — “\"it's\" DB_PASSWORD=‘<VALUE>’; ls”"
        #expect(SnippetAnonymizer().anonymize(text) == expected)
    }

    @Test func aSecretInsideQuotedCodeIsStillFound() {
        #expect(found(in: "“{\"password\": \"Ab3xyz9q!\"}”") == ["Ab3xyz9q!"])
    }

    /// Reading typographic quotes must not hide what straight ones in the same text show.
    @Test(arguments: [
        "bash -c “export DB_PASSWORD=\"Fake0 pass phrase\"; echo 'hi'”",
        "x=“export DB_PASSWORD=\"Fake0 pass phrase\"; echo 'hi'”",
        "ssh -t “DB_PASSWORD='Fake0 pass phrase' \"run\"”",
        "echo 'x=“abc password=„Fake0 pass phrase“ y'",
        "echo 'x=“abc' DB_PASSWORD=\"Fake0 pass phrase\" „y“",
        "echo \"x=“it's\" DB_PASSWORD='Fake0 pass phrase'",
        "mysql -p\"Fake0 “a b” “pass d” phrase\" db",
        "sshpass -p\"Fake0 “a b” “pass d” phrase\" ssh host",
    ])
    func straightQuotesNextToTypographicOnesAreStillRead(text: String) {
        #expect(!found(in: text).isEmpty)
        let result = SnippetAnonymizer().anonymize(text)
        for part in ["Fake0", "pass", "phrase"] {
            let rest = result.replacing("password", with: "").replacing("sshpass", with: "")
            #expect(!rest.contains(part), "\(result)")
        }
        #expect(SnippetAnonymizer().anonymize(result) == result)
    }

    @Test func aBridgedTextGivesRangesOfItsOwn() {
        let text = NSString(string: "ü DB_PASSWORD=“Fake0 pass phrase” x") as String
        #expect(found(in: text) == ["Fake0 pass phrase"])
    }

    /// Before, the quotes were part of what was found, so of what the user marked too.
    @Test(arguments: ["Fake0passphrase", "“Fake0passphrase”"])
    func aValueMarkedAsNoSecretStaysExcepted(marked: String) {
        let detector = SecretDetector(allowedHashes: [ContentHashing.exactHash(marked)])
        #expect(detector.detect(in: "DB_PASSWORD=“Fake0passphrase”").isEmpty)
    }

    /// Twice the text may take about twice the time, not four times.
    @Test(arguments: ["“", "‘", "“ \"'” ", "x=“", "x=“\"'” ", "-“ \"'” ", "“\"'"])
    func readingManyQuotesStaysLinear(unit: String) {
        func seconds(_ count: Int) -> Double {
            let text = String(repeating: unit, count: count)
            return (0..<3).map { _ in
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                _ = StraightenedText(text)
                return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
            }.min() ?? 0
        }
        #expect(seconds(80_000) < seconds(20_000) * 10 + 0.01)
    }

    /// Many opening quotes share one closing quote far behind them.
    @Test func manyQuotesBeforeALongBlankStayLinear() {
        func seconds(_ count: Int) -> Double {
            let text =
                String(repeating: "“", count: count) + "\"'" + String(repeating: " ", count: count)
                + "”"
            return (0..<3).map { _ in
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                _ = StraightenedText(text)
                return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
            }.min() ?? 0
        }
        #expect(seconds(20_000) < seconds(5_000) * 10 + 0.01)
    }

    private func found(in text: String) -> [String] {
        SecretDetector().detect(in: text).map { String(text[$0.range]) }
    }
}
