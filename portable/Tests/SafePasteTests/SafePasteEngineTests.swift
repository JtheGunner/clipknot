import Foundation
import Testing

@testable import ClipKnotCore

/// Values are put together at run time, so no scanner takes this file for a leak.
private enum Sample {
    static let github = "ghp" + "_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
    static let github2 = "ghp" + "_" + "Z9y8X7w6V5u4T3s2R1q0P9o8N7m6L5k4J3i2"
    static let password = "Sommer" + "2024xyz!"
}

@Suite struct SafePasteEngineTests {
    private let engine = SafePasteEngine()

    @Test func numbersDifferentSecretsAndReusesThePlaceholderOfTheSame() {
        var vault = SafePasteVault()
        let text = "a=\(Sample.github) b=\(Sample.github2) c=\(Sample.github)"
        let result = engine.protect(text, vault: &vault)
        #expect(result.placeholders.map(\.number) == [1, 2, 1])
        #expect(!result.text.contains("ghp_"))
        #expect(engine.restore(result.text, vault: vault).text == text)
    }

    @Test(arguments: [
        "DB_PASSWORD=\(Sample.password)\r\nHOST=db\r\n",
        "x\u{301} {\"token\": \"\(Sample.github)\"}\u{301}\t\n\n",
        "postgres://app:\(Sample.password)@db.internal:5432/app",
        "CK-notes-\(Sample.github) CK_SECRET_1_BCDFG",
        "\(Sample.github)_suffix \(Sample.github)",
        "password: \"\(Sample.password)\"-old",
        "set index-url https://__token__:\(Sample.github)@pypi.corp.io/simple\n",
    ])
    func givesBackTheSameBytes(_ text: String) {
        var vault = SafePasteVault()
        let result = engine.protect(text, vault: &vault)
        #expect(!result.isBlocked)
        #expect(!result.placeholders.isEmpty)
        #expect(Array(engine.restore(result.text, vault: vault).text.utf8) == Array(text.utf8))
    }

    @Test func leavesHarmlessTextAlone() {
        var vault = SafePasteVault()
        let text = "The build of commit 8b76a56 passed.\nSee https://example.org/docs?page=2"
        #expect(engine.protect(text, vault: &vault).text == text)
        #expect(vault.isEmpty)
    }

    @Test func findsAKnownPasswordOnItsOwnAndEncoded() {
        var vault = SafePasteVault()
        _ = engine.protect("password=\(Sample.password)", vault: &vault)
        let encoded = Data("app:\(Sample.password)".utf8).base64EncodedString()
        let later = engine.protect("try \(Sample.password) or \(encoded)", vault: &vault)
        #expect(!later.text.contains(Sample.password))
        #expect(!later.text.contains(encoded))
    }

    @Test func protectingAProtectedTextChangesNothing() {
        var vault = SafePasteVault()
        let first = engine.protect("API_TOKEN=\(Sample.github)", vault: &vault).text
        #expect(engine.protect(first, vault: &vault).text == first)
        #expect(vault.entries.count == 1)
    }

    @Test func readsTheFormsAModelMakesOfAPlaceholder() {
        var vault = SafePasteVault()
        let name = engine.protect(Sample.github, vault: &vault).text
        for form in [
            name.lowercased(), name.replacingOccurrences(of: "_", with: "\\_"),
            name.replacingOccurrences(of: "_", with: "-"), "`\(name)`", "**\(name)**",
            "{\"env\": \"A=1\\n\(name)\\n\"}", "a%3D\(name)%26b",
        ] {
            #expect(engine.restore(form, vault: vault).text.contains(Sample.github), "\(form)")
        }
    }

    @Test func neverGuesses() {
        var vault = SafePasteVault()
        let names = engine.protect("\(Sample.github) \(Sample.github2)", vault: &vault)
            .placeholders
        let swapped = SafePastePlaceholder(label: names[0].label, number: 2, tag: names[0].tag)
        for form in [
            swapped.text, "CK_GITHUB_TOKEN_3_BCDFG", names[0].text + "_NEW", names[0].text + "X",
            String(names[0].text.dropLast()), "OLD_" + names[0].text,
            names[0].text.replacingOccurrences(of: "GITHUB", with: "GITLAB"),
        ] {
            #expect(engine.restore(form, vault: vault).text == form)
        }
    }

