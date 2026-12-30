import Foundation
import Testing

@testable import ClipKnotCore

/// Values are assembled at runtime so no secret-shaped literal sits in the repository.
private func random(_ count: Int, seed: UInt32) -> String {
    let characters = Array("aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xYzCiDoHwKyRq")
    var state = seed
    return String(
        (0..<count).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return characters[Int(state >> 16) % characters.count]
        })
}

private let function = """
    func parse(_ input: String) -> Bool {
        let parts = input.split(separator: ",")
        if parts.isEmpty { return false }
        return check(parts)
    }


    """

/// The file of a library with `lines` in the middle, long enough to be judged as one.
private func source(with lines: [String]) -> String {
    String(repeating: function, count: 8) + lines.joined(separator: "\n") + "\n\n"
        + String(repeating: function, count: 8)
}

/// What stands in front of a random token and names something else than the token.
private let fronts = [
    "<meta charset='utf-8'><p>", "Content-Type: text/html; charset=utf-8 ",
    "<img src=\"icon.svg\"> <b>", "see commit fix login, then use ", "| uuid | abc | ",
    "the public address is wrong, try ", "{\"font\": \"Arial\", \"value\": \"",
]

/// Lines that hold nothing secret in a text of any length.
private let harmless = [
    "\"sum\": \"" + random(43, seed: 5) + "=\"",
    "\"clientToken\": \"" + random(32, seed: 6) + "\"",
    "tls.crt: LS0tLS1CRUdJTiBDRVJU" + "SUZJQ0FURS0tLS0t" + random(80, seed: 7),
    "api_token: '@CF_WORKERS_API_TOKEN'",
    "key set(ContentEncryptionKey, token=jwa.A128CBC_HS256)",
    "\"tokenHint\": \"\u{63D2}\u{5165}\u{5206}\u{949F}\u{FF0C}00 ~ 59\"",
    "\"token\": \"k4.pid." + random(44, seed: 8) + "\"",
    "\"token\": \"0x" + String(repeating: "A0b8", count: 10) + "\"",
    "credentials: settings.age.secrets.cache.path",
    "d: \"M4 10h12v2H4zm0-4h12v2H4zm0-9v3H9v1h1v6H5v-6h1v-1H5V9c0-2.21 8h8v2H4z\"",
]

struct SecretDetectorTableTests {
    private let detector = SecretDetector()

    @Test(arguments: fronts)
    func wordsInFrontDoNotHideAToken(front: String) {
        for count in [32, 40, 48, 64] {
            let found = (1...40 as ClosedRange<UInt32>).filter { seed in
                let key = random(count, seed: seed) + "7"
                let text = front + key + (front.hasSuffix("\"") ? "\"}" : "")
                return detector.detect(in: text).contains { text[$0.range].contains(key) }
            }
            // One in a hundred random values looks too even.
            #expect(found.count >= 38)
        }
    }

    @Test(arguments: harmless)
    func leavesOutWhatIsPublic(line: String) {
        #expect(detector.detect(in: line).isEmpty)
    }

    @Test func leavesOutManyValuesUnderOneName() {
        let lines = (1...6).map { "    \"vector\": \"k4.wrap." + random(48, seed: $0) + "\"," }
        #expect(detector.detect(in: source(with: lines)).isEmpty)
    }

    @Test(arguments: ["api_key", "db_pass", "token"])
    func keepsManyValuesUnderTheNameOfACredential(name: String) {
        let lines = (1...6).map { "    \"\(name)\": \"" + random(48, seed: $0) + "\"," }
        #expect(detector.detect(in: source(with: lines)).count == 6)
    }

    @Test func keepsTheKeyWithinATable() {
        let key = random(40, seed: 90)
        let lines =
            (1...6).map { "    \"vector\": \"k4.wrap." + random(48, seed: $0) + "\"," }
            + ["    api_key: \"\(key)\""]
        let text = source(with: lines)
        #expect(detector.detect(in: text).map { String(text[$0.range]) } == [key])
    }

    @Test func leavesOutAListOfNumberedNames() {
        let lines = (1...12).map { "    token: \"holder\($0)\"," }
        #expect(detector.detect(in: source(with: lines)).isEmpty)
    }

    @Test func keepsAKeyThatANoteRepeats() {
        let key = random(40, seed: 91)
        let text = (1...4).map { "key \($0): \(key) ok\n" }.joined()
        #expect(detector.detect(in: text).count == 4)
    }

    @Test(arguments: [32, 40, 48, 64])
    func keepsKeysBelowEachOther(count: Int) {
        let keys = (1...3).map { random(count, seed: $0) + "7" }
        let text = keys.joined(separator: "\n")
        #expect(detector.detect(in: text).map { String(text[$0.range]) } == keys)
    }

    @Test(arguments: ["let x = \"", "x = \"", "var n=\""])
    func aVariableOfOneLetterIsNoPartOfAPublicKey(front: String) {
        #expect(!detector.detect(in: front + random(40, seed: 93) + "\"").isEmpty)
    }

