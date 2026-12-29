import Foundation

/// Token formats of providers the shared detector does not know yet. They are kept apart from it,
/// because the detector also decides what the clipboard history may store.
enum SafePasteProviderRules {
    struct Rule: Sendable {
        let label: String
        /// A text without one of these literals is not scanned.
        let literals: [String]
        let pattern: String
        /// The capture group that holds the secret.
        var group = 0
    }

    private static let boundary = #"(?<![A-Za-z0-9_\-])"#

    static let rules: [Rule] = [
        Rule(
            label: "HUGGINGFACE_TOKEN", literals: ["hf_"],
            pattern: boundary + #"hf_[A-Za-z0-9]{30,64}"#),
        Rule(
            label: "DIGITALOCEAN_TOKEN", literals: ["_v1_"],
            pattern: boundary + #"do[opr]_v1_[A-Fa-f0-9]{64}"#),
        Rule(
            label: "SHOPIFY_TOKEN", literals: ["shp"],
            pattern: boundary + #"shp(?:at|ca|pa|ss|tka)_[A-Fa-f0-9]{32}"#),
    ]

    private static let compiled = rules.map { ($0, try! NSRegularExpression(pattern: $0.pattern)) }

    static func findings(in text: String) -> [SafePasteFinding] {
        let index = SecretDetector.LiteralIndex(text)
        let whole = NSRange(text.startIndex..., in: text)
        return compiled.flatMap { rule, regex -> [SafePasteFinding] in
            guard index.holds([rule.literals]) else { return [] }
            return regex.matches(in: text, range: whole).compactMap {
                Range($0.range(at: rule.group), in: text).map {
                    SafePasteFinding(range: $0, label: rule.label)
                }
            }
        }
    }
}
