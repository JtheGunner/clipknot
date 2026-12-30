import ClipKnotCore
import SwiftUI

/// The notes area: every note in a list, the selected one below it.
struct NotesAreaView: View {
    @Bindable var model: NotesAreaModel
    @State private var confirmsDeletion = false
    @State private var searchPresentation = ToolbarSearchPresentation()
    @Environment(\.areaPresence) private var presence
    @Environment(\.showsAreaToolbar) private var showsAreaToolbar

    private typealias NoteSort = AreaTableSort<Note, NoteSortKey>

    private var search: AreaToolbarSearch {
        AreaToolbarSearch(
            text: $model.searchText,
            prompt: String(localized: "Search notes"), presentation: searchPresentation)
    }

    var body: some View {
        AreaListDetail(area: "notes", isEmpty: model.notes.isEmpty) {
            AreaEmptyState.notes(loadFailed: model.loadFailed)
        } list: {
            list
        } detail: {
            detail
        }
        .toolbar {
            if showsAreaToolbar {
                AreaToolbar(
                    search: search,
                    help: HelpTexts.notes,
                    actions: {
                        Button("New note", systemImage: "plus") { model.createNote() }
                    }
                )
            }
        }
        .toolbarSearchPopover(search)
        .confirmationDialog("Delete note?", isPresented: $confirmsDeletion) {
            Button("Delete", role: .destructive) { model.editor?.delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The note will be deleted for good.")
        }
        .onAreaVisit(
            arrive: { model.reload() },
            leave: {
                model.flush()
                confirmsDeletion = false
            }
        )
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            if presence != .hidden { model.reload() }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)
        ) { _ in model.flush() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in model.flush() }
    }

    private var list: some View {
        AreaTable(
            area: "notes", rows: model.visibleNotes,
            selection: Binding(get: { model.selectedID }, set: { model.selectFromList($0) }),
            defaultSort: NoteSort(key: .updated, order: .reverse),
            empty: .searched(
                total: model.notes.count, visible: model.visibleNotes.count,
                usual: .notes(loadFailed: model.loadFailed)),
            onSort: { model.setSort($0.key, ascending: $0.order == .forward) },
            onDelete: {
                if model.requestDeletionOfSelected() == .needsConfirmation {
                    confirmsDeletion = true
                }
            },
            onOpen: { model.copyNote($0) },
            menu: { id in
                if let note = model.visibleNotes.first(where: { $0.id == id }) {
                    rowMenu(for: note)
                }
            },
            columns: {
                TableColumn("Note", sortUsing: NoteSort(key: .title)) { note in
                    AreaPrimaryCell(
                        leading: .dot(Color(nsColor: note.color.paperColor)),
                        title: NotesAreaModel.title(of: note),
                        subtitle: model.lengthLabel(of: note.id),
                        fullText: model.text(of: note.id))
                }
                .width(min: 160, ideal: 260)
                .disabledCustomizationBehavior(.visibility)
                .customizationID("title")
                TableColumn("Window", sortUsing: NoteSort(key: .window, order: .reverse)) { note in
                    if model.isWindow(note.id) {
                        Label("Open", systemImage: "macwindow")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .width(.state)
                .customizationID("window")
                TableColumn("Modified", sortUsing: NoteSort(key: .updated, order: .reverse)) {
                    AreaDateCell(date: $0.updatedAt)
                }
                .width(.relativeDate)
                .customizationID("updated")
                TableColumn("Created", sortUsing: NoteSort(key: .created, order: .reverse)) {
                    AreaDateCell(date: $0.createdAt, style: .absolute)
                }
                .width(.absoluteDate)
                .customizationID("created")
                TableColumn("") { note in
                    AreaRowActionsCell { rowAction(for: note) }
                }
                .width(.actions)
                .disabledCustomizationBehavior(.all)
                .customizationID("actions")
            })
    }

    /// The button of an open note shows the same macwindow symbol the old status accessory did.
    @ViewBuilder private func rowAction(for note: Note) -> some View {
        switch model.rowAction(for: note.id) {
        case .bringForward:
            EntryRowButton(
                title: String(localized: "Bring window to front"), systemImage: "macwindow"
            ) {
                model.performRowAction(for: note.id)
            }
        case .detach:
            EntryRowButton(
                title: String(localized: "Detach as floating note"),
                systemImage: "macwindow.badge.plus"
            ) {
                model.performRowAction(for: note.id)
            }
        case .unavailable:
            EmptyView()
        }
    }

    /// The menu of a note row: what the detail offers, acting on the clicked note. A note open as
    /// a window has no editor here, so it can be brought forward but not deleted from the list.
    @ViewBuilder private func rowMenu(for note: Note) -> some View {
        switch model.rowAction(for: note.id) {
        case .bringForward:
            EntryMenuButton(
                title: String(localized: "Bring window to front"), systemImage: "macwindow"
            ) {
                model.performRowAction(for: note.id)
            }
        case .detach, .unavailable:
            EntryMenuButton(
                title: String(localized: "Detach as floating note"),
                systemImage: "macwindow.badge.plus"
            ) {
                model.performRowAction(for: note.id)
            }
            .disabled(model.rowAction(for: note.id) == .unavailable)
            EntryDeleteMenuButton(String(localized: "Delete note …")) {
                model.select(note.id)
                if model.editor != nil { confirmsDeletion = true }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let editor = model.editor {
            NoteView(model: editor)
                .id(editor.note.id)
        } else if model.selectedIsOpenInPanel {
            ContentUnavailableView {
                Label("Opened as a window", systemImage: "macwindow")
            } description: {
                Text("This note is being edited in its own window.")
            } actions: {
                Button("Bring window to front") { model.showSelectedPanel() }
            }
        } else {
            ContentUnavailableView(
                String(localized: "No note selected"), systemImage: "note.text",
                description: Text("Choose a note above."))
        }
    }
}
