import Foundation
import Testing

@testable import ClipKnotCore

/// Values as a service would draw them, always the same ones. They are put together at run time,
/// so that no literal in this file looks like a real key.
private enum Key {
    static let alphanumeric = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"

    static func chars(_ count: Int, _ alphabet: String = alphanumeric) -> String {
        let letters = Array(alphabet)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15 &+ UInt64(count)
        return String(
            (0..<count).map { _ in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return letters[Int(state >> 33) % letters.count]
            })
    }

    static func hex(_ count: Int) -> String { chars(count, "0123456789abcdef") }
    static let uuid = [8, 4, 4, 4, 12].map { hex($0) }.joined(separator: "-")
    static func base64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }
}

/// A text with a secret in it: what stands in front of it, the secret, what follows.
private struct Sample: Sendable, CustomTestStringConvertible {
    let before: String
    let secret: String
    let after: String

    init(_ before: String, _ secret: String, _ after: String = "") {
        self.before = before
        self.secret = secret
        self.after = after
    }

    var text: String { before + secret + after }
    var testDescription: String { text }
}

private let compositeKeys = [
    Sample("bot = Bot(\"", "7299363101:AA" + Key.chars(33), "\")"),
    Sample("", Key.chars(14) + ".atlas" + "v1." + Key.chars(67)),
    Sample("", "1/1202602427851672:" + Key.hex(32)),
    Sample("", "2/1202602427851672/1991191758838876:" + Key.hex(32)),
    Sample("key: ", Key.chars(11) + ":APA" + "91b" + Key.chars(134)),
    Sample("", "MT" + Key.chars(22) + ".G4b" + "x7Q." + Key.chars(38)),
    Sample("", "00D" + Key.chars(12) + "!" + Key.chars(96)),
    Sample("facebook ", "1477036645700765|" + Key.chars(27)),
    Sample("client secret ", Key.chars(3) + "8Q~" + Key.chars(34)),
    Sample(
        "CONVEX_KEY=",
        "prod:calm-otter-123|ey" + "J" + Key.chars(20) + ".ey" + "J2Ij8xfQ9.Zk"
            + Key.chars(20)),
    Sample(
        "\"", "https://hooks.slack" + ".com/workflows/T0ABCDEFG/A0ABCDEFG/" + Key.chars(24), "\""),
    Sample("url: ", "https://discord" + ".com/api/webhooks/112233445566778899/" + Key.chars(68)),
    Sample("", "http://chat.example.com:8065/hooks/" + Key.chars(26)),
    Sample("", "jdbc:oracle:thin:app/x9K" + "mQ2@db.example.com:1521/ORCL"),
]

private let prefixedKeys = [
    Sample("", "dp.audit." + Key.chars(43)),
    Sample("", "tskey" + "-api-AAAAAAAAAAAA-" + Key.chars(24)),
    Sample("", "sk-" + Key.hex(32)),
    Sample("", "bpk-" + Key.hex(32)),
    Sample("", "sdk-" + Key.uuid),
    // Services nobody knows: the shape of the key has to do.
    Sample("", "zentro_live_" + Key.chars(24)),
    Sample("", "zen-" + Key.hex(32)),
    Sample("see ", "zentro_" + Key.hex(40), " there"),
    Sample("", "ze_pat_" + Key.chars(36)),
]

private let namedKeys = [
    Sample("customerio_key = ", Key.hex(20)),
    Sample("Pepipost access key: ", Key.hex(32)),
    Sample("mailjet = ", Key.uuid),
    Sample("API Key\n", Key.hex(32)),
    Sample("Using Key=", Key.hex(32)),
    Sample("ZENTRO_KEY=", Key.hex(40)),
    Sample("the zentro api key ", Key.hex(40), " is old"),
    Sample("new ZentroClient(\"", Key.hex(32), "\")"),
    Sample("https://mainnet.infura.io/v3/", Key.hex(32)),
    Sample("PRIVATE_KEY=0x", Key.hex(64)),
]

private let pairs = [
    Sample("", Key.chars(20) + ":" + Key.chars(40)),
    Sample("use ", Key.hex(8) + "." + Key.chars(32), " here"),
    Sample("", "27868849675:" + Key.chars(35)),
    Sample("- ", Key.chars(16) + "~" + Key.chars(32)),
    Sample("", Key.hex(32) + ":" + Key.hex(32)),
    Sample("\"", "zentro." + Key.chars(32), "\""),
    Sample("", "zen_live_" + Key.chars(43)),
]

