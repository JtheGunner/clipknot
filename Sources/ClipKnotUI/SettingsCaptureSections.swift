import SwiftUI

/// What is captured from the clipboard.
struct SettingsCaptureSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section("Capture") {
            Toggle(
                "Trim whitespace at the edges",
                isOn: Binding(
                    get: { model.trimsWhitespace }, set: { model.setTrimsWhitespace($0) }))
            Picker(
                "Minimum length",
                selection: Binding(
                    get: { model.minimumLength }, set: { model.setMinimumLength($0) })
            ) {
                ForEach(
                    SettingsModel.choices(
                        SettingsModel.minimumLengthPresets, including: model.minimumLength),
                    id: \.self
                ) { Text("\($0.formatted()) characters").tag($0) }
            }
            Picker(
                "Maximum length",
                selection: Binding(
                    get: { model.maximumLength }, set: { model.setMaximumLength($0) })
            ) {
                ForEach(
                    SettingsModel.choices(
                        SettingsModel.maximumLengthPresets, including: model.maximumLength),
                    id: \.self
                ) { Text("\($0.formatted()) characters").tag($0) }
            }
            Picker(
                "Maximum image size",
                selection: Binding(
                    get: { model.maximumImageBytes }, set: { model.setMaximumImageBytes($0) })
            ) {
                ForEach(
                    SettingsModel.choices(
                        SettingsModel.maximumImageMegabytePresets.map { $0 * 1_000_000 },
                        including: model.maximumImageBytes),
                    id: \.self
                ) { Text("\($0 / 1_000_000) MB").tag($0) }
            }
            Toggle(
                "Recognise text in images",
                isOn: Binding(
                    get: { model.recognisesImageText }, set: { model.setRecognisesImageText($0) }))
        }
    }
}

/// How long the clipboard history is kept.
struct SettingsRetentionSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section("Retention") {
            Picker(
                "Keep clipboard",
                selection: Binding(
                    get: { model.retention }, set: { model.chooseRetention($0) })
            ) {
                ForEach(SettingsModel.retentionTitles, id: \.period) {
                    Text($0.title).tag($0.period)
                }
            }
        }
        .confirmationDialog(
            model.retentionPrompt.map {
                String(
                    localized: "Clean up the clipboard after \(SettingsModel.title(of: $0.period))?"
                )
            }
                ?? "",
            isPresented: Binding(
                get: { model.retentionPrompt != nil }, set: { if !$0 { model.cancelRetention() } }),
            presenting: model.retentionPrompt
        ) { _ in
            Button("Clean up", role: .destructive) { model.confirmRetention() }
            Button("Cancel", role: .cancel) { model.cancelRetention() }
        } message: { prompt in
            Text(
                "\(prompt.affected) entries that are older and neither favourited nor pinned are permanently deleted in the next maintenance run. Snippets are kept. This question is asked only once for this period."
            )
        }
        .onAreaVisit(leave: {
            if model.retentionPrompt != nil { model.cancelRetention() }
        })
    }
}
