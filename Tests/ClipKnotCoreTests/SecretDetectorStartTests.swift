import Foundation
import Testing

@testable import ClipKnotCore

/// `SecretRuleStarts` decides where an expression is tried at all. It may only leave out places
/// where the expression would not match, so both ways have to find the same.
@Suite struct SecretDetectorStartTests {
    /// Parts that begin, end or break an assignment or a URL, blanks outside ASCII included.
    private static let parts: [String] = [
        "password", "API_KEY", "my-token", "page_token", "client.secret", "export token",
        String(repeating: "a", count: 62) + "token", "token" + String(repeating: "b", count: 34),
        "=", ":", ": ", " = ", "==", "====", ":=", "\u{A0}=\u{A0}", "\":", "\\\":", "         =",
        "\"", "'", "$'", "\\\"", "`", ";", ",", " ", "\t", "\n", "\r", "\u{2028}", "\\", "&", "?",
        "Bearer ", "basic   ", "Bearer\u{A0}", "Qx7" + "KpMmZw", "ab", "a b;c1", "ä1", "{x}", "$",
        String(repeating: "Ab1", count: 172), "https://", "a://", "://", "user:", "@", "@host/",
        "x=1; ", "/", "#", "$env:n:",
    ]

    /// Texts put together from the parts in an order that looks random but is always the same.
    private static let texts: [String] = {
        var state: UInt32 = 2_463_534_242
        func next(_ bound: Int) -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 16) % bound
        }
        return (0..<8_000).map { _ in
            (0...next(24)).map { _ in parts[next(parts.count)] }.joined()
        }
    }()

    @Test func rulesFindTheSameAsASearchOfTheWholeText() {
        var found = 0
        for text in Self.texts {
            text.utf8.withContiguousStorageIfAvailable { bytes in
                let starts = SecretRuleStarts(bytes, words: .init([]))
                guard !starts.isUncertain else { return }
                for (rule, regex) in SecretDetector.compiled where rule.start != .anywhere {
                    let expected = SecretDetector.matches(of: rule, regex, in: text)
                    let actual = SecretDetector.matches(of: rule, regex, at: starts, in: text)
                    found += expected.count
                    #expect(
                        actual.map(\.value) == expected.map(\.value),
                        "\(rule.start): \(text.debugDescription)")
                }
            }
        }
        // Otherwise the comparison says nothing.
        #expect(found > 1_000)
    }

    /// Ignoring case, some letters outside ASCII match ASCII ones.
    @Test(arguments: ["pa\u{DF}word", "\u{17F}ecret", "to\u{212A}en"])
    func namesWithFoldedLettersAreStillFound(name: String) {
        let text = "secret: x\n" + name + "=" + "Qx7" + "KpMmZw"

        #expect(SecretDetector().containsSecret(in: text))
    }

    /// On a long line the part of a text the rules read may end within a key.
    @Test func aKeyAcrossTheEndOfARegionIsReportedAsAWhole() {
        let key = "gh" + "p_" + String(repeating: "aB3dE5fG7hJ9", count: 3)
        for filler in 2_000..<2_060 {
            let text =
                "password=abcdefgh1X " + String(repeating: "-", count: filler) + " " + key + " "
                + String(repeating: "b, ", count: 900) + "\nx"
            let matches = SecretDetector().detect(in: text)

            #expect(matches.contains { text[$0.range] == key })
        }
    }
}
