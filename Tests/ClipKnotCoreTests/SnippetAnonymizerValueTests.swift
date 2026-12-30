import Foundation
import Testing

@testable import ClipKnotCore

/// Fake values are assembled at runtime so no secret-shaped literal sits in the repository.
private enum Fake {
    /// Long and mixed enough for the key/value rule on its own.
    static let head = "Abc" + "123!x"
    static let tail = "RestOf" + "It99"
    static let phrase = "Tr0ub" + "4dor"
    static let github = "gh" + "p_" + String(repeating: "aB3dE5fG7hJ9", count: 3)
    static let aws = "AK" + "IA" + "ABCDEFGH234567AB"
    static let entropy = "Zq7mK2pX9vL4" + "nR8tW3yB6cD1" + "fG5hJ0sA7eU2"
    static let long = String(repeating: "aB3dE5fG7h", count: 120)
}

private struct Case: Sendable, CustomTestStringConvertible {
    let input: String
    let expected: String

    init(_ input: String, _ expected: String) {
        self.input = input
        self.expected = expected
    }

    var testDescription: String { String(input.prefix(80)) }
}

private let unquoted: [Case] = [
    Case("DB_PASSWORD=\(Fake.head);\(Fake.tail)", "DB_PASSWORD=<VALUE>"),
    Case("DB_PASSWORD=\(Fake.head),\(Fake.tail)", "DB_PASSWORD=<VALUE>"),
    Case("DB_PASSWORD=\(Fake.head)&\(Fake.tail)", "DB_PASSWORD=<VALUE>"),
    Case("DB_PASSWORD=\(Fake.head)\"\(Fake.tail)", "DB_PASSWORD=<VALUE>"),
    Case("DB_PASSWORD=\(Fake.head)'\(Fake.tail)", "DB_PASSWORD=<VALUE>"),
    Case("DB_PASSWORD=\(Fake.head)\"\(Fake.tail)\" run", "DB_PASSWORD=<VALUE> run"),
    Case("DB_PASSWORD=\(Fake.head)\\\"\(Fake.tail) run", "DB_PASSWORD=<VALUE> run"),
    Case("DB_PASSWORD=\(Fake.long) run", "DB_PASSWORD=<VALUE> run"),
    Case("DB_PASSWORD=\(Fake.head);\(Fake.long)\nls", "DB_PASSWORD=<VALUE>\nls"),
]

private let quoted: [Case] = [
    Case("DB_PASSWORD=\"\(Fake.phrase) correct horse\"", "DB_PASSWORD=\"<VALUE>\""),
    Case("DB_PASSWORD='\(Fake.phrase) correct horse' run", "DB_PASSWORD='<VALUE>' run"),
    Case("DB_PASSWORD=\"\(Fake.head);\(Fake.tail)\"", "DB_PASSWORD=\"<VALUE>\""),
    Case("DB_PASSWORD=\"\(Fake.head),\(Fake.tail)\"", "DB_PASSWORD=\"<VALUE>\""),
    Case("DB_PASSWORD=\"\(Fake.head)'s \(Fake.tail)\"", "DB_PASSWORD=\"<VALUE>\""),
    Case("DB_PASSWORD='\(Fake.head)\" \(Fake.tail)'", "DB_PASSWORD='<VALUE>'"),
    Case("DB_PASSWORD=\"\(Fake.head)\\\" \(Fake.tail)\"", "DB_PASSWORD=\"<VALUE>\""),
    Case("DB_PASSWORD='\(Fake.head)\\' \(Fake.tail)'", "DB_PASSWORD='<VALUE>'"),
    Case("SET password='\(Fake.head)'' \(Fake.tail)';", "SET password='<VALUE>';"),
    Case("DB_PASSWORD=\"\(Fake.head)\n\(Fake.tail)\"\nls", "DB_PASSWORD=\"<VALUE>\"\nls"),
    Case("DB_PASSWORD=\"\(Fake.head)\"\(Fake.tail) run", "DB_PASSWORD=\"<VALUE>\" run"),
    Case("DB_PASSWORD=\"\(Fake.head) \(Fake.tail)\nls -la", "DB_PASSWORD=\"<VALUE>\nls -la"),
    Case("DB_PASSWORD='\(Fake.head) \(Fake.tail)", "DB_PASSWORD='<VALUE>"),
    Case("DB_PASSWORD=\"\(Fake.long) \(Fake.long)\"", "DB_PASSWORD=\"<VALUE>\""),
    Case("PASSWORD=\"abc defgh1234\"", "PASSWORD=\"<VALUE>\""),
    Case(
        "{\"password\": \"\(Fake.head) \(Fake.tail)\", \"user\": \"x\"}",
        "{\"password\": \"<VALUE>\", \"user\": \"x\"}"),
    Case("<add password=\"\(Fake.head) \(Fake.tail)\"/>", "<add password=\"<VALUE>\"/>"),
    Case(
        "curl -H \"x-token: '\(Fake.head) \(Fake.tail)'\" url",
        "curl -H \"x-token: '<VALUE>'\" url"),
]

