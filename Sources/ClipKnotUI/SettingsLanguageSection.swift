import SwiftUI

/// The language of the app. A change applies at the next launch, so the section offers to
/// restart the app once the choice differs from the language it runs in.
struct SettingsLanguageSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section("Language") {
            Picker(
                "Language",
                selection: Binding(get: { model.language }, set: { model.setLanguage($0) })
            ) {
                ForEach(AppLanguage.allCases, id: \.self) { Text($0.title) }
            }
            if model.needsRelaunch {
                LabeledContent {
                    Button("Restart now") { model.relaunch() }
                } label: {
                    Text("Restart ClipKnot to apply the language.")
                        .font(AreaFont.note).foregroundStyle(.secondary)
                }
            }
        }
    }
}
