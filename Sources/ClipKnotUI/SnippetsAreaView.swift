import AppKit
import ClipKnotCore
import SwiftUI

private typealias SnippetSort = AreaTableSort<Snippet, SnippetSortKey>

/// The snippets area: filters, the table of snippets and the selected snippet below it. The
/// divider between them is draggable and its position is remembered (see `AreaListDetail`).
struct SnippetsAreaView: View {
    @Bindable var model: SnippetsModel
    @State private var showsCreateSheet = false
    @State private var confirmsDeletion = false
    @State private var topicSheetSnippet: Snippet?
    @State private var abbreviationSheetSnippet: Snippet?
    @State private var searchPresentation = ToolbarSearchPresentation()
    @Environment(\.areaPresence) private var presence
    @Environment(\.showsAreaToolbar) private var showsAreaToolbar

    private var search: AreaToolbarSearch {
        AreaToolbarSearch(
            text: $model.query.text,
            prompt: String(localized: "Search snippets"), presentation: searchPresentation)
    }

    var body: some View {
        AreaListDetail(area: "snippets", listShare: 0.45) {
            table
        } detail: {
            detail
        }
        .toolbar {
            if showsAreaToolbar {
                AreaToolbar(
                    search: search,
                    help: HelpTexts.snippets,
                    actions: {
                        Button("Add snippet", systemImage: "plus") { showsCreateSheet = true }
                            .help("Add a snippet by hand")
                    },
                    filters: {
                        Picker("Language", selection: $model.query.language) {
                            Text("All languages").tag(SnippetLanguage?.none)
                            Divider()
                            SnippetLanguageOptions {
                                Text($0.displayName).tag(SnippetLanguage?.some($0))
                            }
                        }
                        .areaToolbarPicker()
                        TopicPicker(
                            options: model.topics.map {
                                TopicOption(name: $0.name, count: $0.count)
                            },
                            selection: $model.query.topic
                        )
                        .areaToolbarPicker()
                        .help(
                            "Without a topic of its own, it is read from the text: program, table or key"
                        )
                    })
            }
        }
        .toolbarSearchPopover(search)
        .sheet(isPresented: $showsCreateSheet) { SnippetCreateSheet(model: model) }
        .sheet(item: $topicSheetSnippet) { SnippetTopicSheet(model: model, snippet: $0) }
        .sheet(item: $abbreviationSheetSnippet) { abbreviationSheet(for: $0) }
        .confirmationDialog("Delete snippet?", isPresented: $confirmsDeletion) {
            Button("Delete", role: .destructive) { model.deleteSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "The snippet is removed and not captured again automatically. You can get it back with “Save as snippet” in the clipboard."
            )
        }
        .onAreaVisit(arrive: { model.reload() }, leave: leave)
        // Captures add snippets while the window is in the background.
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) {
            _ in
            if presence != .hidden { model.reload() }
        }
        // A comment still being typed is saved when the window closes, the app goes to the
        // background or it quits, not only when the field loses focus.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) {
            _ in model.commitComment()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)
        ) { _ in model.commitComment() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in model.commitComment() }
        // Another snippet or variant is another text: an edit in progress is dropped. The edit
        // remembers what it started on, so a menu that selects a row and then starts editing it
        // is not dropped by the selection change it caused itself.
        .onChange(of: currentTarget) {
            if let edit = model.textEdit,
                EditTarget(snippetID: edit.snippetID, variantID: edit.variantID) != currentTarget
            {
                model.cancelTextEdit()
            }
        }
    }

    /// The snippet and variant whose text is shown.
    private struct EditTarget: Equatable {
        let snippetID: Int64?
        let variantID: Int64?
    }

    private var currentTarget: EditTarget {
        EditTarget(snippetID: model.selectedID, variantID: model.selectedVariantID)
    }

    /// Saves what is typed and closes what is open. A text edit in progress stays, unsaved, for
    /// the return.
    private func leave() {
        model.commitComment()
        showsCreateSheet = false
        topicSheetSnippet = nil
        confirmsDeletion = false
    }

    private var table: some View {
        AreaTable(
            area: "snippets", style: .roomy, rows: model.shown,
            selection: Binding(get: { model.selectedID }, set: { model.select($0) }),
            defaultSort: SnippetSort(key: .lastUsed, order: .reverse),
            empty: AreaEmptyState(
                title: String(localized: "No snippets"), systemImage: "curlybraces",
                description: model.emptySelectionMessage),
            onSort: { model.setSort($0.key, ascending: $0.order == .forward) },
            onDelete: { if model.asksBeforeDeletingSelected { confirmsDeletion = true } },
            onOpen: { id in
                model.select(id)
                model.copySelected()
            },
            menu: rowMenu,
            columns: {
                TableColumn("Snippet", sortUsing: SnippetSort(key: .title)) {
                    AreaPrimaryCell(
                        leading: .tile($0.language.shortCode),
                        title: PaletteRow(snippet: $0).title, subtitle: model.subtitle(of: $0),
                        titleStyle: .code, fullText: $0.text, tooltipIncludesSubtitle: true)
                }
                .width(min: 200, ideal: 340)
                .disabledCustomizationBehavior(.visibility)
                .customizationID("title")
                TableColumn("Variants") { snippet in
                    if snippet.variantCount > 1 {
                        AreaCountCell(
                            count: snippet.variantCount, style: .symbol("square.on.square")
                        )
                        .help("\(snippet.variantCount) variants: texts with the same structure")
                    }
                }
                .width(.symbolCount)
                .customizationID("variants")
                TableColumn("Language", sortUsing: SnippetSort(key: .language)) {
                    AreaTextCell(text: $0.language.displayName)
                }
                .width(.shortLabel)
                .customizationID("language")
                TableColumn("Topic", sortUsing: SnippetSort(key: .topic)) {
                    AreaTextCell(
                        text: model.topic(of: $0) ?? "–", tooltip: model.topic(of: $0))
                }
                .width(.name)
                // The topic is part of the secondary line of the first column; the column stays
                // for sorting.
                .defaultVisibility(.hidden)
                .customizationID("topic")
                TableColumn(
                    "Last used", sortUsing: SnippetSort(key: .lastUsed, order: .reverse)
                ) {
                    AreaDateCell(date: $0.lastCopiedAt, style: .relative)
                }
                .width(.relativeDate)
                .customizationID("lastUsed")
                TableColumn("Frequency", sortUsing: SnippetSort(key: .count, order: .reverse)) {
                    AreaCountCell(count: $0.copyCount)
                }
                .width(.total)
                .customizationID("count")
                TableColumn("Created", sortUsing: SnippetSort(key: .created, order: .reverse)) {
                    AreaDateCell(date: $0.createdAt, style: .absolute)
                }
                .width(.absoluteDate)
                .customizationID("created")
            })
    }

    @ViewBuilder private func rowMenu(for id: Int64) -> some View {
        EntryMenuButton(title: String(localized: "Copy"), systemImage: "doc.on.doc") {
            model.select(id)
            model.copySelected()
        }
        EntryMenuButton(title: String(localized: "Edit"), systemImage: "pencil") {
            model.select(id)
            model.startTextEdit()
        }
        Menu("Change language", systemImage: "chevron.left.forwardslash.chevron.right") {
            SnippetLanguageOptions { language in
                Toggle(
                    language.displayName,
                    isOn: Binding(
                        get: { model.all.first { $0.id == id }?.language == language },
                        set: { _ in model.changeLanguage(of: id, to: language) }))
            }
        }
        .disabled(model.isEditingText)
        EntryMenuButton(title: String(localized: "Set topic …"), systemImage: "tag") {
            model.select(id)
            topicSheetSnippet = model.selected
        }
        .disabled(model.isEditingText)
        EntryMenuButton(title: String(localized: "Set abbreviation …"), systemImage: "keyboard") {
            model.select(id)
            if let snippet = model.selected { editAbbreviation(of: snippet) }
        }
        .disabled(model.isEditingText)
        EntryDeleteMenuButton {
            model.select(id)
            confirmsDeletion = true
        }
    }

    /// The buttons above the text, as in the clipboard area; they wrap when the area is narrow.
    private var actions: some View {
        WrappingLayout {
            if model.isEditingText {
                // A hidden area keeps its edit: its keys must not cancel or save it.
                Button("Cancel") { model.cancelTextEdit() }
                    .keyboardShortcut(presence == .hidden ? nil : .cancelAction)
                Button("Save") { model.saveTextEdit() }
                    .keyboardShortcut(
                        presence == .hidden ? nil : KeyboardShortcut("s", modifiers: .command))
            } else {
                Button("Edit", systemImage: "pencil") { model.startTextEdit() }
                    .disabled(model.selected == nil)
                    .help("Edit the text of the shown snippet")
            }
            Button("Delete …", systemImage: "trash") { confirmsDeletion = true }
                .disabled(model.selected == nil)
            Button("Copy", systemImage: "doc.on.doc") { model.copySelected() }
                .disabled(model.selected == nil)
                .keyboardShortcut(
                    presence == .hidden
                        ? nil : KeyboardShortcut("c", modifiers: [.command, .shift]))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The buttons on top; below them the code on the left and the facts, classification and
    /// comment of the snippet in an info column on the right, with a divider the user can drag, as
    /// in the clipboard area.
    private var detail: some View {
        VStack(alignment: .leading, spacing: AreaSpacing.section) {
            actions.padding(.horizontal, AreaSpacing.inset)
            if let snippet = model.selected {
                ResizableSplit(area: "snippets", layout: .detailParts) {
                    codePart(of: snippet)
                } second: {
                    infoColumn(of: snippet)
                }
            } else {
                messages
                    .padding(.horizontal, AreaSpacing.inset)
                Spacer(minLength: 0)
            }
        }
        .padding(.top, AreaSpacing.paneTop)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The syntax status and variant, the code, which takes the room that is left, and the
    /// messages. The card keeps the same gap to the bottom of the pane as to its sides.
    private func codePart(of snippet: Snippet) -> some View {
        VStack(alignment: .leading, spacing: AreaSpacing.section) {
            HStack {
                SyntaxStatusView(check: model.syntaxCheck)
                Spacer()
                if model.variants.count > 1 {
                    Picker("Variant", selection: $model.selectedVariantID) {
                        ForEach(Array(model.variants.enumerated()), id: \.element.id) {
                            Text(model.variantTitle(at: $0.offset)).tag(Int64?.some($0.element.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 320)
                    .help("The variant that is shown and copied with “Copy”")
                }
            }
            .padding(.horizontal, AreaSpacing.inset)
            code(of: snippet)
                .padding(.horizontal, AreaSpacing.inset)
            messages
                .padding(.horizontal, AreaSpacing.inset)
        }
        .padding(.bottom, AreaSpacing.inset)
    }

    @ViewBuilder private func code(of snippet: Snippet) -> some View {
        if model.isEditingText {
            InputTextArea(
                text: $model.textEditDraft,
                accessibilityTitle: String(localized: "Text of the snippet"),
                minHeight: 140, maxHeight: .infinity)
        } else {
            ScrollView {
                Text(
                    SnippetHighlightedText.attributedString(
                        for: model.displayedText, language: snippet.language)
                )
                .font(AreaFont.code)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(AreaSpacing.heading + 2)
            }
            .areaCard()
            .frame(minHeight: 140, maxHeight: .infinity)
        }
    }

    private func infoColumn(of snippet: Snippet) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AreaSpacing.section) {
                AreaInfoBlock(title: "Details", symbol: "info.circle", tint: .blue) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(model.detailFacts, id: \.label) { fact in
                            Text(
                                "\(Text(fact.label + ": ").foregroundStyle(.secondary))\(fact.value)"
                            )
                            .font(AreaFont.note)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                AreaInfoBlock(
                    title: String(localized: "Classification"), symbol: "tag", tint: .teal
                ) {
                    SnippetClassificationRow(
                        model: model, snippet: snippet, isDisabled: model.isEditingText)
                }
                AreaInfoBlock(
                    title: String(localized: "Abbreviation"), symbol: "keyboard", tint: .purple
                ) {
                    HStack {
                        Text(
                            model.abbreviation(of: snippet) ?? String(localized: "No abbreviation")
                        )
                        .font(AreaFont.code)
                        Spacer()
                        Button("Set …") { editAbbreviation(of: snippet) }
                            .disabled(model.isEditingText)
                    }
                }
                AreaInfoBlock(
                    title: String(localized: "Comment"), symbol: "text.bubble", tint: .orange
                ) {
                    InputTextArea(
                        text: $model.commentDraft, accessibilityTitle: String(localized: "Comment"),
                        minHeight: InputMetrics.commentHeight,
                        maxHeight: InputMetrics.commentHeight,
                        prompt: String(localized: "Add comment (⌘↩ saves)"),
                        onSubmit: { model.commitComment() },
                        onFocusChange: { focused in if !focused { model.commitComment() } })
                    if model.holdsCommentDraft {
                        Button("Discard") { model.discardCommentDraft() }
                            .help("Discard the draft and show the saved comment")
                    }
                }
            }
            .padding(AreaSpacing.inset)
        }
    }

    private func editAbbreviation(of snippet: Snippet) {
        model.clearAbbreviationProblem()
        abbreviationSheetSnippet = snippet
    }

    private func abbreviationSheet(for snippet: Snippet) -> some View {
        TextInputSheet(
            title: String(localized: "Abbreviation"),
            detail: ExpansionMessages.rules + " "
                + String(localized: "Leaving it empty removes the abbreviation."),
            confirmTitle: String(localized: "Save"),
            initialText: model.abbreviation(of: snippet) ?? "",
            problem: model.abbreviationProblem
        ) { model.setAbbreviation($0, ofSnippet: snippet.id) }
    }

    /// The notice of the last action and the count line.
    private var messages: some View {
        VStack(alignment: .leading, spacing: AreaSpacing.heading) {
            if let notice = model.textEditError ?? model.notice {
                HStack {
                    ToneLabel(tone: .failure, text: notice)
                    if model.textEditError == nil, model.collidingSnippetID != nil {
                        Button("To the existing snippet") { model.showCollidingSnippet() }
                            .font(AreaFont.detail)
                    }
                }
            }
            Text(model.countText).font(AreaFont.detail).foregroundStyle(.secondary)
        }
    }
}