private let surroundings: [Case] = [
    Case(
        "curl -H 'Authorization: Bearer \(Fake.head);\(Fake.tail)' https://example.com",
        "curl -H 'Authorization: Bearer <VALUE>' https://example.com"),
    Case(
        "curl -H \"X-Api-Key: \(Fake.head)\" https://example.com",
        "curl -H \"X-Api-Key: <VALUE>\" https://example.com"),
    Case(
        "curl -d 'user=a&password=\(Fake.head)' url", "curl -d 'user=a&password=<VALUE>' url"),
    Case("password: \(Fake.head) \(Fake.tail)", "password: <VALUE>"),
    Case(
        "db:\n  - password: \(Fake.head) \(Fake.tail) # rotate\n  user: a",
        "db:\n  - password: <VALUE> # rotate\n  user: a"),
    Case(
        "[db]\npassword = \(Fake.head) \(Fake.tail)\r\nuser = a",
        "[db]\npassword = <VALUE>\r\nuser = a"),
    Case("db password: \(Fake.head) now", "db password: <VALUE> now"),
]

private let specificRules: [Case] = [
    Case("export GITHUB_TOKEN=\(Fake.github)", "export GITHUB_TOKEN=<GITHUB_TOKEN>"),
    Case("TOKEN=\"\(Fake.github)\"", "TOKEN=\"<GITHUB_TOKEN>\""),
    Case("export GITHUB_TOKEN=\(Fake.github);\(Fake.tail)", "export GITHUB_TOKEN=<VALUE>"),
    Case("TOKEN=\"\(Fake.github) \(Fake.tail)\"", "TOKEN=\"<VALUE>\""),
    Case("api_key=\(Fake.aws).\(Fake.tail)", "api_key=<VALUE>"),
    Case("api_token=\(Fake.entropy)(\(Fake.tail))", "api_token=<VALUE>"),
    Case("token: \(Fake.github) \(Fake.tail)", "token: <VALUE>"),
]

/// Passwords that start like a message or code: what follows them must not stay readable.
private let messageLikeStarts = ["Password*", "Passwort*", "%d-Words", "process.env.X!"]

private let behindMessageLikeStarts: [Case] = messageLikeStarts.flatMap { start in
    [
        Case("password: \(start) \(Fake.tail)", "password: <VALUE>"),
        Case("DB_PASSWORD=\(start);\(Fake.tail)", "DB_PASSWORD=<VALUE>"),
        Case("DB_PASSWORD=\(start),\(Fake.tail)", "DB_PASSWORD=<VALUE>"),
    ]
}

/// A field label or format without prose behind it may be a password.
private let messageLikeValuesAlone: [Case] = [
    Case("DB_PASSWORD=Password*", "DB_PASSWORD=<VALUE>"),
    Case("password: Password*", "password: <VALUE>"),
    Case("password: \"Password*\"", "password: \"<VALUE>\""),
    Case("password=%d-Geheimnis!", "password=<VALUE>"),
    Case("DB_PASSWORD=Password* docker compose up", "DB_PASSWORD=<VALUE> docker compose up"),
]

private let replacements: [Case] = [
    unquoted, quoted, surroundings, specificRules, behindMessageLikeStarts, messageLikeValuesAlone,
].flatMap { $0 }

