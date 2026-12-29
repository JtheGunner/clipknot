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
