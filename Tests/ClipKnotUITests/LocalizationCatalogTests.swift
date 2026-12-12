import Foundation
import Testing

/// Reads the string catalogs the app bundle is compiled from.
enum LocalizationCatalog {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// The repository root, derived from this file's location (`Tests/ClipKnotUITests`).
    static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static func url(_ name: String) -> URL {
        repositoryRoot.appendingPathComponent("Resources/Localization/\(name).xcstrings")
    }

    private static func object(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: url(name))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure(description: "\(name).xcstrings is not a JSON object")
        }
        return root
    }

    static func sourceLanguage(_ name: String) throws -> String? {
        try object(name)["sourceLanguage"] as? String
    }

    /// Key → language → value. A plural variation is flattened to `plural.<form>` entries
    /// joined by `|`, in the order one, other, so two languages compare form by form.
    static func load(_ name: String) throws -> [String: [String: String]] {
        guard let strings = try object(name)["strings"] as? [String: Any] else {
            throw Failure(description: "\(name).xcstrings has no strings table")
        }
        var result: [String: [String: String]] = [:]
        for (key, entry) in strings {
            let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
            var values: [String: String] = [:]
            for (language, localization) in localizations {
                guard let dictionary = localization as? [String: Any] else { continue }
                if let unit = dictionary["stringUnit"] as? [String: Any],
                    unit["state"] as? String == "translated",
                    let value = unit["value"] as? String
                {
                    values[language] = value
                } else if let plural = (dictionary["variations"] as? [String: Any])?["plural"]
                    as? [String: Any]
                {
                    let forms = plural.keys.sorted().compactMap { form -> String? in
                        let unit = (plural[form] as? [String: Any])?["stringUnit"] as? [String: Any]
                        guard unit?["state"] as? String == "translated",
                            let value = unit?["value"] as? String
                        else { return nil }
                        return "plural.\(form)=\(value)"
                    }
                    if forms.count == plural.count {
                        values[language] = forms.joined(separator: "|")
                    }
                }
            }
            result[key] = values
        }
        return result
    }

    /// The format placeholders of a value, sorted, so reordered arguments still compare equal.
    static func placeholders(in value: String) -> [String] {
        let pattern = #"%(?:\d+\$)?(?:l{0,2}[dfs@])"#
        let expression = try! NSRegularExpression(pattern: pattern)
        let range = NSRange(value.startIndex..., in: value)
        return expression.matches(in: value, range: range)
            .map { String(value[Range($0.range, in: value)!]) }
            .map { $0.replacing(#/\d+\$/#, with: "") }
            .sorted()
    }
}

@Suite("Localization catalogs")
struct LocalizationCatalogTests {
    private let catalogs = ["Localizable", "InfoPlist"]

    @Test func everyEntryHasEnglishAndGerman() throws {
        for name in catalogs {
            for (key, values) in try LocalizationCatalog.load(name) {
                #expect(values["en"]?.isEmpty == false, "\(name): '\(key)' has no English value")
                #expect(values["de"]?.isEmpty == false, "\(name): '\(key)' has no German value")
            }
        }
    }

    @Test func placeholdersMatchBetweenLanguages() throws {
        for name in catalogs {
            for (key, values) in try LocalizationCatalog.load(name) {
                guard let english = values["en"], let german = values["de"] else { continue }
                #expect(
                    LocalizationCatalog.placeholders(in: english)
                        == LocalizationCatalog.placeholders(in: german),
                    "\(name): '\(key)' differs in placeholders between en and de")
            }
        }
    }

    @Test func catalogsDeclareEnglishAsSourceLanguage() throws {
        for name in catalogs {
            #expect(try LocalizationCatalog.sourceLanguage(name) == "en", "\(name)")
        }
    }

    @Test func placeholderComparisonIgnoresArgumentOrder() {
        #expect(
            LocalizationCatalog.placeholders(in: "%1$@ of %2$lld")
                == LocalizationCatalog.placeholders(in: "%lld from %@"))
        #expect(
            LocalizationCatalog.placeholders(in: "%@")
                != LocalizationCatalog.placeholders(in: "none"))
    }

    @Test func seedEntriesAreTranslated() throws {
        let strings = try LocalizationCatalog.load("Localizable")
        #expect(strings["Start"]?["de"] == "Start")
        #expect(strings["Pause recording"]?["de"] == "Aufzeichnung pausieren")
    }

    @Test func infoPlistCatalogHoldsTheBrowserTabExplanation() throws {
        let strings = try LocalizationCatalog.load("InfoPlist")
        #expect(strings["NSAppleEventsUsageDescription"]?["de"]?.contains("Browser-Tabs") == true)
    }
}