private let harmless: [String] = [
    "echo \"Password: \"; read -s DB_PASS_INPUT",
    "grep -r 'password=\"' Sources/Main",
    "read -p 'Enter password: ' PW && echo Done",
    "password: Enter your password",
    "password: Password* required",
    "passwortLabel: \"Passwort* (Pflichtfeld)\"",
    "const token = process.env.X!;",
    "token: process.env.API_TOKEN!,",
    "password: \"\",\nuser: \"Someone Else\"",
    "DB_PASSWORD=<VALUE> ./scripts/test.sh --filter Core",
    "export PASSWORD=<VALUE>; echo done",
    "curl -H 'Authorization: Bearer <VALUE>' https://example.com",
    "{\"password\": \"<VALUE>\", \"user\": \"x\"}",
    "token: <GITHUB_TOKEN> # from CI",
    // The first fragment is too short to be detected: unquoted values are then left alone. Alone
    // on its line, such an assignment is taken whole instead.
    "export PASSWORD=abc;defgh1234 && ./run",
]

@Suite struct SnippetAnonymizerValueTests {
    private let anonymizer = SnippetAnonymizer()

    @Test(arguments: replacements)
    fileprivate func replacesTheWholeValue(sample: Case) {
        let once = anonymizer.anonymize(sample.input)

        #expect(once == sample.expected)
        #expect(anonymizer.anonymize(once) == once)
        #expect(SecretDetector().detect(in: once).isEmpty)
    }

    /// A documented limit: in quotes behind a key, a message cannot be told from a passphrase.
    @Test(arguments: [
        ("token: \"Paste your OAuth2 token\"", "token: \"<VALUE>\""),
        ("passwordError: \"Password* required\"", "passwordError: \"<VALUE>\""),
        ("label: {password: \"My Password*\"}", "label: {password: \"<VALUE>\"}"),
    ])
    func replacesAQuotedMessageBehindAKey(text: String, expected: String) {
        #expect(anonymizer.anonymize(text) == expected)
    }

    /// A documented limit: what is glued to a closing quote goes with the value, also when it is
    /// code, because it may as well be the rest of a password.
    @Test(arguments: [
        ("password=\"abc12345\"?b:c", "password=\"<VALUE>\""),
        ("password=\"abc12345\"!==b && run", "password=\"<VALUE>\" && run"),
        ("password=\"abc12345\" ? b : c", "password=\"<VALUE>\" ? b : c"),
        ("x='?token=abc12345'?b:c", "x='?token=<VALUE>"),
    ])
    func replacesWhatIsGluedToTheClosingQuote(text: String, expected: String) {
        #expect(anonymizer.anonymize(text) == expected)
    }

    @Test(arguments: harmless)
    func leavesTextWithoutAValueUnchanged(text: String) {
        #expect(anonymizer.anonymize(text) == text)
    }

    @Test(arguments: [
        ("\(Fake.head)", "DB_PASSWORD=\(Fake.head);\(Fake.tail)"),
        ("\(Fake.head);\(Fake.tail)", "DB_PASSWORD=\(Fake.head);\(Fake.tail)"),
        ("\(Fake.phrase) correct horse", "DB_PASSWORD=\"\(Fake.phrase) correct horse\""),
    ])
    func keepsValuesTheUserAllowed(allowed: String, text: String) {
        let anonymizer = SnippetAnonymizer(
            detector: SecretDetector(allowedHashes: [ContentHashing.exactHash(allowed)]))

        #expect(anonymizer.anonymize(text) == text)
    }

    /// A value is first judged by its fragment, so allowing exactly the fragment shows where it
    /// ends: at whitespace (also beyond ASCII), a quote, `,` or `;`, or at the length limit.
    @Test(arguments: [
        " ", "\t", "\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{A0}", "\u{2028}", "\u{3000}",
        "\"", "'", ",", ";",
    ])
    func endsTheFirstFragmentAtATerminator(terminator: String) {
        let anonymizer = SnippetAnonymizer(
            detector: SecretDetector(allowedHashes: [ContentHashing.exactHash(Fake.head)]))
        let text = "DB_PASSWORD=\(Fake.head)\(terminator)\(Fake.tail)"

        #expect(anonymizer.anonymize(text) == text)
    }

    @Test func endsTheFirstFragmentAtTheLengthLimit() {
        let fragment = String(Fake.long.prefix(SecretDetector.maximumValueLength))
        let anonymizer = SnippetAnonymizer(
            detector: SecretDetector(allowedHashes: [ContentHashing.exactHash(fragment)]))
        let text = "DB_PASSWORD=\(Fake.long) run"

        #expect(anonymizer.anonymize(text) == text)
    }

