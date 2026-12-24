import ClipKnotCore
import SwiftUI

// The sections of the general pane, apart from the import and the export.

/// Whether ClipKnot records and whether it starts at login.
struct SettingsStartSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section("Launch") {
            Toggle(
                "Pause recording",
                isOn: Binding(get: { model.isPaused }, set: { model.setPaused($0) }))
            if model.services.launchAtLogin != nil {
                Toggle(
                    "Launch at login",
                    isOn: Binding(
                        get: { model.launchesAtLogin }, set: { _ in model.toggleLaunchAtLogin() }))
                if let launchMessage = model.launchMessage {
                    Text(launchMessage).font(AreaFont.note).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The confirmation of copy actions, and whether the system lets notifications through.
struct SettingsNotificationsSection: View {
    let model: SettingsModel

    var body: some View {
        Section("Notifications") {
            Toggle(
                "Notify when copying",
                isOn: Binding(
                    get: { model.notifiesOnCopy }, set: { model.setNotifiesOnCopy($0) }))
            if let permission = model.notificationPermission {
                LabeledContent("Notification permission") {
                    if permission == .allowed {
                        Text(SettingsModel.notificationTitle(permission))
                    } else {
                        Button(SettingsModel.notificationTitle(permission)) {
                            model.askForNotifications()
                        }
                    }
                }
            }
        }
    }
}

/// The windows reached from the settings:the palette, the shortcuts and the filter editor.
struct SettingsToolsSection: View {
    let model: SettingsModel

    var body: some View {
        Section("Palette, shortcuts and filters") {
            Button("Open search palette") { model.showPalette() }
                .help("In case another app occupies the palette shortcut.")
            Button("Shortcuts …") { model.showShortcuts() }
            Button("Manage filters …") { model.showFilterEditor() }
        }
    }
}

/// The look of the palette and the floating windows.
struct SettingsAppearanceSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section("Display") {
            Picker("Appearance", selection: binding(\.mode)) {
                ForEach(AppearanceMode.allCases, id: \.self) { Text($0.title) }
            }
            Picker("Accent colour (type symbols)", selection: binding(\.accent)) {
                ForEach(AccentColor.allCases, id: \.self) { Text($0.title) }
            }
            .help("The accent colour tints the type symbols in the palette.")
            Picker("Text size", selection: binding(\.textSize)) {
                ForEach(TextSize.allCases, id: \.self) { Text($0.title) }
            }
            Picker("Row density", selection: binding(\.density)) {
                ForEach(RowDensity.allCases, id: \.self) { Text($0.title) }
            }
            Button("Reset") { model.resetAppearance() }
                .disabled(model.appearance == .standard)
        }
    }

    private func binding<Value>(
        _ keyPath: WritableKeyPath<AppearanceSettings, Value>
    ) -> Binding<Value> {
        Binding(
            get: { model.appearance[keyPath: keyPath] },
            set: {
                var changed = model.appearance
                changed[keyPath: keyPath] = $0
                model.setAppearance(changed)
            })
    }
}

/// Which system permissions apply.
struct SettingsPermissionsSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section("System permissions") {
            if let hint = model.pasteboardHint {
                Button(hint) { model.openPasteboardSettings() }
                    .buttonStyle(.link)
            }
            LabeledContent("Window titles (Accessibility)") {
                if model.accessibilityGranted {
                    Text("Allowed")
                } else {
                    Button("Allow …") { model.askForAccessibility() }
                }
            }
            LabeledContent("Browser addresses (Automation)") {
                if model.automationTitle == String(localized: "Allowed") {
                    Text("Allowed")
                } else {
                    Button(model.automationTitle) { model.askForAutomation() }
                }
            }
            Toggle(
                "Read Safari context (private windows cannot be detected)",
                isOn: Binding(get: { model.readsSafari }, set: { model.setReadsSafari($0) }))
        }
    }
}

/// The switch of the scriptable interface.
struct SettingsScriptInterfaceSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section {
            Toggle(
                "Enable the scripting interface",
                isOn: Binding(
                    get: { model.isScriptInterfaceOn }, set: { model.setScriptInterface($0) })
            )
            .help(HelpTexts.scriptInterface)
            if let problem = model.scriptInterfaceProblem {
                ToneLabel(tone: .failure, text: problem, font: AreaFont.note)
            }
        } header: {
            Text("Scripting interface")
        } footer: {
            Text(
                "The interface is switched off by default. While it is on, any program running under your macOS user can read your history without secrets through the “clipknot” command. Secrets are never handed out. ClipKnot has to be running for this."
            )
        }
    }
}
