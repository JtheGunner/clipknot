import Testing

@testable import ClipKnotCore

/// Long files that list names with a number, in the forms programs use. The names in front speak
/// of credentials in all of them, the values are none.
struct SecretDetectorNameListTests {
    private let detector = SecretDetector()

    private static let words = [
        "disk", "port", "cell", "field", "slot", "zone", "node", "track", "frame", "layer",
    ]

    enum Kind: CaseIterable {
        case joined, dashed, capital, constant

        func value(_ index: Int) -> String {
            let word = words[index % words.count]
            switch self {
            case .joined: return word + String(index)
            case .dashed: return word + "-" + String(index)
            case .capital: return word.capitalized + "Kind" + String(index)
            case .constant: return word.uppercased() + "_" + String(index)
            }
        }
    }

    enum Form: CaseIterable {
        case object, keys, tuple, member, union, choice, map, packed, constants, settings

        func line(_ name: String, _ value: String, _ index: Int) -> String {
            switch self {
            case .object: "  { id: \(index), \(name): '\(value)' },\n"
            case .keys: "  \(name)\(index): \"\(value)\",\n"
            case .tuple: "  ['\(name)', '\(value)'],\n"
            case .member: "  \(name)_\(index) = '\(value)',\n"
            case .union: "  | { kind: \(index); \(name): '\(value)' }\n"
            case .choice: "    case \(index): \(name) = '\(value)'; break;\n"
            case .map: "  ['\(value)', { \(name): '\(value)' }],\n"
            case .packed: "{id:\(index),\(name):\"\(value)\"},"
            case .constants: "  static let \(name)\(index) = \"\(value)\"\n"
            case .settings: "\(name).\(index)=\(value)\n"
            }
        }

        func text(_ name: String, _ values: [String]) -> String {
            let lines = values.enumerated().map { line(name, $1, $0) }.joined()
            return "export const names = [\n" + lines + "];\n"
        }
    }

    @Test(arguments: Form.allCases, Kind.allCases)
    func leavesOutListsOfNames(form: Form, kind: Kind) {
        for name in ["password", "token", "secret", "apiKey"] {
            let text = form.text(name, (1...120).map(kind.value))
            let found = detector.detect(in: text).map { String(text[$0.range]) }
            #expect(found.isEmpty, "\(name): \(found.prefix(3))")
        }
    }

    /// The same files with passwords and keys that a generator chose.
    @Test(arguments: Form.allCases)
    func findsGeneratedValuesInLists(form: Form) {
        for count in [16, 24, 32] {
            let values = (1...40 as ClosedRange<UInt32>).map { generated(count, seed: $0) }
            let text = form.text("password", values)
            let found = detector.detect(in: text).map { text[$0.range] }
            let seen = values.count { value in found.contains { $0.contains(value) } }
            #expect(seen >= 38, "\(count): \(seen)")
        }
    }

    /// One password among many names is still one.
    @Test(arguments: Form.allCases)
    func findsAPasswordAmongNames(form: Form) {
        let password = generated(20, seed: 77)
        var values = (1...120).map(Kind.joined.value)
        values[60] = password
        let text = form.text("password", values)
        #expect(detector.detect(in: text).contains { text[$0.range].contains(password) })
    }

    @Test(arguments: [
        "\"output_cost_per_token\": 1.25e-07,",
        "KEYSTORE_PASSWORD=\"Keystore" + "Password1\"",
        "$password = Read-Host \"Enter it\"",
        "$this->password = $wpdb->dbpassword;",
        "pnpm secrets:migrate-inline-env",
        "\"token\": \"^[a-f0-9]{32}$\",",
        "passwords: \"Router - ${user}\" => { kind = 1 }",
        "SESSION_SECRET=\"change-me-in-production\"",
        "maxOutputTokens: \"chat-max-output-tokens\",",
    ])
    func leavesOutWhatIsNoValue(line: String) {
        #expect(detector.detect(in: line).isEmpty)
    }

    private func generated(_ count: Int, seed: UInt32) -> String {
        let characters = Array("aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xYzCiDoHwKyRq")
        var state = seed
        return String(
            (0..<count).map { _ in
                state = state &* 1_664_525 &+ 1_013_904_223
                return characters[Int(state >> 16) % characters.count]
            })
    }
}
