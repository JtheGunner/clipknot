import Foundation
import Testing

/// Every translatable literal in the sources must be a key of the string catalog; otherwise the
/// text stays English when the app runs in German. SwiftPM does not extract keys, so the catalog
/// is edited by hand and this test is what notices a missing or mistyped entry.
@Suite("Catalog key coverage")
struct CatalogKeyCoverageTests {
    /// Literals that are deliberately not translated, with the reason.
    private static let untranslated: Set<String> = [
        "Text",  // The same word in German; the catalog keeps no entry for identical text.
        "Name", "Details", "App", "Snippet", "Template", "Pasteboard", "Bitwarden", "Suffix",
        "Export", "OK",
    ]

    private static let pattern = try! NSRegularExpression(
        pattern:
            #"(?:String\(\s*localized:\s*|\b(?:Text|Button|Toggle|Section|Picker|Label|TableColumn)\()"((?:[^"\\]|\\.)*)""#
    )

    private func catalogKeys(_ root: URL) throws -> Set<String> {
        let url = root.appendingPathComponent("Resources/Localization/Localizable.xcstrings")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        let strings = try #require((object as? [String: Any])?["strings"] as? [String: Any])
        return Set(strings.keys)
    }

    /// The catalog key of a literal: interpolations become `%@`, or `%lld` for numbers.
    static func candidates(of literal: String) -> [String] {
        let plain = literal.replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\n", with: "\n")
        let interpolation = try! NSRegularExpression(pattern: #"\\\((?:[^()]|\([^()]*\))*\)"#)
        let range = NSRange(plain.startIndex..., in: plain)
        guard interpolation.firstMatch(in: plain, range: range) != nil else { return [plain] }
        let text = interpolation.stringByReplacingMatches(
            in: plain, range: range, withTemplate: "\u{0}")
        return [
            text.replacingOccurrences(of: "\u{0}", with: "%@"),
            text.replacingOccurrences(of: "\u{0}", with: "%lld"),
        ]
    }

    @Test func theCandidateKeyReplacesInterpolations() {
        #expect(Self.candidates(of: "Plain") == ["Plain"])
        #expect(Self.candidates(of: #"\(n) items"#) == ["%@ items", "%lld items"])
    }

    @Test func everyTranslatableLiteralIsInTheCatalog() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let keys = try catalogKeys(root)
        let files = try #require(
            FileManager.default.enumerator(
                at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil))
        var missing: [String] = []
        var scanned = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            scanned += 1
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                let range = NSRange(line.startIndex..., in: line)
                for match in Self.pattern.matches(in: line, range: range) {
                    guard let inner = Range(match.range(at: 1), in: line) else { continue }
                    let literal = String(line[inner])
                    if literal.isEmpty || literal.contains("\\(")
                        || Self.untranslated.contains(literal)
                    {
                        continue
                    }
                    if Self.candidates(of: literal).contains(where: keys.contains) { continue }
                    missing.append("\(url.lastPathComponent):\(index + 1) \(literal)")
                }
            }
        }
        #expect(scanned > 100, "The scan did not find the sources.")
        #expect(missing.isEmpty, "Not in the catalog: \(missing)")
    }
}