private let cuedKeys = [
    Sample("the token is ", Key.hex(32)),
    // Without a digit it could be a name in camel case, which stays harmless.
    Sample("API-Schlüssel: ", "7" + Key.chars(15)),
    Sample("Zugangsschlüssel ", Key.chars(24)),
    Sample("the client secret is ", Key.chars(15) + "4"),
    Sample("hi, ", Key.chars(24), " thanks"),
    Sample("", "https://hooks.example.com/catch/1234567/" + Key.chars(24)),
    Sample("https://files.example.com/a.pdf?se=2026-01-01&sig=", Key.hex(64)),
]

/// Keys of services that do not exist: only their build gives them away.
private let builtKeys = [
    Sample("", "ze.pt." + Key.hex(46)),
    Sample("", "zent-123456789012-9876543210987-" + Key.chars(24)),
    Sample("", "3/1856815946641612/1744113654171164:" + Key.hex(32)),
    Sample("use ", "zv2_pt_" + Key.hex(32) + "_" + Key.hex(10), " here"),
    Sample("\"", Key.chars(14) + ".zentv1." + Key.chars(60), "\""),
    Sample("", "v1.0-" + Key.hex(24) + "-" + Key.hex(146)),
    Sample("<secret>{zentro ABC ", Key.hex(32), "}</secret>"),
    Sample("zentro_api: OAuth ", Key.hex(64)),
    Sample("zentro.login=", Key.hex(40)),
    Sample(filler + "client = \"", "zentro_" + Key.chars(43), "\"\n" + filler),
]

/// A text long enough to be a document, where a random value needs more to count.
private let filler = String(repeating: "for item in list:\n    print(item)\n", count: 80)

private let secretAddresses =
    [
        "https://api.example.com/services/T01AB23CD4/B45EF67GH8/" + Key.chars(24),
        "https://example.com/space/2041873/AB12CD34EF/" + Key.chars(32),
        "https://example.com/triggers/build/" + Key.chars(32),
        "https://example.com/ingest/" + Key.hex(40),
        "https://example.com/ical/me/private-" + Key.hex(32) + "/basic.ics",
    ].map { Sample("url: ", $0) } + [Sample("https://net.example.com/v3/", Key.hex(32))]

private let placedPasswords = [
    Sample("pymysql.connect(host='db', user='app', passwd='", "s3cr" + "et", "')"),
    Sample("Server=db;Uid=sa;Pwd=", "P@ss" + "w0rd", ";"),
    Sample("<add key=\"MailPassword\" value=\"", "Clear" + "text1", "\" />"),
    Sample("<Pass encoding=\"base64\">", Key.base64("TestPass" + "word"), "</Pass>"),
    Sample("<Password><Value>", Key.base64("Blau" + "Meer77x"), "</Value></Password>"),
    Sample("ldap_pwd = '", "Tr0ub" + "4dor&3!", "'"),
    Sample("{\"name\":\"Authorization\",\"value\":\"Basic ", Key.base64("bob:hunter2x"), "\"}"),
    Sample("{\"auths\":{\"ghcr.io\":{\"auth\":\"", Key.base64("bob:hunter2x"), "\"}}}"),
    Sample("kind: Secret\ndata:\n  extra: ", Key.base64("admin:" + "hunter2x"), "\n"),
    Sample("machine example.com login bob password ", "hunter" + "2x"),
    Sample("db.example.com:5432:app:bob:", "hunter" + "2x"),
    Sample("smtp.login('me@example.com', '", "Blau+" + "Meer77", "')"),
    Sample("redis-cli -h cache -a ", "Blau+" + "Meer77", " ping"),
    Sample("username bob password 7 ", "0822455D" + "0A16"),
    Sample("BUNDLE_GEMS__EXAMPLE__COM=", "5c0e91ab:" + "7f24d6b3"),
]

private let privateKeys: [Sample] = {
    let body = "MIIEvQIBADANBgkqh" + "kiG9w0BAQEFAASC" + Key.chars(1_500)
    let file = Key.base64("-----BEGIN RSA " + "PRIVATE KEY-----\n" + Key.chars(1_600))
    return [Sample("String key = \"", body, "\";"), Sample("PRIVATE_KEY_B64=", file, "\n")]
}()

