import Testing

@testable import ClipKnotCore

@Suite struct ExpansionControlTests {
    private func settings() throws -> (TemporaryDatabase, SettingsStore) {
        let temp = try TemporaryDatabase()
        return (temp, SettingsStore(database: try temp.open()))
    }

    @Test func isOffWithThePresetExclusionsByDefault() throws {
        let (temp, settings) = try settings()
        defer { temp.remove() }

        let control = try ExpansionControl(settings: settings)

        #expect(!control.isEnabled)
        #expect(control.excludedApps.contains("com.apple.Terminal"))
        #expect(control.excludedApps.contains("com.bitwarden.desktop"))
    }

    @Test func theSwitchAndTheListSurviveARestart() throws {
        let (temp, settings) = try settings()
        defer { temp.remove() }
        let control = try ExpansionControl(settings: settings)

        try control.setEnabled(true)
        try control.removeExcludedApp("com.apple.Terminal")
        try control.addExcludedApp("com.example.editor")

        let reloaded = try ExpansionControl(settings: settings)
        #expect(reloaded.isEnabled)
        #expect(!reloaded.excludedApps.contains("com.apple.Terminal"))
        #expect(reloaded.excludedApps.contains("com.example.editor"))
    }

    @Test func clipKnotAndAppsWithoutABundleIDAreAlwaysExcluded() throws {
        let control = ExpansionControl(excludedApps: [])

        #expect(control.isExcluded(AppInfo.bundleIdentifier))
        #expect(control.isExcluded(nil))
        #expect(!control.isExcluded("com.example.editor"))
    }

    @Test func anInvalidBundleIDIsRefused() {
        let control = ExpansionControl()

        #expect(throws: CaptureControlError.invalidBundleID) {
            try control.addExcludedApp("not a bundle id")
        }
    }

    @Test(arguments: [("expansion.enabled", "yes"), ("expansion.excludedApps", "{")])
    func aDamagedSettingLeavesTheFeatureOff(key: String, value: String) throws {
        let (temp, settings) = try settings()
        defer { temp.remove() }
        try settings.set(true, for: "expansion.enabled")
        try settings.set(value, for: key)
        var reported = false

        let control = ExpansionControl.loadOrDisabled(settings: settings) { _ in reported = true }

        #expect(!control.isEnabled)
        #expect(control.excludedApps == ExpansionControl.presetExcludedApps)
        #expect(reported)
    }

    @Test func unreadableSettingsRefuseEveryChange() throws {
        let (temp, settings) = try settings()
        defer { temp.remove() }
        try settings.set("{", for: "expansion.excludedApps")

        let control = ExpansionControl.loadOrDisabled(settings: settings) { _ in }

        #expect(!control.isReadable)
        #expect(throws: CaptureControlError.self) { try control.setEnabled(true) }
        #expect(throws: CaptureControlError.self) {
            try control.addExcludedApp("com.example.editor")
        }
        #expect(throws: CaptureControlError.self) {
            try control.removeExcludedApp("com.apple.Terminal")
        }
        #expect(!control.isEnabled)
        #expect(control.excludedApps == ExpansionControl.presetExcludedApps)
        #expect(try settings.string("expansion.excludedApps") == "{")
    }
}