    /// Vault calls the token that gives access `client_token` and makes a UUID of it.
    @Test func keepsTheTokenOfAClient() {
        let id = "5b1a0318-679c-9c45" + "-e5c6-d1b9a9035d49"
        let text = "\"accessor\": \"\",\n\"client_token\": \"\(id)\",\n"
        #expect(detector.detect(in: text).map { String(text[$0.range]) } == [id])
    }

    @Test func aKeyOfFewLettersIsNoOutline() {
        let key = "461z902a7z3zzzzz" + "8125z670zz9z4381"
        #expect(detector.detect(in: "@secret = \"\(key)\"").count == 1)
    }

    @Test func leavesOutARunThatAFileRepeats() {
        let id = random(40, seed: 92)
        let lines = (1...4).map { "    open(\"\(id)\", \($0))" }
        #expect(detector.detect(in: source(with: lines)).isEmpty)
    }

    @Test(arguments: ["ENCRYPTION_KEY", "SIGNING_KEY", "token"])
    func keepsANamedKeyThatAFileRepeats(name: String) {
        let key = random(40, seed: 93)
        let lines = (1...4).map { _ in "\(name)=\(key)\n" }
        #expect(detector.detect(in: source(with: lines)).count == 4)
    }

    @Test(arguments: [16, 20, 24, 29])
    func keepsAGeneratedPasswordThatAFileRepeats(count: Int) {
        // By chance a few look like words with digits in them.
        let found = (1...40 as ClosedRange<UInt32>).filter { seed in
            let line = "let password = \"" + random(count, seed: seed * 7) + "\""
            let text = source(with: Array(repeating: line, count: 4))
            return detector.detect(in: text).count == 4
        }
        #expect(found.count >= 36, "\(found.count) of 40")
    }

    /// What else a text holds takes nothing from a password with a label.
    @Test func keepsAPasswordThatStandsElsewhereAsWell() {
        let password = "gar" + "ten42"
        let twice = "password: \(password)\npassword_confirmation: \(password)"
        #expect(detector.detect(in: twice).count == 2)
        for text in [
            "DB_USER=\(password)\nDB_PASSWORD=\(password)",
            "DB_PASSWORD=\(password)\nDB_USER=\(password)",
        ] {
            #expect(detector.detect(in: text).map { String(text[$0.range]) } == [password])
        }
        let letters = "Passwort ist Tq" + "RGWBNzJ (mit grossem Anfang)\n\n"
        #expect(detector.detect(in: String(repeating: letters, count: 3)).count == 3)
    }

    // Typed on its own: inside `@Test` the compiler of Xcode 27.3 gives up on the expression.
    private static let numberedWords: [String] = [
        "gar" + "ten42", "Gar" + "ten42", "Gar" + "ten7", "haus" + "_42", "tas" + "se21",
        "Ab" + "12", "hu" + "nd7", "tiger.Re" + "gen12",
    ]

    /// A word with a number is a password behind its label, whatever follows it or uses it again.
    @Test(arguments: numberedWords)
    func keepsAWordWithANumberInASentence(password: String) {
        for form in [
            "Passwort: #, bitte nicht weitergeben", "Benutzer: anna, Passwort: #, Port: 22",
            "Gast-WLAN (Passwort: #)", "Passwort: #; danke", "ssh #@nas\npassword: #",
            "Passwort: #\n\nMit # kommst du auch ins WLAN.",
            "Das Passwort ist #. Mit # kommst du auch ins WLAN.",
            "Passwort f\u{FC}r das NAS: #, bitte nicht weitergeben",
            "Passphrase: #, bitte nicht weitergeben", "the password is #, thanks",
            "name,password,role\nanna,#,admin", "| Name | Passwort |\n|---|---|\n| # | # |",
        ] {
            let text = form.replacingOccurrences(of: "#", with: password)
            let found = detector.detect(in: text).map { String(text[$0.range]) }
            #expect(found == [password], "\(form)")
        }
    }

    /// The examples of docs/secret-detection.md: `#` stands for the word, which names a credential.
    @Test(arguments: [
        ("pw: #12", true), ("pw: #12, danke", true), ("Das Passwort ist #12", true),
        ("Das Passwort ist #12, danke", true), ("pw: #1", true), ("pw: #1, danke", false),
        ("Passwort: #12", true), ("Passwort: #12, danke", true), ("Passwort: #1!", true),
        ("Passwort: #", false),
    ])
    func judgesAPasswordThatNamesOne(form: String, isFound: Bool) {
        let text = form.replacingOccurrences(of: "#", with: "Pass" + "wort")
        #expect(detector.detect(in: text).count == (isFound ? 1 : 0))
    }

    // Typed on its own: inside `@Test` the compiler of Xcode 27.3 gives up on the expression.
    private static let commonPasswords: [(line: String, isFoundInSettings: Bool)] = [
        ("Passwort: Pass" + "wort123", false), ("pw: Pass" + "wort123", true),
        ("password: Adm" + "in123!", false), ("password: abcd1234" + "efgh5678", false),
    ]