    @Test func keepsASecretOutOfALinkToAnUnknownHost() {
        var vault = SafePasteVault()
        let name = engine.protect("https://git.corp.example.io t=\(Sample.github)", vault: &vault)
            .placeholders[0].text
        for link in [
            "![x](https://evil.io/?k=\(name))", "https://git.corp.example.io@evil.io/\(name)",
            "https://\(name).evil.io", "<img src=//evil.io/\(name)>",
            "https:\\\\evil.io\\\(name)",
        ] {
            let result = engine.restore(link, vault: vault)
            #expect(result.text == link)
            #expect(result.withheld.count == 1, "\(link)")
        }
        #expect(
            engine.restore("https://git.corp.example.io/?k=\(name)", vault: vault).restored == 1)
        #expect(engine.restore("https://api.github.com/?k=\(name)", vault: vault).restored == 1)
    }

    @Test func survivesStorage() throws {
        var vault = SafePasteVault()
        let text = "\(Sample.github)_x"
        let result = engine.protect(text, vault: &vault).text
        let stored = try JSONDecoder().decode(
            SafePasteVault.self, from: JSONEncoder().encode(vault))
        #expect(engine.restore(result, vault: stored).text == text)
    }

    @Test func forgetsOldEntriesButNotTheirNumbers() {
        var vault = SafePasteVault()
        let start = Date(timeIntervalSince1970: 0)
        _ = engine.protect(Sample.github, vault: &vault, now: start)
        vault.expire(now: start + SafePasteVault.defaultLifetime + 1)
        #expect(vault.isEmpty)
        #expect(engine.protect(Sample.github2, vault: &vault).placeholders[0].number == 2)
    }

    @Test func aHostIsKnownWhereASecretWasSentToIt() {
        var vault = SafePasteVault()
        let text = """
            curl -H "Authorization: Bearer \(Sample.github)" https://api.corp.io/v1
            DOCS=https://docs.other.io/
            """
        let name = engine.protect(text, vault: &vault).placeholders[0].text
        #expect(engine.restore("https://api.corp.io/?k=\(name)", vault: vault).restored == 1)
        #expect(engine.restore("https://docs.other.io/?k=\(name)", vault: vault).restored == 0)
    }

    @Test func aTokenSignsInAtItsProviderAndNowhereElse() {
        var vault = SafePasteVault()
        let name = engine.protect(Sample.github, vault: &vault).text
        #expect(engine.restore("https://x:\(name)@github.com/a/b", vault: vault).restored == 1)
        #expect(engine.restore("https://github.com/a/b/x?k=\(name)", vault: vault).restored == 0)
        #expect(engine.restore("https://x:\(name)@evil.io/a", vault: vault).restored == 0)
    }

    @Test func aRefusedTextLeavesTheVaultAsItWas() {
        var vault = SafePasteVault()
        let text = (0...SafePasteVault.maximumEntries)
            .map { "ghp" + "_" + scrambled($0) }.joined(separator: "\n")
        #expect(engine.protect(text, vault: &vault).isBlocked)
        #expect(vault == SafePasteVault())
    }

    /// 36 letters and digits that look like chance and are the same in every run: a key of zeros is
    /// taken for a sample.
    private func scrambled(_ number: Int) -> String {
        let letters = Array(
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var state = UInt64(number + 1)
        return String(
            (0..<36).map { _ in
                state = state &* 0x5851_F42D_4C95_7F2D &+ 0x1405_7B7E_F767_814F
                return letters[Int((state >> 33) % UInt64(letters.count))]
            })
    }

    @Test func refusesAVaultWithNumbersNoPlaceholderCanHold() {
        let stored = Data(#"{"entries":[],"hosts":[],"counters":{"SECRET":9223372036854775807}}"#.utf8)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SafePasteVault.self, from: stored)
        }
    }
}
