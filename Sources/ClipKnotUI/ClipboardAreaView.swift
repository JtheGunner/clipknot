import AppKit
import ClipKnotCore
import SwiftUI
import UniformTypeIdentifiers

/// The clipboard history area: the entries that pass the day, topic and other filters of the
/// header bar on top, grouped by day, one entry with its context and score explanation below.
struct ClipboardAreaView: View {
    @Bindable var model: ClipboardModel
    @State private var sheet: Sheet?
    @State private var choosesExportFolder = false
    @State private var asksAboutNotSecret = false
    /// Whether this view has opened the model; later arrivals keep what is shown.
    @State private var hasOpened = false
    @State private var searchPresentation = ToolbarSearchPresentation()
    @Environment(\.showsAreaToolbar) private var showsAreaToolbar

    private enum Sheet: Identifiable {
        case newPasteboard
        case renameTopic(TopicSummary)
        case mergeTopic(TopicSummary, [TopicSummary])
        case moveSession(sessionID: Int64, [TopicSummary])
        case snippetLanguage(suggestion: SnippetLanguage)

        var id: String {
            switch self {
            case .newPasteboard: "newPasteboard"
            case .snippetLanguage: "snippetLanguage"
            case .renameTopic(let topic): "rename-\(topic.id)"
            case .mergeTopic(let topic, _): "merge-\(topic.id)"
            case .moveSession(let sessionID, _): "move-\(sessionID)"
            }
        }
    }

    private var search: AreaToolbarSearch {
        AreaToolbarSearch(
            text: Binding(get: { model.query }, set: { model.setQuery($0) }),
            prompt: String(localized: "Search in the entries"), presentation: searchPresentation)
    }

    var body: some View {
        AreaListDetail(area: "clipboard", listShare: 0.45) {
            entries
        } detail: {
            ClipboardDetailView(model: model, handlers: handlers)
        }
        .toolbar {
            if showsAreaToolbar { toolbar }
        }
        .toolbarSearchPopover(search)
        .sheet(item: $sheet) { sheet in sheetContent(sheet) }
        .confirmationDialog("Mark as “Not a secret”?", isPresented: $asksAboutNotSecret) {
            Button("Mark") { model.markNotSecret() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                String(
                    localized:
                        "The text is stored as a normal clipboard entry, also in the search index, and is no longer secured in the future."
                )
            )
        }
        .fileImporter(isPresented: $choosesExportFolder, allowedContentTypes: [.folder]) {
            if case .success(let url) = $0 { model.export(to: url) }
        }
        .onAreaVisit(
            arrive: {
                if hasOpened { model.revisit() } else { model.open() }
                hasOpened = true
            },
            leave: {
                sheet = nil
                choosesExportFolder = false
                asksAboutNotSecret = false
            }
        )
        // Copies and other writers change the database while the area is open.
        .pollWhileAreaSettled(every: .seconds(2)) { model.refreshIfChanged() }
    }

    // MARK: - Actions

    private var handlers: ClipboardActionHandlers {
        ClipboardActionHandlers(
            newPasteboard: { sheet = .newPasteboard },
            export: { choosesExportFolder = true },
            saveImage: saveImage,
            chooseSnippetLanguage: {
                sheet = .snippetLanguage(suggestion: model.suggestedSnippetLanguage)
            },
            confirmNotSecret: { asksAboutNotSecret = true },
            renameTopic: {
                if let topic = model.shownTopic() { sheet = .renameTopic(topic) }
            },
            mergeTopic: {
                guard let topic = model.shownTopic(),
                    let choices = model.topicChoices(excluding: [topic.id])
                else { return }
                sheet = .mergeTopic(topic, choices)
            },
            moveSession: {
                guard let sessionID = model.detailSessionID else { return }
                let current = model.detailTopicID.map { [$0] } ?? []
                if let choices = model.topicChoices(excluding: current) {
                    sheet = .moveSession(sessionID: sessionID, choices)
                }
            })
    }

