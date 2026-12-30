import Foundation
import Testing

@testable import ClipKnotCore

/// Credentials people write to each other in sentences, lists and tables.
struct SecretDetectorProseTests {
    private let detector = SecretDetector()

    private func values(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    /// Put together here, so that no source line holds what looks like a real password or key.
    private static let words = "Lemon-kaffee" + "1557*"
    private static let marked = "Saddle#" + "Orbit2959!"
    private static let random = "xK9m" + "Pq2LwTz4"
    private static let chain = "garden-stone" + "-rocket-93"
    private static let letters = "Tq" + "RGWBNzJ"
    private static let symbols = "G=K_2" + "iEnkRDD2$x"
    private static let hex = "9acf34ff1e738bcd" + "6d5daf102a8cfcb8"

    @Test(arguments: [
        ("Das Passwort für den Testserver lautet jetzt %", words),
        ("Passwort isch %, gäll", marked),
        ("the sudo password for that box is % if you need it", chain),
        ("kannst du dich einloggen? user anna pw % danke", random),
        ("VPN-Benutzer anna, Kennwort %. Bitte ändern.", random),
        ("Passwort (%) bitte nicht weitergeben", words),
        ("Das Passwort ist „%“.", marked),
        ("Le mot de passe est « % »", words),
        ("La contraseña es %", words),
        ("Kennwort（%）", marked),
        ("Passwort wurde auf % geändert", words),
        ("% ist das Passwort", words),
        ("log in as deploy with % please", marked),
        ("Login: anna / %", words),
        ("> What was the login again?\n\nIt's anna and % - same as before.", marked),
        ("The API key is %, see below", hex),
        ("the Twilio key % is for the fallback", hex),
        ("<Pass>%</Pass>", words),
        ("key=&quot;SmtpPassword&quot; value=&quot;%&quot;", random),
    ])
    func findsTheValueASentenceTells(template: String, value: String) {
        #expect(values(template.replacingOccurrences(of: "%", with: value)) == [value])
    }

    @Test(arguments: [
        "| Umgebung | Benutzer | Passwort |\n|---|---|---|\n| Abnahme | anna | % |",
        "|| Host || Passwort || Notiz ||\n| nas | % | alt |",
        "user,password\nanna,%\n",
        "Name;Kennwort;Rolle\nanna;%;admin",
        "host\tpassword\ndb\t%",
        "NAME    USER    PASSWORD\nnäs     root    %",
        " id | credential | since\n----+------------+------\n  1 | % | 2026",
    ])
    func findsTheColumnOfATable(template: String) {
        let text = template.replacingOccurrences(of: "%", with: Self.marked)

        #expect(values(text) == [Self.marked])
    }

    // Typed on its own: inside `@Test` the compiler of Xcode 27.3 gives up on the expression.
    private static let labelledShortValues: [(template: String, value: String)] = [
        ("Passwort: %", "Test" + "123"), ("Password: %", "Sommer" + "24"), ("pw: %", "hund" + "77"),
        ("Kennwort = %", "Ab" + "12"), ("Das Passwort ist %.", "Hund" + "77"),
        ("| Gerät | Passwort |\n|---|---|\n| NAS | % |", "Ab" + "12"),
        ("PIN: %", "48" + "21"), ("PUK: %", "12345" + "678"), ("Die PIN ist %", "48" + "21"),
        ("| Gerät | PIN |\n|---|---|\n| Tür | % |", "48" + "21"),
        ("Your verification code is %", "4829" + "13"), ("Sicherheitscode: %", "4829" + "13"),
    ]

    @Test(arguments: labelledShortValues)
    func findsAShortValueBehindAClearLabel(template: String, value: String) {
        #expect(values(template.replacingOccurrences(of: "%", with: value)) == [value])
    }

    @Test(arguments: [
        "password is required", "Passwort ist falsch", "Passwort: falsch", "Passwort: ändern",
        "password: string", "password: none", "password: optional", "token is invalid",
        "Das Passwort ist 8-stellig", "The password is 12 characters long",
        "Password: min. 8 Zeichen", "The password is SHA256 hashed",
        "<input type=\"password\" data-value=\"none\">",
        "Passwort geändert am 12.03.2024", "The API key is optional since v2.4.1-beta.3",
        "Passwort vergessen? Ticket CLIPK-2471 eröffnen", "Login: anna.lang24@firma.example",
        "Login: https://portal.example.org/login2024", "Login failed for order RE-2024-00123",
        "The password is stored in /etc/app/config.yml", "See secrets-v2.yaml for the password",
        "fixes the login in owner/project#2119", "get '/password' => 'user_passwords#edit'",
        "username, password\nfoo, bar", "| Option | Type |\n|---|---|\n| password | string |",
        "password: required|min8", "login(password: Ab12)", "password: <b>Ab12</b>",
        "login(pin: 4821)", "password: Ab12)",
        "pin: 13", "PIN 4", "pin_count = 1024", "GPIO pin 1024", "pin==1024", "tan: 1234",
        "password_length: 1234", "code: 4000", "Error code: 1045", "PIN: 2024-01",
    ])
    func leavesWordsOfProseAlone(text: String) {
        #expect(values(text) == [])
    }

    /// So far from any word that neither a digit nor a known form is needed.
    @Test(arguments: [
        ("Feb  7 18:22:41 web-2 app[71]: login ok user=anna pass=% ip=10.0.3.7", letters),
        ("Passwort: %", letters), ("pass = %", symbols), ("Passwort – %", symbols),
        ("| Umgebung | Passwort |\n|---|---|\n| Abnahme | % |", symbols),
        ("password -> %", symbols), ("The password is %", "P@ss!" + "word9"),
    ])
    func findsWhatNoLanguageSpells(template: String, value: String) {
        #expect(values(template.replacingOccurrences(of: "%", with: value)) == [value])
    }

    @Test(arguments: [
        ("The password has expired, try % instead, that one has write access", random),
        ("Altes Passwort geht nicht mehr. Nimm mal %", marked),
        ("Subject: your new password\n\nHi Anna,\n%\nBest, IT", symbols),
        ("password?\n\n> %", symbols), ("Passwort NAS %", marked),
    ])
    func findsWhatAMessageHandsOver(template: String, value: String) {
        #expect(values(template.replacingOccurrences(of: "%", with: value)) == [value])
    }

    @Test(arguments: [
        ("Karte vom Tor (PIN: %)", "48" + "21"), ("Tresor (PIN %)", "48" + "21"),
        ("Gast-WLAN (Passwort: %)", "Test" + "123"), ("pwd = %", "tiger." + "Regen12"),
    ])
    func findsAShortValueInARemark(template: String, value: String) {
        #expect(values(template.replacingOccurrences(of: "%", with: value)) == [value])
    }

    @Test(arguments: [
        "try \(random) instead, that one has write access",
        "password rejected again, does VPN-Gateway2 work for you?", "if (pin: 4821) {",
        "password: XMLHttpRequest", "password: GraphQLSchema", "Passwort: Kaltwasserpumpe",
        "MYSQL_PASSWORD=password\nMYSQL_DB=mysql", "Password: $VPN_PASSWORD",
        "passwd: dbpasswd", "u.passwd = pwd[:pw_passwd]", "bypass: tiger." + "Regen12",
        "verifies a password using the `pbkdf2_sha256` algorithm",
    ])
    func leavesNamesAndAbbreviationsAlone(text: String) {
        #expect(values(text) == [])
    }

    @Test func leavesTheHashOfAPasswordAlone() {
        #expect(values("An example hash (of `password`) is `\(Self.hex)`.") == [])
        #expect(values("The public key is \(Self.hex)") == [])
    }
}

/// Values that stand alone on a line, in a sentence or in a long text, and what looks like them.
@Suite struct SecretDetectorLineTests {
    private let detector = SecretDetector()

