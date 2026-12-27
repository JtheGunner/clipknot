import SwiftUI

/// How entries are pasted, including the paste queue.
struct SettingsPasteSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section("Pasting") {
            Toggle(
                "Restore the clipboard after pasting",
                isOn: Binding(
                    get: { model.restoresClipboard }, set: { model.setRestoresClipboard($0) }))
            Toggle(
                "Suggest the next paste",
                isOn: Binding(
                    get: { model.suggestsNextPaste }, set: { model.setSuggestsNextPaste($0) }))
            Toggle(
                "Sequence mode (append new copies to the queue)",
                isOn: Binding(
                    get: { model.isSequenceMode }, set: { model.setSequenceMode($0) }))
            LabeledContent(
                "Queue",
                value: model.queueCount == 0
                    ? String(localized: "empty") : ImportModel.entryCountText(model.queueCount)
            )
            WrappingLayout {
                Button("Show queue …") { model.showQueue() }
                Button("Clear queue") { model.clearQueue() }
                    .disabled(model.queueCount == 0)
            }
            SettingsExpansionRows(model: model)
        }
    }
}