    /// Asks where to put the image of the shown entry and writes it there.
    private func saveImage() {
        guard let name = model.suggestedImageFileName() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [name.hasSuffix(".png") ? .png : .tiff]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.saveImage(to: url)
        }
    }

    // MARK: - Entries

    private var entries: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !model.header.isEmpty {
                Text(model.header)
                    .font(AreaFont.note)
                    .foregroundStyle(.secondary)
                    .lineLimit(5)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .textSelection(.enabled)
            }
            AreaTable(
                area: "clipboard", rows: ClipboardTableItem.items(from: model.groups),
                selection: Binding(
                    get: { model.selectedRowID },
                    set: { id in
                        // A day header cannot be selected.
                        if let id, id < 0 { return }
                        model.selectRow(id)
                    }),
                empty: model.trimmedQuery.isEmpty ? .clipboard : .noResults,
                isEntry: { $0.entry != nil },
                // Without a shown entry it does nothing; it also leaves nothing selected, so a
                // held key deletes one entry only.
                onDelete: { model.deleteSelected() },
                onOpen: { model.copyRow($0) },
                menu: { id in
                    // The menu acts on the row that was clicked, which may not be the selected one.
                    if let state = model.actionState(forRow: id) {
                        ClipboardEntryActions(
                            model: model, state: state, handlers: handlers,
                            prepare: {
                                if model.selectedRowID != id { model.selectRow(id) }
                            })
                    }
                },
                columns: {
                    TableColumn("Content") { item in
                        switch item.content {
                        case .day(let day): ClipboardDayCell(day: day)
                        case .entry(let entry): ClipboardContentCell(model: model, entry: entry)
                        }
                    }
                    .width(min: 200, ideal: 340)
                    .disabledCustomizationBehavior(.visibility)
                    .customizationID("content")
                    TableColumn("Entity") { item in
                        if let entry = item.entry { ClipboardEntityCell(entity: entry.row.entity) }
                    }
                    .width(.name)
                    .customizationID("entity")
                    TableColumn("Copied") { item in
                        if let entry = item.entry {
                            AreaDateCell(date: entry.row.copiedAt, style: .absolute)
                        }
                    }
                    .width(.absoluteDate)
                    .customizationID("copied")
                })
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        AreaToolbar(
            search: search,
            filtersOnly: {
                Picker(
                    "Day",
                    selection: Binding(get: { model.dayFilter }, set: { model.setDayFilter($0) })
                ) {
                    Text("All days").tag(Date?.none)
                    ForEach(MonthOfDays.group(model.dayChoices)) { month in
                        Section(ClipboardFormat().monthTitle(month.month)) {
                            ForEach(month.days, id: \.day) {
                                Text(
                                    "\(ClipboardFormat().dayTitle($0.day)) (\($0.sessionCount))"
                                )
                                .tag(Date?.some($0.day))
                            }
                        }
                    }
                }
                .help(
                    String(
                        localized:
                            "Only entries copied on this day, together with the other filters")
                )
                .areaToolbarPicker()
                Picker(
                    "Filter",
                    selection: Binding(
                        get: { model.entityFilter }, set: { model.setEntityFilter($0) })
                ) {
                    Text("All entities").tag(EntityFilter?.none)
                    ForEach(model.entityChoices, id: \.filter) { choice in
                        Text("\(ClipboardFormat().entityTitle(choice.filter)) (\(choice.uses))")
                            .tag(EntityFilter?.some(choice.filter))
                    }
                }
                .help("Only entries with this entity, together with the other filters")
                .areaToolbarPicker()
                Picker(
                    "Topic",
                    selection: Binding(
                        get: { model.topicFilterID }, set: { model.setTopicFilter(id: $0) })
                ) {
                    Text("All topics").tag(Int64?.none)
                    ForEach(model.topicFilterChoices, id: \.id) {
                        Text("\($0.label) (\($0.sessionCount))").tag(Int64?.some($0.id))
                    }
                }
                .help("Only entries from sessions of this topic, together with the other filters")
                .areaToolbarPicker()
                if model.pasteboardsEnabled {
                    Picker(
                        "Pasteboard",
                        selection: Binding(
                            get: { model.pasteboardFilterID },
                            set: { model.setPasteboardFilter(id: $0) })
                    ) {
                        Text("All pasteboards").tag(Int64?.none)
                        ForEach(model.pasteboardChoices, id: \.id) {
                            Text("\($0.name) (\($0.entryCount))").tag(Int64?.some($0.id))
                        }
                    }
                    .areaToolbarPicker()
                }
            })
    }

    // MARK: - Sheets

    @ViewBuilder
    private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .newPasteboard:
            NewPasteboardSheet(model: model)
        case .renameTopic(let topic):
            TextInputSheet(
                title: String(localized: "Rename topic"),
                detail:
                    String(
                        localized:
                            "An empty name restores the automatic label. The sessions of the topic stay together afterwards."
                    ),
                confirmTitle: String(localized: "Rename"),
                initialText: topic.labelIsManual ? topic.label : "", problem: nil
            ) { name in
                model.renameTopic(topic.id, to: name)
                return true
            }
        case .mergeTopic(let topic, let choices):
            TopicChoiceSheet(
                title: String(localized: "Merge topic"),
                detail:
                    String(
                        localized:
                            "All sessions of “\(topic.label)” move to the chosen topic, and the old one disappears."
                    ),
                confirmTitle: String(localized: "Merge"), choices: choices
            ) { model.mergeTopic(topic.id, into: $0) }
        case .moveSession(let sessionID, let choices):
            TopicChoiceSheet(
                title: String(localized: "Move session"),
                detail: String(localized: "The session stays in this topic afterwards."),
                confirmTitle: String(localized: "Move"), choices: choices
            ) { model.moveSession(sessionID, toTopic: $0) }
        case .snippetLanguage(let suggestion):
            SnippetLanguageSheet(suggestion: suggestion) { model.saveAsSnippet(language: $0) }
        }
    }
}

/// Asks for the name of a new pasteboard and adds the shown entry to it.
private struct NewPasteboardSheet: View {
    let model: ClipboardModel
    @State private var problem: String?

    var body: some View {
        TextInputSheet(
            title: String(localized: "New pasteboard"),
            detail: String(localized: "The entry is added to the pasteboard."),
            confirmTitle: String(localized: "Create"), problem: problem
        ) { name in
            problem = model.createPasteboardForSelected(name: name)
            return problem == nil
        }
    }
}
