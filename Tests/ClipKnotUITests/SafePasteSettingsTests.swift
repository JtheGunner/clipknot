import ClipKnotCore
import Testing

@testable import ClipKnotUI

@MainActor
@Suite struct SafePasteSettingsTests {
    @MainActor private final class System {
        let control = SafePasteControl()
        var isTapRunning = false
        var requests = 0

        func model() -> SettingsModel {
            SettingsModel(
                services: SettingsServices(
                    safePaste: .init(
                        control: control, isKeyTapSupported: true,
                        isKeyTapRunning: { [self] in isTapRunning },
                        requestAccessibility: { [self] in requests += 1 })))
        }
    }

    @Test func itIsOffAndOnlySwitchingItOnAsksForThePermission() {
        let system = System()
        let model = system.model()
        #expect(!model.isSafePasteEnabled)
        #expect(system.requests == 0)
        model.setSafePaste(true)
        #expect(model.isSafePasteEnabled && system.control.isEnabled)
        #expect(system.requests == 1)
        model.setSafePaste(false)
        #expect(!model.isSafePasteEnabled && !system.control.isEnabled)
        #expect(system.requests == 1)
        system.isTapRunning = true
        model.setSafePaste(true)
        #expect(system.requests == 1)
    }
}
