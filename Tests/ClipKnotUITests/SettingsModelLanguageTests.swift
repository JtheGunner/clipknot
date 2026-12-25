import ClipKnotCore
import Foundation
import Testing

@testable import ClipKnotUI

private final class Counter: @unchecked Sendable {
    var value = 0
}

@MainActor
@Suite("Settings language")
struct SettingsModelLanguageTests {
    @MainActor private struct Fixture {
        let suite = "SettingsModelLanguageTests-\(UUID().uuidString)"
        let defaults: UserDefaults
        let relaunches = Counter()
        let model: SettingsModel

        init(stored: AppLanguage? = nil) {
            let defaults = UserDefaults(suiteName: suite)!
            stored?.store(in: defaults)
            self.defaults = defaults
            let relaunches = relaunches
            model = SettingsModel(
                services: SettingsServices(
                    defaults: defaults, onRelaunch: { relaunches.value += 1 }))
        }

        func tearDown() {
            defaults.removePersistentDomain(forName: suite)
        }
    }

    @Test func initialLanguageComesFromDefaults() {
        let fixture = Fixture(stored: .de)
        defer { fixture.tearDown() }
        #expect(fixture.model.language == .de)
        #expect(!fixture.model.needsRelaunch)
    }

    @Test func settingTheLanguageStoresTheChoice() {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.model.setLanguage(.en)
        #expect(AppLanguage.stored(in: fixture.defaults) == .en)
        #expect(fixture.model.language == .en)
    }

    @Test func changingAwayFromTheLaunchLanguageNeedsARelaunch() {
        let fixture = Fixture(stored: .de)
        defer { fixture.tearDown() }
        fixture.model.setLanguage(.en)
        #expect(fixture.model.needsRelaunch)
    }

    @Test func changingBackToTheLaunchLanguageClearsTheRelaunchNotice() {
        let fixture = Fixture(stored: .de)
        defer { fixture.tearDown() }
        fixture.model.setLanguage(.en)
        fixture.model.setLanguage(.de)
        #expect(!fixture.model.needsRelaunch)
    }

    @Test func relaunchCallsTheServiceClosure() {
        let fixture = Fixture()
        defer { fixture.tearDown() }
        fixture.model.relaunch()
        #expect(fixture.relaunches.value == 1)
    }
}
