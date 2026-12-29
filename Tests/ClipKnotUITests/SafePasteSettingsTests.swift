import ClipKnotCore
import Testing

@testable import ClipKnotUI

@MainActor
@Suite struct SafePasteSettingsTests {
    @MainActor private final class System {
        let control = SafePasteControl()
        var managed = ManagedSafePastePolicy.absent
        var isTapRunning = false
        var requests = 0
        var forgotten = 0

        func model() -> SettingsModel {
            SettingsModel(
                services: SettingsServices(
                    safePaste: .init(
                        control: control,
                        rules: { [self] in
                            SafePasteRules(
                                managed: managed, isSwitchedOn: control.isSwitchedOn,
                                choices: control.choices)
                        },
                        isKeyTapSupported: true, isKeyTapRunning: { [self] in isTapRunning },
                        requestAccessibility: { [self] in requests += 1 },
                        forgetAll: { [self] in forgotten += 1 })))
        }
    }

    @Test func itIsOffAndSwitchingItOnAsksForThePermissionOnce() {
        let system = System()
        let model = system.model()
        #expect(!model.safePasteRules.isEnabled)
        #expect(system.requests == 0)
        model.setSafePaste(true)
        #expect(model.safePasteRules.isEnabled)
        #expect(system.requests == 1)
        model.setSafePaste(false)
        #expect(!model.safePasteRules.isEnabled)
        system.isTapRunning = true
        model.setSafePaste(true)
        #expect(system.requests == 1)
    }

    @Test func theTargetsReachTheControl() {
        let system = System()
        let model = system.model()
        model.setSafePasteTerminals(.withAITool)
        model.setSafePasteEditors(false)
        #expect(system.control.choices == .init(terminals: .withAITool, protectsEditors: false))
        #expect(model.safePasteChoices == system.control.choices)
    }

    @Test func aLockedPolicyStaysOn() {
        let system = System()
        var policy = SafePastePolicy()
        policy.locked = true
        policy.organisation = "Example GmbH"
        system.managed = .valid(policy, warnings: [])
        let model = system.model()
        model.setSafePaste(false)
        #expect(model.safePasteRules.isEnabled && model.safePasteRules.isLocked)
        #expect(model.safePasteRules.organisation == "Example GmbH")
    }

    @Test func forgettingReachesTheVault() {
        let system = System()
        system.model().forgetSafePasteSecrets()
        #expect(system.forgotten == 1)
    }
}