    @Test(arguments: [
        Case("DB_PASSWORD=<VALUE>;\(Fake.tail)", "DB_PASSWORD=<VALUE>"),
        Case("DB_PASSWORD=\"<VALUE> correct horse\"", "DB_PASSWORD=\"<VALUE>\""),
        Case("DB_PASSWORD='<VALUE>'\(Fake.tail) run", "DB_PASSWORD='<VALUE>' run"),
        Case("DB_PASSWORD=<VALUE>\"\(Fake.tail)\" run", "DB_PASSWORD=<VALUE> run"),
        Case("TOKEN=<GITHUB_TOKEN>.\(Fake.tail)", "TOKEN=<VALUE>"),
        Case("password: <VALUE> \(Fake.tail) # note", "password: <VALUE> # note"),
        Case(
            "curl -H 'Authorization: Bearer <VALUE>;\(Fake.tail)' url",
            "curl -H 'Authorization: Bearer <VALUE>' url"),
    ])
    fileprivate func removesStoredRemainders(sample: Case) {
        let cleaned = anonymizer.removingRemainders(from: sample.input)

        #expect(cleaned == sample.expected)
        #expect(anonymizer.removingRemainders(from: cleaned) == cleaned)
        #expect(anonymizer.anonymize(sample.input) == sample.expected)
    }

    @Test(arguments: harmless + ["DB_PASSWORD=hunter2" + "hunter2", "deploy \(Fake.entropy)"])
    func removingRemaindersTouchesOnlyRemainders(text: String) {
        #expect(anonymizer.removingRemainders(from: text) == text)
    }

    @Test func removesLowerCasedPlaceholderRemaindersOnlyWhenAsked() {
        let topic = "db_password=<value>;\(Fake.tail.lowercased())"

        #expect(anonymizer.removingRemainders(from: topic) == topic)
        #expect(
            anonymizer.removingRemainders(from: topic, ignoringPlaceholderCase: true)
                == "db_password=<VALUE>")
    }

    @Test(arguments: [
        SizedText("password=\(Fake.head);", 8_000),
        SizedText("password=", 20_000),
        SizedText("password=\"x(", 15_000),
        SizedText("password='' ", 15_000),
        SizedText(.once("password=\""), .many("password=''a ", 15_000)),
        SizedText(.many("a \"b' ", 30_000), .once("password=\(Fake.head)")),
        SizedText(.many(" ", 100_000), .many("- ", 20_000), .once("password: \(Fake.head)")),
    ])
    func staysFastOnLargeInput(input: SizedText) {
        WorkMeter.expectLinearGrowth(
            from: input.text(halves: 1), to: input.text(),
            atMost: WorkCount(
                regions: 1_800_000_000, regexCharacters: 6_200_000, regexBacktracking: 370_000,
                allocatedBytes: 440_000_000)
        ) { _ = anonymizer.anonymize($0) }
    }

    /// Every pass only recognises the last key, so the text takes all passes there are. That costs
    /// a constant factor, which the limit on the work covers.
    @Test func staysLinearWhenEveryPassFindsAnotherValue() {
        let unit = "$(token: \""
        let input = SizedText(.once("password=\""), .many(unit, 32 * 1_024 / unit.utf8.count))

        WorkMeter.expectLinearGrowth(
            from: input.text(halves: 1), to: input.text(),
            atMost: WorkCount(
                regions: 22_000_000, regexCharacters: 810_000, regexBacktracking: 100,
                allocatedBytes: 120_000_000)
        ) { _ = anonymizer.anonymize($0) }
    }

    /// The `''` inputs of `AssignedValueScanner.closingQuote` at the largest size a snippet can
    /// have, where a scan that grows with the square of the input would show.
    @Test(arguments: [
        // Every second key searches for its closing quote and finds it in the key behind it.
        SizedText("password='''x ", SnippetCapture.maximumSourceBytes / 14),
        // Only the first key searches, to the end of the text.
        SizedText(
            .once("password='''x "),
            .many("password=''x ", SnippetCapture.maximumSourceBytes / 13 - 1)),
    ])
    func staysFastOnQuotePairsAtTheLargestSize(input: SizedText) {
        WorkMeter.expectLinearGrowth(
            from: input.text(halves: 1), to: input.text(),
            atMost: WorkCount(
                regions: 170_000_000, regexCharacters: 920_000, regexBacktracking: 100,
                allocatedBytes: 64_000_000)
        ) { _ = anonymizer.anonymize($0) }
    }
}
