import SwiftUI

/// The abbreviation expansion in the paste section: its switch, what it reads, the two
/// permissions it needs and the apps it stays out of.
struct SettingsExpansionRows: View {
    @Bindable var model: SettingsModel
    @State private var showsExcludedApps = false

    var body: some View {
        Toggle(
            isOn: Binding(
                get: { model.expandsAbbreviations },
                set: { model.setExpandsAbbreviations($0) })
        ) {
            Text("Replace abbreviations")
            Text(
                "A typed abbreviation is replaced by its snippet or template. For this, ClipKnot reads what you type in other apps; only the last characters stay in memory for a moment, nothing is stored."
            )
        }
        if model.expandsAbbreviations {
            if model.canExpandAbbreviations {
                permissionRow(
                    String(localized: "Reading keystrokes (Input Monitoring)"),
                    isGranted: model.inputMonitoringGranted
                ) { model.askForInputMonitoring() }
                permissionRow(
                    String(localized: "Deleting and pasting (Accessibility)"),
                    isGranted: model.expansionAccessibilityGranted
                ) { model.askForExpansionAccessibility() }
            }
            Text(note).font(AreaFont.note).foregroundStyle(.secondary)
            excludedApps
        }
    }

    private var note: String {
        guard model.canExpandAbbreviations else {
            return String(localized: "No keystrokes are read in a sandbox run.")
        }
        let missing =
            model.inputMonitoringGranted && model.expansionAccessibilityGranted
            ? ""
            : String(
                localized:
                    "Without both permissions nothing happens when you type. After you allow Input Monitoring, ClipKnot may have to be restarted. "
            )
        return missing
            + String(
                localized:
                    "Nothing is evaluated while secure input is on, and nothing is replaced in password fields. In a password field without secure input, however, ClipKnot keeps the last characters in memory for a moment and compares them with the abbreviations. ClipKnot cannot recognise password prompts that show themselves neither through secure input nor as a password field (for example in some terminals or web pages)."
            )
    }

    private func permissionRow(
        _ title: String, isGranted: Bool, ask: @escaping () -> Void
    ) -> some View {
        LabeledContent(title) {
            if isGranted {
                Text("Allowed")
            } else {
                Button("Allow …", action: ask)
            }
        }
    }

    private var excludedApps: some View {
        DisclosureGroup(
            String(localized: "Excluded apps (\(model.expansionExcludedApps.count))"),
            isExpanded: $showsExcludedApps
        ) {
            ForEach(model.expansionExcludedApps) { app in
                HStack {
                    Text(app.name)
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") {
                        model.includeInExpansion(app.id)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(String(localized: "Replace abbreviations in “\(app.name)” again"))
                }
            }
            Menu("Exclude app …") {
                let apps = model.excludableFromExpansion()
                if apps.isEmpty { Text("No other running apps") }
                ForEach(apps) { app in
                    Button(app.name) { model.excludeFromExpansion(app.id) }
                }
            }
            Text("Nothing is read in these apps. ClipKnot itself is always excluded.")
                .font(AreaFont.note).foregroundStyle(.secondary)
        }
    }
}