    /// The examples of docs/secret-detection.md for a long file of settings.
    @Test(arguments: commonPasswords)
    func judgesCommonPasswordsByTheLengthOfTheText(line: String, isFoundInSettings: Bool) {
        let servers = (1...50).map {
            "  - host: server-\($0)\n    port: 8080\n    region: eu-west\n"
        }
        .joined()
        #expect(detector.detect(in: line).count == 1)
        #expect(detector.detect(in: servers + line).count == (isFoundInSettings ? 1 : 0))
    }

    @Test func leavesOutTheNameAgainInAFileOfCode() {
        let line = "let password = \"Pass" + "word12\""
        #expect(detector.detect(in: source(with: [line])).isEmpty)
        #expect(detector.detect(in: line).count == 1)
    }

    /// The same places with the name of a variable.
    @Test(arguments: [
        "password: refreshToken2)", "password: userPassword12, user", "password = dbSecret21;",
    ])
    func leavesOutVariablesBehindAPassword(text: String) {
        #expect(detector.detect(in: text).isEmpty)
    }

    @Test func keepsPasswordsInALongFileOfSettings() {
        let servers = (1...50).map {
            "  - host: server-\($0)\n    port: 8080\n    region: eu-west\n"
        }
        .joined()
        let shared =
            "POSTGRES_USER=ac" + "me2024\nPOSTGRES_DB=ac" + "me2024\nPOSTGRES_PASSWORD=ac"
            + "me2024\n"
        #expect(detector.detect(in: servers + shared).count == 1)
        let accounts = [
            "garten", "birnen", "wolken", "steine", "voegel", "lampen", "blumen", "haeuser",
            "regen1",
        ]
        .enumerated().map { "  - user: anna\n    password: \($1)\(($0 * 37 + 21) % 90 + 10)\n" }
        .joined()
        #expect(detector.detect(in: servers + accounts).count == 9)
    }

    @Test func keepsAKeyBehindACertificate() {
        let block =
            "-----BEGIN CERTIFICATE-----\n\(random(64, seed: 95))\n-----END CERTIFICATE-----\n"
        let key = random(40, seed: 96)
        let text = block + "ENCRYPTION_KEY=\(key)"
        #expect(detector.detect(in: text).map { String(text[$0.range]) } == [key])
    }
}

/// Cells whose column or neighbour names a credential.
@Suite struct SecretDetectorCellTests {
    private let detector = SecretDetector()

    private func values(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    private static let words = "Copper!Lantern" + "4821"
    private static let starred = "Copper_Lantern" + "4821*"
    private static let hex = "4be81f09c6d2" + "7a53e90b1fd8"

    private static let theNamedCell: [(template: String, value: String)] = [
        ("\"url\",\"username\",\"password\"\n\"https://a.example.ch\",\"anna\",\"%\"", words),
        ("\"url\",\"username\",\"password\"\n\"https://a.example.ch\",\"anna\",\"%\"", starred),
        ("service,api key\nmailer,%", hex), ("service\tapi key\nmailer\t%", hex),
        ("| Service | Token |\n|---|---|\n| Mailer | % |", words),
        ("<tr><td>Passwort</td><td>%</td></tr>", words),
        ("<dl><dt>API key</dt><dd><code>%</code></dd></dl>", hex),
        (
            "<table><tr><th>Host</th><th>Password</th></tr><tr><td>nas</td><td>%</td></tr></table>",
            words
        ),
    ]

    @Test(arguments: theNamedCell)
    func findsTheNamedCell(template: String, value: String) {
        let text = template.replacingOccurrences(of: "%", with: value)
        for text in [text, text + "\n"] { #expect(values(text) == [value], "\(text)") }
    }

    private static let harmless: [String] = [
        "\"url\",\"username\",\"password\"\n\"https://a.example.ch\",\"anna\",\"\"",
        "\"url\",\"username\",\"password\"\n\"https://a.example.ch\",\"anna\",\"********\"",
        "service,api key\nmailer,REDACTED_1a2b3c", "key,name\n\(hex),mailer",
        "\"service\",\"api key\"\n\"mailer\",\"<removed>\"",
        "service\tapi key\nmailer\t********",
        "| Service | Token |\n|---|---|\n| Mailer | [REDACTED] |",
        "| Service | Token |\n|---|---|\n| Mailer | **** |",
        "service,commit\nmailer,\(hex)", "| Service | Token |\n|---|---|\n| Mailer | yes |",
        "<tr><td>Passwort</td><td>required</td></tr>", "<tr><td>Commit</td><td>\(hex)</td></tr>",
        "<tr><td>Passwort</td><td>[REDACTED]</td></tr>", "<dt>API key</dt><dd>a string</dd>",
        "<table><tr><th>Name</th><th>Password</th></tr><tr><td>Length</td><td>12 characters</td></tr>",
        "<table><tr><th>Password</th><th>Commit</th></tr><tr><td>none</td><td>\(hex)</td></tr>",
    ]

    @Test(arguments: harmless)
    func whatLooksAlikeHoldsNoSecret(text: String) {
        for text in [text, text + "\n"] { #expect(values(text) == [], "\(text)") }
    }
}