/// Links that let everyone in who has them, and what their parameters say about it.
private let openLinks: [Sample] = [
    Sample("https://example.com/f/report.pdf?expires=1735689600&sign=", Key.hex(64)),
    Sample("https://example.com/f?e=1&sig=sha256%3A", Key.hex(64), "\n"),
    Sample("https://example.com/f?signature=", Key.chars(43), "&page=2"),
    Sample("https://example.com/invite/", Key.chars(24)),
    Sample("https://example.com/account/reset-password/", Key.hex(40), "?lang=en"),
    Sample("open https://example.com/magic-link/", Key.chars(32), " now"),
    Sample("https://example.com/join?code=", Key.chars(32), "&from=mail"),
    Sample("wss://example.com/live?ticket=", Key.chars(40)),
]

/// Keys whose rest follows a pattern, as documentation likes to write them, next to a cue.
private let plainKeys: [Sample] = [
    Sample("Your new API key is acme_live_", "abc123def456" + "ghi789jkl012", " - keep it safe"),
    Sample("let k = \"acme_sk_", "abc123def456" + "ghi789jkl012", "\" // api key"),
]

/// Tools that take a key in a place without a name.
private let toolKeys: [Sample] = [
    Sample("curl https://api.example.com/v1/x -u ", Key.chars(32), ":"),
    Sample("curl https://api.example.com/v1/x \\\n  -u ", Key.hex(40), ":"),
    Sample("printf x | openssl dgst -sha256 -hmac \"", Key.chars(40), "\""),
    Sample("login(\"admin\", \"", "tR7x" + "!q92Lm", "\")"),
    Sample("echo \"", "tR7x" + "!q92Lm", "\" | docker login -u me --password-stdin"),
    Sample("tokens: [\"", Key.hex(32), "\"]"),
    Sample("one-time otp = \"", Key.chars(22) + "==", "\""),
]

private let harmless = [
    "https://example.com/share/how-to-write-a-good-invitation-2024",
    "https://example.com/verify/overview-of-the-interface",
    "https://example.com/list?code=DE&page=2",
    "https://example.com/reset/" + String(repeating: "a1", count: 12),
    "tokens: 4096",
    "secret_key => \"sk_" + "abcdefghijklm" + "nopqrstuvwxyz123\"",
    "GIT_COMMIT=" + Key.hex(40),
    "\"etag\": \"" + Key.hex(32) + "\"",
    "cache_key = \"" + Key.hex(32) + "\"",
    "slack-go/slack v0.6.4 h1:" + Key.chars(43) + "=",
    "release_" + Key.hex(40),
    "main-" + Key.hex(20) + ".js",
    "https://" + Key.hex(32) + "@o1.ingest.example.com/2",
    "https://api.example.com/hooks/overview-of-the-interface",
    "kind: ConfigMap\ndata:\n  extra: " + Key.base64("something long"),
    "connect(user, password=password)",
    "Server=db;Uid=sa;Pwd={password};",
    "smtp.login(user, 'hunter2x')",
    "type WebhookWithToken = RESTPatchAPIWebhookWithTokenJSONBody",
    "docs/" + Key.hex(32) + "/" + Key.hex(32),
    "https://hooks.example.com/docs/getting-started-with-webhooks",
    // Torn or a pattern: no service issues these marks.
    "zentro token - '" + Key.chars(16) + "?" + Key.chars(16) + "'",
    "Using Key=" + Key.chars(14) + "[" + Key.chars(5) + "]" + Key.chars(12),
    "https://example.com/v2/items/" + Key.uuid,
    "https://example.com/a/2041873/b/1873204/" + Key.uuid,
    "https://example.com/v1/" + Key.uuid + "/edit",
    "app-1.0.3-" + Key.hex(40),
    "https://example.com/session:" + Key.chars(32),
    filler + "\"NodeID-" + Key.chars(33) + "\"",
    "redis-cli -a $REDIS_PASSWORD ping",
    "requires password 7 times",
    "Token: see 7299363101:AA",
]

/// A password that no word list holds, short and with a mark.
private let marked = "k9" + "Tr!v" + "Bq2xWe"

