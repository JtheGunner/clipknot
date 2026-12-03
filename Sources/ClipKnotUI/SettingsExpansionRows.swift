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
            Text("Textkürzel ersetzen")
            Text(
                "Ein getipptes Kürzel wird durch sein Snippet oder Template ersetzt. Dafür liest ClipKnot mit, was du in anderen Apps tippst; nur die letzten Zeichen bleiben kurz im Arbeitsspeicher, nichts wird gespeichert."
            )
        }
        if model.expandsAbbreviations {
            if model.canExpandAbbreviations {
                permissionRow(
                    "Mitlesen der Tasten (Eingabeüberwachung)",
                    isGranted: model.inputMonitoringGranted
                ) { model.askForInputMonitoring() }
                permissionRow(
                    "Löschen und Einfügen (Bedienungshilfen)",
                    isGranted: model.expansionAccessibilityGranted
                ) { model.askForExpansionAccessibility() }
            }
            Text(note).font(AreaFont.note).foregroundStyle(.secondary)
            excludedApps
        }
    }

    private var note: String {
        guard model.canExpandAbbreviations else {
            return "Im Sandbox-Lauf werden keine Tasten gelesen."
        }
        let missing =
            model.inputMonitoringGranted && model.expansionAccessibilityGranted
            ? ""
            : "Ohne beide Berechtigungen passiert beim Tippen nichts. Nach dem Erlauben der Eingabeüberwachung muss ClipKnot eventuell neu gestartet werden. "
        return missing
            + "Bei aktiver sicherer Eingabe wird nichts ausgewertet, und in Passwortfeldern wird nichts ersetzt. In einem Passwortfeld ohne sichere Eingabe hält ClipKnot die letzten Zeichen aber kurz im Arbeitsspeicher und vergleicht sie mit den Kürzeln. Passwortabfragen, die sich weder über die sichere Eingabe noch als Passwortfeld zu erkennen geben (zum Beispiel in manchen Terminals oder Webseiten), kann ClipKnot nicht erkennen."
    }

    private func permissionRow(
        _ title: String, isGranted: Bool, ask: @escaping () -> Void
    ) -> some View {
        LabeledContent(title) {
            if isGranted {
                Text("Erlaubt")
            } else {
                Button("Erlauben …", action: ask)
            }
        }
    }

    private var excludedApps: some View {
        DisclosureGroup(
            "Ausgeschlossene Apps (\(model.expansionExcludedApps.count))",
            isExpanded: $showsExcludedApps
        ) {
            ForEach(model.expansionExcludedApps) { app in
                HStack {
                    Text(app.name)
                    Spacer()
                    Button("Entfernen", systemImage: "minus.circle") {
                        model.includeInExpansion(app.id)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Kürzel in „\(app.name)“ wieder ersetzen")
                }
            }
            Menu("App ausschliessen …") {
                let apps = model.excludableFromExpansion()
                if apps.isEmpty { Text("Keine weiteren laufenden Apps") }
                ForEach(apps) { app in
                    Button(app.name) { model.excludeFromExpansion(app.id) }
                }
            }
            Text("In diesen Apps wird nichts mitgelesen. ClipKnot selbst ist immer ausgeschlossen.")
                .font(AreaFont.note).foregroundStyle(.secondary)
        }
    }
}
