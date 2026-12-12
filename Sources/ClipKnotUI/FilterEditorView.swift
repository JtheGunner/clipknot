import AppKit
import ClipKnotCore
import SwiftUI
import UniformTypeIdentifiers

/// The filter editor: the filters in groups with a search on the left; the selected filter, its
/// steps and the before/after preview on the right.
public struct FilterEditorView: View {
    @Bindable private var model: FilterEditorModel
    @State private var confirmsDeletion = false

    public init(model: FilterEditorModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView {
            list
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            editor
        }
        .frame(minWidth: 820, minHeight: 560)
        .onAppear { model.reload() }
        .confirmationDialog("Delete filter?", isPresented: $confirmsDeletion) {
            Button("Delete", role: .destructive) { model.delete() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - List

    private var list: some View {
        List(
            selection: Binding(get: { model.selection }, set: { model.select($0) })
        ) {
            ForEach(model.sections, id: \.name) { section in
                Section(section.name) {
                    ForEach(section.entries) { entry in
                        HStack {
                            Text(model.title(of: entry))
                            Spacer()
                            if let shortcut = model.shortcut(of: entry) {
                                Text(shortcut).font(AreaFont.detail).foregroundStyle(.secondary)
                            }
                        }
                        .tag(entry)
                        .contextMenu { rowMenu(for: entry) }
                    }
                }
            }
        }
        .searchable(
            text: $model.search, placement: .sidebar, prompt: String(localized: "Search filters")
        )
        .toolbar {
            AreaToolbar(help: HelpTexts.filters) {
                Button("New filter", systemImage: "plus") { model.startNew() }
                Button("Import …", systemImage: "square.and.arrow.down") { importFile() }
                    .disabled(model.loadFailed)
                Button("Export …", systemImage: "square.and.arrow.up") { exportFile() }
                    .disabled(model.loadFailed)
            }
        }
    }

    /// The menu of a filter row, acting on the clicked filter: a built-in one can be copied, a
    /// custom one deleted, as in the footer of the editor.
    @ViewBuilder private func rowMenu(for entry: FilterListEntry) -> some View {
        switch entry {
        case .builtIn:
            EntryMenuButton(
                title: String(localized: "Copy as custom filter"), systemImage: "doc.on.doc"
            ) {
                model.select(entry)
                model.duplicate()
            }
        case .custom:
            EntryDeleteMenuButton {
                model.select(entry)
                confirmsDeletion = true
            }
        }
    }

    // MARK: - Editor

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Outside the scroll view, so it cannot be scrolled out of sight. No `fixedSize` here:
            // it lets the long text ask for a column far taller than the window, and the whole
            // editor is laid out off screen.
            if model.loadFailed {
                ToneLabel(tone: .failure, text: FilterEditorModel.loadFailedText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .top], 16)
            }
            editorContent
        }
    }

    private var editorContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(HelpTexts.filters)
                    .font(AreaFont.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                InputField(text: $model.name, prompt: "Name")
                    .disabled(model.isReadOnly)
                HStack {
                    InputField(text: $model.group, prompt: String(localized: "Group"))
                    InputField(text: $model.shortcut, prompt: String(localized: "Abbreviation"))
                }
                .disabled(model.isReadOnly)
                if let conflict = model.shortcutConflict {
                    ToneLabel(tone: .warning, text: conflict)
                }
                stepsEditor
                previewPane
                footer
            }
            .padding(16)
        }
    }

    private var stepsEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Steps (top to bottom)").font(AreaFont.heading)
            ForEach($model.steps) { $step in
                HStack {
                    Picker("Step", selection: $step.kind) {
                        ForEach(TextFilter.allCases, id: \.rawValue) {
                            Text($0.title).tag($0.rawValue)
                        }
                        Divider()
                        Text("Prefix").tag(FilterStepDraft.prefixKind)
                        Text("Suffix").tag(FilterStepDraft.suffixKind)
                        Text("Replace").tag(FilterStepDraft.replaceKind)
                    }
                    .labelsHidden()
                    .frame(width: 190)
                    if step.kind == FilterStepDraft.replaceKind {
                        InputField(text: $step.first, prompt: String(localized: "Find"))
                        InputField(text: $step.second, prompt: String(localized: "Replace with"))
                    } else if step.hasParameters {
                        InputField(text: $step.first, prompt: "Text")
                    } else {
                        Spacer()
                    }
                    Button("Move up", systemImage: "arrow.up") {
                        model.moveStep(id: step.id, by: -1)
                    }
                    Button("Move down", systemImage: "arrow.down") {
                        model.moveStep(id: step.id, by: 1)
                    }
                    Button("Remove step", systemImage: "minus.circle") {
                        model.removeStep(id: step.id)
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(model.isReadOnly)
            }
            Button("Add step", systemImage: "plus") { model.addStep() }
                .disabled(model.isReadOnly)
        }
    }

    private var previewPane: some View {
        let result = model.previewResult
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading) {
                Text("Before").font(AreaFont.heading)
                InputTextArea(
                    text: $model.sample,
                    accessibilityTitle: String(localized: "Sample text before"),
                    minHeight: 120)
                if result.isTruncated {
                    ToneLabel(
                        tone: .info,
                        text: String(
                            localized: "The preview only uses the first 20 000 characters."))
                }
            }
            VStack(alignment: .leading) {
                Text("After").font(AreaFont.heading)
                ScrollView {
                    if let error = result.error {
                        ToneLabel(tone: .failure, text: error, font: AreaFont.code)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(result.text)
                            .font(AreaFont.code)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(minHeight: 120)
                .accessibilityLabel(String(localized: "Result after"))
            }
        }
    }

    private var footer: some View {
        HStack {
            if let message = model.message {
                ToneLabel(tone: model.messageIsError ? .failure : .info, text: message)
            }
            Spacer()
            if model.isReadOnly {
                Button("Copy as custom filter") { model.duplicate() }
            } else {
                Button("Delete", role: .destructive) { confirmsDeletion = true }
                    .disabled(!model.canDelete || model.loadFailed)
                Button("Save") { model.save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.loadFailed)
            }
        }
    }

    // MARK: - Files

    private func exportFile() {
        guard let data = model.exportData() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "clipknot-filter.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            model.reportFileProblem(String(localized: "The file could not be written."))
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= CustomFilterLibrary.maximumImportBytes else {
                model.reportFileProblem(
                    String(localized: "Import rejected: the file is too large."))
                return
            }
            model.importData(try Data(contentsOf: url))
        } catch {
            model.reportFileProblem(String(localized: "The file could not be read."))
        }
    }
}