/// What names these stands in another line, item or sentence, or in another language.
private let distantNames = [
    Sample("$ acme apikey show\n", Key.chars(24), "\n"),
    Sample(">>> entry.password\n'", "k9" + "Tr3vBq2xWe", "'"),
    Sample("[\"curl\", \"--user\", \"metrics:", "k9" + "Tr3vBq2xWe", "\"]"),
    Sample("args:\n  - --db-password\n  - ", "k9" + "Tr3vBq2xWe", "\n"),
    Sample("The password for the root user. Defaults to `", "k9" + "Tr!vBq2", "`. Must be long."),
    Sample("默认密码为 ", "k9" + "Tr3vBq2x"),
    Sample("password: <code>", "k9" + "Tr3vBq2xWe", "</code>"),
    Sample("Pre-shared key: ", "k9" + "Tr3vBq2xWe"),
    Sample("role id: " + Key.uuid + "\nsecret-id: ", "b7e40c52-83da-4f16-9c2e-" + "51d09af7863b"),
    Sample("CheckPassphrase(hash, []byte(\"", marked, "\"))"),
    Sample("username=johndoe&password=", "A3d" + "dj3w"),
    Sample("const password = '", "MyGarden" + "GrowsEverGreen", "';"),
    Sample("tool --master-user-password '", "Gr33n!" + "Exfil#1", "' --x"),
    Sample("unlock_code = \"", Key.chars(18), "\""),
    Sample("gossip_key: ", Key.chars(24)),
]

private let distantAddresses = [
    Sample("", "https://${DOMAIN}/webhook/" + Key.chars(24)),
    Sample("https://client.example.org/cb?code=", "SplxlOBeZQQY" + "bYS6WxSbIA", "&state=xyz"),
    Sample("https://example.com/x?session=", Key.chars(32)),
    Sample("", "https://example.com/feed/" + Key.chars(32), ".xml"),
    Sample("", "https://example.com/calendar/private-" + Key.chars(32), "/basic.ics"),
]

private let harmlessNeighbours = [
    "$ cat release.sha\n" + Key.hex(40) + "\n",
    "secret-id: " + Key.uuid,
    "args:\n  - --auth-options\n  - ttl=86400\n",
    "https://example.com/feed/latest-news-of-the-week.xml",
    "https://example.com/calendar/2024/11/05/meeting",
    "status_code = \"NotFoundOnServer\"",
    "seed = 1234567890",
    "error_code: E1234567890",
    // The address of an account in Bech32, and an invoice.
    "address = \"bc1" + Key.chars(39, "qpzry9x8gf2tvdw0s3jn54khce6mua7l"),
    "invoice = \"lnbc25m1" + Key.chars(60, "qpzry9x8gf2tvdw0s3jn54khce6mua7l"),
]

@Suite struct SecretDetectorServiceKeyTests {
    private let detector = SecretDetector()