    private func values(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    private static let words = "Copper!Lantern" + "4821"
    private static let random = "vT7q" + "Lm2XbR9w"
    private static let generated = "k8!wQ0b@" + "$v2mRkPt"
    private static let key = "hR8tK2vQ9m" + "Xz4LpW7bNcF3"
    private static let hex = "9acf34ff1e738bcd" + "6d5daf102a8cfcb8"
    private static let shortHex = "4be81f09c6d2" + "7a53e90b1fd8"

    private func expectFound(_ template: String, _ value: String) {
        let text = template.replacingOccurrences(of: "%", with: value)
        for text in [text, text + "\n"] { #expect(values(text) == [value], "\(text)") }
    }

    /// No value but `generated` is one that would be found without the line around it.
    private static let loneValues: [(template: String, value: String)] = [
        ("API key:\n%", hex), ("## API key\n\n%", hex), ("API key\n```\n%\n```", shortHex),
        ("## API-Schlüssel\n%", hex), ("**Token:**\n%", key),
        ("Here is the token for the mailer:\n\n%", shortHex),
        ("Here is the password for the mailer:\n%", words), ("# db password\n%", random),
        ("https://nas.example.ch\nanna\n%", random), ("nas.example.ch\nanna\n%", random),
        ("anna@example.ch\n%", random), ("%\n\nthat's the new wifi password", random),
        ("%\nthis is the API key for the mailer", hex), ("%\nthats the password", random),
        ("%\nit's the password for the NAS", random), ("%\nthat is my password", random),
        ("%\ndas ist das Passwort", random), ("%\ndies ist mein Passwort", random),
        ("%", generated), ("%\nCan you try this one?", generated),
    ]

    @Test(arguments: loneValues)
    func findsAValueAloneOnItsLine(template: String, value: String) {
        expectFound(template, value)
    }

    @Test(arguments: [
        "openssl rand -hex 16", "pwgen -s 12 1", "makepasswd --chars 12", "apg -n 1 -m 12",
        "bw generate -uln --length 12", "head -c 9 /dev/urandom | base64", "wg genkey", "wg genpsk",
        "python3 -c 'import secrets; print(secrets.token_hex(6))'",
        "python3 -c 'import secrets; print(secrets.token_urlsafe(9))'", "cat db-password.txt",
        "echo $DB_PASSWORD", "printenv DB_PASSWORD", "pass show mail/password",
        "op read op://office/db/password", "type password.txt",
        "security find-generic-password -w -s db", "vault kv get -field=password secret/db",
        "gh auth token",
    ])
    func findsWhatACommandPrints(command: String) {
        expectFound("$ \(command)\n%", Self.hex)
        for output in [
            "********", "<password>", "[REDACTED]", "REDACTED_1a2b3c", "error: no such item",
        ] {
            #expect(values("$ \(command)\n\(output)") == [], "\(command): \(output)")
        }
    }

    @Test(arguments: [
        "user", "username", "login", "email", "mail", "account", "benutzer", "benutzername",
        "konto", "name",
    ])
    func findsAPasswordBelowAnAccount(label: String) {
        expectFound("\(label): anna\n%", Self.random)
        for below in ["********", "<password>", "REDACTED_1a2b3c", "server-room-12"] {
            #expect(values("\(label): anna\n\(below)") == [], "\(label): \(below)")
        }
    }

    @Test(arguments: [
        "network key", "wifi key", "wi-fi key", "wlan key", "network security key",
        "WLAN-Schlüssel", "WLANSchlüssel", "Netzwerkschlüssel", "Sicherheitsschlüssel",
        "gemeinsamer Schlüssel", "SSID Garden, key", "WiFi Garden, key", "Wi-Fi Garden, key",
        "WLAN Garden, key",
    ])
    func readsTheKeyOfANetworkLikeAPassword(name: String) {
        expectFound("\(name): %", Self.words)
        for value in ["********", "<password>", "[REDACTED]", "REDACTED_1a2b3c", "WPA2"] {
            #expect(values("\(name): \(value)") == [], "\(name): \(value)")
        }
    }

    @Test(arguments: [
        "old", "api", "access", "deploy", "auth", "client", "webhook",
    ])
    func findsAKeyInFrontOfItsName(word: String) {
        let name = word == "old" ? "old API token" : "\(word) token"
        for link in ["is the", "was the", ", it's the", ", that's the"] {
            expectFound("%\(link.hasPrefix(",") ? "" : " ")\(link) \(name).", Self.hex)
            for value in ["********", "<token>", "[REDACTED]", "REDACTED_1a2b3c"] {
                #expect(values("\(value) \(link) \(name).") == [], "\(value) \(link) \(name)")
            }
        }
        #expect(values("\(Self.hex) is the \(name) refresh commit") == [])
    }

    private static let valuesInASentence: [(template: String, value: String)] = [
        ("SSID Garden, key %", words), ("The network key is %", words),
        ("WLAN-Schlüssel: %", words), ("% is the API key", hex),
        ("Please revoke %, it's the old deploy token.", hex), ("Please use %.", key),
        ("Try the other one (%) instead", key), ("Passwort\t%", words),
        ("% ist das alte Passwort.", words), ("% war mein alter API-Token.", hex),
    ]

    @Test(arguments: valuesInASentence)
    func findsAValueInASentence(template: String, value: String) {
        expectFound(template, value)
    }

    /// The text is long enough to be judged as a document.
    private static let valuesInALongText: [(template: String, value: String)] = [
        ("## API key\n\n%", hex), ("API key: %", shortHex), ("Password:\n%", generated),
    ]

    @Test(arguments: valuesInALongText)
    func findsAValueInALongText(template: String, value: String) {
        let prose = String(
            repeating: "The mailer sends one message a day. Nobody has to restart it.\n", count: 60)
        expectFound(prose + template, value)
        expectFound(prose + template + "\n" + prose + "The end", value)
    }

    private static let harmless: [String] = [
        // Alone on a line, but no value or no name for it.
        "## Password policy\n\nPassword-Policy2024", "Commit:\n\(hex)", "SHA-256\n\(hex)",
        "$ git rev-parse HEAD\n\(hex)", "$ sha256sum token.txt\n\(hex)", hex, "Release-2024.12!",
        "user: anna\nserver-room-12", "anna@example.ch\nRechnung-2024-118",
        "\(hex)\nthat's the commit for the token refresh", "Token count:\n128000",
        "## API key\n\n[REDACTED]", "API key:\n****************", "Password:\n<your-password>",
        "Password:\nREDACTED_1a2b3c", "API key:\n${API_KEY}",
        "$ cat db-password.txt\ncat: db-password.txt: No such file or directory",
        // In a sentence.
        "\(hex) is the token refresh commit", "\(hex) is the checksum", "The primary key is \(hex)",
        "SSID Garden, key rotation is off", "The network key is required",
        "REQUEST_ID=\(key)", "x-amz-version-id: \(key)", "TraceId: \(hex)",
        "Please use IPv6-Tunnel2024.",
        "Please use <token>.", "Please use REDACTED_1a2b3c.", "Try the other one (<token>) instead",
        "Try the other one (REDACTED_1a2b3c) instead", "Passwort\t********", "Passwort\t<password>",
        "<password> ist das alte Passwort.", "SSID Garden, key ********",
        // Next to a line that says what the value is.
        "https://nas.example.ch\nanna\n********", "anna@example.ch\n<password>",
        "[REDACTED]\n\nthat's the new wifi password", "********\nthis is the API key",
        "**Token:**\n<token>", "## API-Schlüssel\n[REDACTED]",
        // The IDs of requests.
        "X-Request-Id: \(key)", "span_id=\(key)", "correlation-id: \(key)", "version_id=\(key)",
        // The names of things.
        "pvc-0f8fad5b-d9cb-469f-a165-70867728950e", "vpc-0d7a4c91be25f3a68",
        "deployment/mail-writer-6d9f7c8b54-qx7mz", "targetgroup/web-front/9c4e1f7a2b3d5e60",
    ]

    @Test(arguments: harmless)
    func whatLooksAlikeHoldsNoSecret(text: String) {
        for text in [text, text + "\n"] { #expect(values(text) == [], "\(text)") }
    }

    @Test(arguments: [
        "vpc", "subnet", "sg", "eni", "ami", "igw", "rtb", "acl", "nat", "vol", "snap", "eipalloc",
        "pvc", "pv", "lt",
    ])
    func theNumberOfAThingInACloudIsNoSecret(kind: String) {
        for number in ["0d7a4c91be25f3a68", "0f8fad5b-d9cb-469f-a165-70867728950e"] {
            for text in ["\(kind)-\(number)", "Restart \(kind)-\(number) first."] {
                #expect(values(text) == [], "\(text)")
            }
        }
        // Behind the name of a password it is one.
        expectFound("password: %", "\(kind)-" + "Tiger!Lamp4821")
    }

    /// In a manual a name without a value, or with a redacted one, stays plain text.
    @Test func aNameInALongTextIsNoSecret() {
        let prose = String(
            repeating: "The mailer sends one message a day. Nobody has to restart it.\n", count: 60)
        for line in [
            "## API key\n\n[REDACTED]", "API key: <your-key>", "API key: REDACTED_1a2b3c",
            "Password:\n********", "The API key of the commit \(Self.shortHex) was removed.",
        ] {
            #expect(values(prose + line + "\n" + prose) == [], "\(line)")
        }
    }

    private static let blackedOut: [String] = [
        "REDACTED_1a2b3c", "redacted-7f3a", "MASKED_VALUE_01", "****5678", "sk-...a1B2",
        "XXXXXXXXXXXXAB12", "process.env.DB_PASSWORD", "vault:secret/data/db#password",
        "@@DB_PASSWORD2@@", "censored_4f2a", "sanitized-2024", "sanitised-2024", "anonymized_1a2b",
        "anonymised_1a2b", "HIDDEN_VALUE_2", "REMOVED-7F3A", "import.meta.env.API_KEY",
    ]

    @Test(arguments: blackedOut)
    func aBlackedOutValueIsNoSecret(value: String) {
        for name in ["DB_PASSWORD=", "password: ", "api_key = \"", "- token: "] {
            let text = name + value + (name.hasSuffix("\"") ? "\"" : "")
            #expect(values("host: db.example.ch\n" + text) == [], "\(text)")
            #expect(values("host: db.example.ch\n" + text + "\n") == [], "\(text)")
        }
    }

    /// Only the build of a value blacks it out, not a word in it.
    private static let notBlackedOut: [String] = [
        "Redacted!" + "Tiger2024x", "Hidden-" + "tiger!2024", "xxxxTiger" + "!Lamp2024",
    ]

    @Test(arguments: notBlackedOut)
    func aPasswordWithSuchAWordStaysOne(value: String) {
        expectFound("DB_PASSWORD=%", value)
    }

    private static let repeated: [String] = [
        "$ cat token\n", "user: a\n", "API key:\n\n", "```\n", "Kx7!mPq2$vRw\n", "a b c d *\n",
        "network key ", "that's the ", "\n", "Creds: a b\n", "anna@example.ch:x\n",
    ]

    @Test(arguments: repeated)
    func scanStaysLinear(unit: String) {
        func text(_ halves: Int) -> String {
            String(repeating: unit, count: halves * 80_000 / unit.utf8.count)
        }
        WorkMeter.expectLinearGrowth(
            from: text(1), to: text(2),
            atMost: WorkCount(
                regions: 125_000_000, regexCharacters: 1_000, regexBacktracking: 100,
                allocatedBytes: 90_000_000)
        ) { _ = detector.detect(in: $0) }
    }
}
