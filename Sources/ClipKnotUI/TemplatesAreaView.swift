import ClipKnotCore
import SwiftUI

/// The templates area: the stored templates on top, the selected one below.
struct TemplatesAreaView: View {
    @Bindable var model: TemplatesModel
    /// The template the open confirmation is about; nil while no deletion is asked.
    @State private var pendingDeletion: Template?
    @State private var searchPresentation = ToolbarSearchPresentation()
    @Environment(\.areaPresence) private var presence
    @Environment(\.showsAreaToolbar) private var showsAreaToolbar

    private var search: AreaToolbarSearch {
        AreaToolbarSearch(
            text: $model.searchText,
            prompt: String(localized: "Search templates"), presentation: searchPresentation)
    }

    var body: some View {
        AreaListDetail(area: "templates", isEmpty: false) {
            EmptyView()
        } list: {
            list
        } detail: {
            editor
        }
        .toolbar {
            if showsAreaToolbar {
                AreaToolbar(
                    search: search,
                    help: HelpTexts.templatesHelp,
                    actions: {
                        Button("New template", systemImage: "plus") { model.startNew() }
                    }
                )
            }
        }
        .toolbarSearchPopover(search)
        .confirmationDialog(
            "Delete template?",
            isPresented: Binding(
                get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible, presenting: pendingDeletion
        ) { template in
            Button("Delete", role: .destructive) { model.delete(id: template.id) }
            Button("Cancel", role: .cancel) {}
        } message: { template in
            Text("“\(template.name)” will be deleted irrevocably.")
        }
        .onAreaVisit(arrive: { model.reload() }, leave: { pendingDeletion = nil })
    }

    private var list: some View {
        AreaTable(
            area: "templates", rows: model.visibleTemplates,
            selection: Binding(get: { model.editingID }, set: { model.selectFromList($0) }),
            empty: .searched(
                total: model.templates.count, visible: model.visibleTemplates.count,
                usual: .templates),
            onDelete: askToDeleteSelected,
            onOpen: { _ in },
            menu: { id in
                // Asks about the clicked row without selecting it, so the editor stays.
                if let template = model.visibleTemplates.first(where: { $0.id == id }) {
                    EntryDeleteMenuButton {
                        pendingDeletion = template
                    }
                }
            },
            columns: {
                TableColumn("Template") { template in
                    AreaPrimaryCell(
                        leading: .symbol("doc.text"), title: template.name,
                        subtitle: model.subtitle(of: template.id), tooltipIncludesSubtitle: true)
                }
                .width(min: 160, ideal: 340)
                .disabledCustomizationBehavior(.visibility)
                .customizationID("title")
                TableColumn("Modified") { AreaDateCell(date: $0.updatedAt) }
                    .width(.relativeDate)
                    .customizationID("updated")
                TableColumn("Created") { AreaDateCell(date: $0.createdAt, style: .absolute) }
                    .width(.absoluteDate)
                    .customizationID("created")
                TableColumn("") { template in
                    AreaRowActionsCell {
                        EntryRowButton(
                            title: String(localized: "Delete …"), systemImage: "trash",
                            role: .destructive
                        ) {
                            pendingDeletion = template
                        }
                    }
                }
                .width(.actions)
                .disabledCustomizationBehavior(.all)
                .customizationID("actions")
            })
    }

    /// The Delete key: asks about the edited template, if there is one and it is not hidden by
    /// the search.
    private func askToDeleteSelected() {
        pendingDeletion = model.editingVisibleTemplate
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(HelpTexts.templates)
                .font(AreaFont.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            InputField(text: $model.name, prompt: "Name")
            InputField(
                text: $model.abbreviation, prompt: String(localized: "Abbreviation (optional)")
            )
            .help(
                String(localized: "Replaced by this template as you type. ")
                    + ExpansionMessages.rules)
            InputTextArea(text: $model.body, accessibilityTitle: "Text")
            Text(HelpTexts.templateFields)
                .font(AreaFont.detail)
                .foregroundStyle(.secondary)
            HStack {
                if let message = model.message {
                    ToneLabel(tone: .failure, text: message)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if model.hasUnsavedDraft {
                    Button("Discard") { model.discardDraft() }
                }
                Button("Save") { model.save() }
                    .keyboardShortcut(
                        presence == .hidden ? nil : KeyboardShortcut("s", modifiers: .command)
                    )
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
    }
}