    /// One finding has to cover the whole secret.
    private func expectWhole(_ sample: Sample) {
        let text = sample.text
        let start = text.utf8.index(text.startIndex, offsetBy: sample.before.utf8.count)
        let end = text.utf8.index(start, offsetBy: sample.secret.utf8.count)
        #expect(
            detector.detect(in: text).contains {
                $0.range.lowerBound <= start && $0.range.upperBound >= end
            }, "\(text)")
    }

    @Test(arguments: compositeKeys)
    fileprivate func keyOfSeveralPartsIsFoundWhole(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: prefixedKeys)
    fileprivate func prefixGivesAKeyAway(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: namedKeys)
    fileprivate func nameGivesAHashLikeKeyAway(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: pairs)
    fileprivate func bothPartsOfAPairAreOneKey(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: cuedKeys)
    fileprivate func sentenceOrAddressGivesAKeyAway(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: builtKeys)
    fileprivate func buildGivesAKeyAway(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: secretAddresses)
    fileprivate func structureGivesASecretAddressAway(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: placedPasswords)
    fileprivate func placeGivesAShortPasswordAway(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: openLinks)
    fileprivate func linkThatOpensSomethingIsASecret(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: plainKeys)
    fileprivate func clearPrefixNextToACueIsEnough(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: toolKeys)
    fileprivate func callOfAToolGivesAKeyAway(_ sample: Sample) { expectWhole(sample) }

    @Test func signatureOfALinkEndsAtTheNextParameter() {
        let key = Key.chars(40)
        let text = "https://example.com/f?auth_key=" + key + "&page=2"
        #expect(detector.detect(in: text).map { String(text[$0.range]) } == [key])
    }

    @Test(arguments: privateKeys)
    fileprivate func privateKeyWithoutItsFrameIsFoundWhole(_ sample: Sample) {
        expectWhole(sample)
        #expect(detector.detect(in: sample.text).map(\.kind) == [.privateKey])
    }

    @Test(arguments: distantNames)
    fileprivate func nameMayStandInAnotherPlace(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: distantAddresses)
    fileprivate func addressMayLeaveItsHostOpen(_ sample: Sample) { expectWhole(sample) }

    @Test(arguments: harmlessNeighbours)
    func neighboursOfAWordForACredentialStayHarmless(_ text: String) {
        #expect(detector.detect(in: text).map { String(text[$0.range]) } == [])
    }

    @Test(arguments: harmless)
    func hashesReferencesAndIDsStayHarmless(_ text: String) {
        #expect(detector.detect(in: text).map { String(text[$0.range]) } == [])
    }

    @Test func tableOfFormatsIsReadCompletely() {
        #expect(SecretServiceFormats.all.count > 250)
        #expect(SecretTokenFormat.all.allSatisfy { $0.prefix.count > 1 })
    }

    /// The name of a tool may be the name of a service, but its option says what follows.
    @Test func theOptionOfAToolTellsWhatFollows() {
        let id = "5b1a0318-679c-4c45" + "-a5c6-d1b9a9035d49"
        for front in ["claude --resume ", "cd app && claude -r ", "heroku logs --trace "] {
            #expect(SecretDetector().detect(in: front + id).isEmpty)
        }
        for front in ["heroku --api-key ", "heroku -k ", "postmark: "] {
            #expect(SecretDetector().detect(in: front + id).count == 1)
        }
    }

    @Test func everyKubernetesSecretOfAFileIsRead() {
        let values = [Key.base64("admin:" + "hunter2x"), Key.base64("root:" + "hunter3y")]
        let text = values.map { "kind: Secret\ndata:\n  extra: \($0)\n" }.joined(separator: "---\n")
        let found = SecretDetector().detect(in: text).map { String(text[$0.range]) }
        #expect(found == values)
    }

    @Test func onlyASentenceAboutTheDefaultGivesIt() {
        let gap = String(repeating: "of the user is kept in a safe place ", count: 5).prefix(151)
        for text in ["password \(gap): Bob7!", "password \(gap.prefix(140)): Bob7!"] {
            #expect(SecretDetector().detect(in: text).isEmpty)
        }
    }

    @Test func aValueAtTheStartOfATextHasNothingInFrontOfIt() {
        let value = "xKqZ" + "vWjQpT7"
        for text in [":\(value) is the password", "=\(value) is the password"] {
            #expect(SecretDetector().detect(in: text).count == 1)
        }
    }

    @Test func aPrivateKeyOnOneLongLineIsReadToItsEnd() throws {
        let key =
            "-----BEGIN PRIVATE" + " KEY-----\\n"
            + Key.base64(String(repeating: "k9Tr3vBq", count: 300))
            + "\\n-----END PRIVATE" + " KEY-----"
        let filler = String(repeating: "a b ", count: 5_000)
        let text = "{\"key\":\"\(key)\",\"x\":\"\(filler)\",\"u\":\"https://example.com\"}"
        let match = try #require(SecretDetector().detect(in: text).first)
        #expect(text[match.range] == key)
    }

    @Test func anAddressEndsWhereTheSentenceGoesOn() throws {
        let address = "https://webhook" + ".site/" + Key.uuid
        for rest in ["，请不要转发", "/?q=" + String(repeating: "é", count: 600)] {
            let text = address + rest
            let match = try #require(SecretDetector().detect(in: text).first)
            #expect(text[match.range].hasPrefix(address))
            #expect(!text[match.range].contains { !$0.isASCII })
        }
    }

    @Test(arguments: 0..<3)
    func aLongValueEndsBetweenCharacters(shift: Int) {
        let text =
            "password: " + String(repeating: "x", count: shift) + "K9#"
            + String(repeating: "ü€", count: 600)
        for match in SecretDetector().detect(in: text) {
            #expect(match.range.upperBound.samePosition(in: text.unicodeScalars) != nil)
        }
    }

    @Test func aValueInFrontOfItsNameStartsBetweenCharacters() {
        let value = "Kaffee#12-Tasse#34-Garten#56-Regen#78" + "-Blu"
        for count in [0, 5, 20, 30, 31, 60] {
            let text = String(repeating: "é", count: count) + value + " ist das Passwort"
            for match in SecretDetector().detect(in: text) {
                #expect(match.range.lowerBound.samePosition(in: text.unicodeScalars) != nil)
                #expect(text[match.range].hasSuffix("-Blu"))
                #expect(text[..<match.range.lowerBound].allSatisfy { $0 == "é" })
            }
        }
    }
}
