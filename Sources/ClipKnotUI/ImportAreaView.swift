import ClipKnotCore
import SwiftUI
import UniformTypeIdentifiers

/// The import sections of the settings: choose a text file, check the preview and import; below
/// it, the imported files with a way to remove one.
struct ImportSections: View {
    @Bindable var model: ImportModel
    @State private var choosesFile = false
    @State private var removal: ImportedSource?

    var body: some View {
        Group {
            fileSection
            if model.phase != .idle { previewSection }
            importsSection
        }
        .fileImporter(
            isPresented: $choosesFile, allowedContentTypes: [.plainText, .text, .utf8PlainText]
        ) {
            if case .success(let url) = $0 { model.load(url) }
        }
        .confirmationDialog(
            removal.map {
                String(
                    localized:
                        "Delete \(ImportModel.entryCountText($0.entryCount)) from “\($0.source)”?")
            } ?? "",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            presenting: removal
        ) { item in
            Button("Delete", role: .destructive) { model.remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(
                "Deletes the entries that come only from this import. Entries that existed before stay. Deleted entries are removed for good after 30 days."
            )
        }
        // The text of a file can hold years of private notes; leaving the area forgets it.
        .onAreaVisit(
            arrive: { model.reloadImports() },
            leave: {
                model.reset()
                choosesFile = false
                removal = nil
            })
    }

    // MARK: - File

    private var fileSection: some View {
        Section("Import text file") {
            HStack {
                HelpButton(text: HelpTexts.importFile)
                Text(
                    model.phase == .idle
                        ? String(localized: "Choose a text file with collected entries.")
                        : model.fileName
                )
                .font(model.phase == .idle ? .body : AreaFont.heading)
                .foregroundStyle(model.phase == .idle ? .secondary : .primary)
                Spacer()
                Button(
                    model.phase == .idle
                        ? String(localized: "Choose file …") : String(localized: "Other file …")
                ) {
                    choosesFile = true
                }
                .disabled([.reading, .confirming, .importing].contains(model.phase))
            }
        }
    }

    private var previewSection: some View {
        Section {
            Picker(
                "Split entries at:",
                selection: Binding(get: { model.mode }, set: { model.setMode($0) })
            ) {
                ForEach(ImportModel.modes, id: \.mode) { Text($0.title).tag($0.mode) }
            }
            .disabled(model.phase != .ready)
            Text(model.summary)
                .font(AreaFont.note)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if !model.sample.isEmpty {
                ReadOnlyTextView(text: model.sample, monospaced: true)
                    .frame(minHeight: 180)
                    .areaCard()
            }
            if model.phase == .importing || model.progress > 0 {
                ProgressView(value: model.progress)
            }
            if model.phase == .confirming {
                ProgressView().controlSize(.small)
            }
            if !model.retentionError.isEmpty {
                ToneLabel(tone: .failure, text: model.retentionError, font: AreaFont.note)
                    .textSelection(.enabled)
            }
            HStack {
                Spacer()
                if model.phase == .importing {
                    Button("Cancel") { model.cancelImport() }
                } else {
                    Button("Dismiss") { model.reset() }
                    Button("Import") { model.startImport() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canImport || model.phase != .ready)
                }
            }
        }
        .importRetentionDialog(
            model.retentionPrompt, confirm: model.confirmExpiringImport,
            cancel: model.cancelExpiringImport)
    }

    // MARK: - Imports

    private var importsSection: some View {
        Section("Imports") {
            if model.imports.isEmpty {
                Text("There are no imported entries.").foregroundStyle(.secondary)
            }
            ForEach(model.imports, id: \.source) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.source)
                        Text(
                            "\(ImportModel.entryCountText(item.entryCount)), \(item.lastEntryAt.formatted(date: .abbreviated, time: .omitted))"
                        )
                        .font(AreaFont.detail)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Delete …", systemImage: "trash") { removal = item }
                        .labelStyle(.iconOnly)
                        .help("Delete import …")
                }
            }
            if !model.importsNote.isEmpty {
                HStack {
                    Text(model.importsNote).font(AreaFont.note)
                    Spacer()
                    if !model.lastRemoved.isEmpty {
                        Button("Undo removal") { model.undoRemoval() }
                    }
                }
            }
        }
    }
}
