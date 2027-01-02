import ClipKnotCore
import Testing

@testable import ClipKnotUI

@Suite struct SettingsPaneTests {
    @Test func theSidebarListsGeneralTheClipboardEveryModuleAndAbout() {
        #expect(
            SettingsPane.allCases.map(\.title) == [
                "General", "Clipboard", "Snippets", "Notes", "Pasteboards", "Templates", "About",
            ])
    }

    @Test func everyModuleHasExactlyOnePane() {
        #expect(SettingsPane.allCases.compactMap(\.module) == AppModule.allCases)
        #expect(SettingsPane.general.module == nil)
        #expect(SettingsPane.clipboard.module == nil)
        #expect(SettingsPane.about.module == nil)
    }

    @Test func theGeneralPaneHoldsTheAppWideSections() {
        #expect(
            SettingsPane.general.sections == [
                .language, .start, .notifications, .tools, .appearance, .permissions,
                .scriptInterface, .textImport, .dataTransfer,
            ])
    }

    @Test func theClipboardPaneHoldsTheCaptureAndPrivacySections() {
        #expect(
            SettingsPane.clipboard.sections == [
                .paste, .capture, .retention, .ignoring, .secrets, .bitwarden,
            ])
    }

    @Test func theModulePanesHoldTheirOwnOptions() {
        #expect(SettingsPane.snippets.sections == [.snippetCapture])
        #expect(SettingsPane.notes.sections == [.noteColors])
        #expect(SettingsPane.pasteboards.sections.isEmpty)
        #expect(SettingsPane.templates.sections.isEmpty)
    }

    @Test func theAboutPaneHoldsVersionLinksPrivacyAndLicenses() {
        #expect(SettingsPane.about.sections == [.appInfo, .projectLinks, .privacy, .licenses])
    }

    @Test func everySectionIsOnExactlyOnePane() {
        let placed = SettingsPane.allCases.flatMap(\.sections)
        #expect(placed.count == SettingsSection.allCases.count)
        #expect(Set(placed) == Set(SettingsSection.allCases))
    }

    @Test func theOptionsOfASwitchedOffModuleAreDisabled() {
        for pane in SettingsPane.allCases {
            guard let module = pane.module else { continue }
            let others = Set(AppModule.allCases).subtracting([module])
            #expect(!pane.areOptionsEnabled(modules: others))
            #expect(pane.areOptionsEnabled(modules: [module]))
        }
    }

    @Test func theGeneralAndClipboardOptionsNeverDependOnAModule() {
        #expect(SettingsPane.general.areOptionsEnabled(modules: []))
        #expect(SettingsPane.clipboard.areOptionsEnabled(modules: []))
    }

    @Test func theOtherPanesShowTheIconOfTheirArea() {
        let areas: [AppArea] = [
            .settings, .clipboard, .snippets, .notes, .pasteboards, .templates,
        ]
        let panes = SettingsPane.allCases.filter { $0 != .about }
        #expect(panes.map(\.symbolName) == areas.map(\.symbolName))
        #expect(panes.map(\.tileColor) == areas.map(\.tileColor))
    }

    @Test func theAboutPaneHasAnIconOfItsOwn() {
        #expect(SettingsPane.about.symbolName == "info.circle")
        #expect(Set(SettingsPane.allCases.map(\.symbolName)).count == SettingsPane.allCases.count)
        #expect(Set(SettingsPane.allCases.map(\.tileColor)).count == SettingsPane.allCases.count)
    }
}
