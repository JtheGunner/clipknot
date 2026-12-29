import ClipKnotCore
import SwiftUI
import UniformTypeIdentifiers

/// The settings sections for taking the data out and bringing a backup back in.
struct DataTransferSections: View {
    @Bindable var model: DataTransferModel
    @State private var exportVariant = ExportVariant.backup
    @State private var choosesFolder = false
    @State private var choosesBackup = false

    var body: some View {
        Group {
            Section {
                ForEach(ExportVariant.allCases, id: \.self) { variant in
                    LabeledContent {
                        Button("Export …") {
                            exportVariant = variant
                            choosesFolder = true
                        }
                        .disabled(model.isWorking)
                    } label: {
                        Text(variant.title)
                        Text(variant.detail)
                    }
                }
            } header: {
                Text("Export")
            } footer: {
                Text(
                    String(
                        localized:
                            "Exports clipboard, snippets, notes, pasteboards and templates, even when a module is switched off. Secrets from the clipboard and snippets are left out. If notes, templates or pasteboards contain secrets, ClipKnot asks first."
                    )
                )
            }
            .fileImporter(isPresented: $choosesFolder, allowedContentTypes: [.folder]) {
                if case .success(let url) = $0 { model.export(exportVariant, to: url) }
            }
            .exportSecretsDialog(
                model.exportPrompt, confirm: model.confirmSecretsExport,
                cancel: model.cancelSecretsExport)
            Section("Import backup") {
                LabeledContent {
                    Button("Choose backup …") { choosesBackup = true }
                        .disabled(model.isWorking)
                } label: {
                    Text("A file that was exported with “Backup”.")
                    Text("Existing data stays; nothing is overwritten or created twice.")
                }
                if model.isWorking {
                    ProgressView().controlSize(.small)
                }
                if !model.note.isEmpty {
                    ToneLabel(
                        tone: model.noteTone, text: model.note,
                        font: AreaFont.note
                    )
                    .textSelection(.enabled)
                }
            }
            .fileImporter(isPresented: $choosesBackup, allowedContentTypes: [.data]) {
                if case .success(let url) = $0 { model.importBackup(url) }
            }
            .importRetentionDialog(
                model.retentionPrompt, confirm: model.confirmExpiringImport,
                cancel: model.cancelExpiringImport)
        }
        .onAreaVisit(leave: {
            choosesFolder = false
            choosesBackup = false
        })
    }
}
