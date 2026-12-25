import Foundation
import Testing

@testable import ClipKnotUI

@Suite("App language")
struct AppLanguageTests {
    /// Defaults of their own, removed again so no test sees another's choice.
    private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let name = "AppLanguageTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    private func storedLanguages(_ defaults: UserDefaults, suite: String) -> [String]? {
        defaults.persistentDomain(forName: suite)?["AppleLanguages"] as? [String]
    }

    @Test func storedDefaultsToSystem() {
        withDefaults { defaults in
            #expect(AppLanguage.stored(in: defaults) == .system)
        }
    }

    @Test func storingGermanWritesAppleLanguages() {
        let suite = "AppLanguageTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        AppLanguage.de.store(in: defaults)
        #expect(AppLanguage.stored(in: defaults) == .de)
        #expect(storedLanguages(defaults, suite: suite) == ["de"])
    }

    @Test func storingEnglishWritesAppleLanguages() {
        let suite = "AppLanguageTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        AppLanguage.en.store(in: defaults)
        #expect(AppLanguage.stored(in: defaults) == .en)
        #expect(storedLanguages(defaults, suite: suite) == ["en"])
    }

    @Test func storingSystemClearsAppleLanguages() {
        let suite = "AppLanguageTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        AppLanguage.de.store(in: defaults)
        AppLanguage.system.store(in: defaults)
        #expect(AppLanguage.stored(in: defaults) == .system)
        #expect(storedLanguages(defaults, suite: suite) == nil)
    }

    @Test func unknownStoredValueFallsBackToSystem() {
        withDefaults { defaults in
            defaults.set("fr", forKey: AppLanguage.defaultsKey)
            #expect(AppLanguage.stored(in: defaults) == .system)
        }
    }

    @Test func languageCodesAreNilForSystemOnly() {
        #expect(AppLanguage.system.languageCode == nil)
        #expect(AppLanguage.de.languageCode == "de")
        #expect(AppLanguage.en.languageCode == "en")
    }

    @Test func titlesAreInTheirOwnLanguage() {
        #expect(AppLanguage.de.title == "Deutsch")
        #expect(AppLanguage.en.title == "English")
        #expect(AppLanguage.system.title == "System")
    }
}
