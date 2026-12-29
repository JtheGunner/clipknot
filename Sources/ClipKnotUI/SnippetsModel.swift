import ClipKnotCore
import Foundation
import Observation
import os

/// The state of the snippets area: every snippet, the filters and order, the selected snippet
/// with its variants and comment, and the actions on it.
@MainActor @Observable
public final class SnippetsModel {
    private nonisolated static let logger = Logger(
        subsystem: "li.wuermli.clipknot", category: "snippets")

    /// More than anyone collects by hand; the area keeps them all in memory.
    private static let loadLimit = 10_000

    public private(set) var all: [Snippet] = []
    public private(set) var shown: [Snippet] = []
    public private(set) var topics: [SnippetTopicCount] = []
    public private(set) var selectedID: Int64?
    /// The variant of the selected snippet that is shown, copied and edited. It is chosen with
    /// the selection and stays while it exists, also when newer ones arrive; nil without a
    /// selection or when the variants could not be read.
    public var selectedVariantID: Int64?
    /// Every text of the selected snippet, newest first, also when it has only one.
    private var loadedVariants: [SnippetVariant] = []
    /// The comment field; saved with `commitComment()` when editing ends or the selection moves.
    public var commentDraft = ""
    /// A message about the last action, in words for the user; nil when there is none.
    public private(set) var notice: String?
    public private(set) var loadFailed = false
    /// The abbreviation of each snippet that has one.
    public private(set) var abbreviations: [Int64: String] = [:]
    /// Why the last abbreviation was refused.
    public private(set) var abbreviationProblem: String?
    /// The snippet that already has the structure a refused language change would have
    /// produced, while the notice about it is shown.
    public private(set) var collidingSnippetID: Int64?

    public var query = SnippetExplorerQuery() {
        didSet { if query != oldValue { queryChanged(from: oldValue) } }
    }

    /// Called after a snippet was copied.
    @ObservationIgnored public var onCopied: @MainActor (CopiedItem) -> Void = { _ in }

    private let store: SnippetStore
    private let creator: SnippetCreator
    private let copyWriter: OwnCopyWriter
    private let expansions: TextExpansionStore?
    /// Reads every abbreviation; replaceable so a failing read can be tested.
    var listAbbreviations: () throws -> [ExpansionOwner: String]
    private var topicByID: [Int64: String] = [:]
    /// The snippet whose comment the field shows, so an edit is saved to that snippet even if
    /// the selection has moved by the time it is committed.
    private var commentTargetID: Int64?
    /// The comment of the selected snippet as the draft was last filled, to tell an untouched
    /// draft from an edit when the list is reloaded.
    private var loadedComment = ""
    /// Comments that could not be saved, by snippet id. They live only in memory: a refused
    /// comment holds a secret, so it must never be written anywhere.
    private var unsavedComments: [Int64: UnsavedComment] = [:]

    private struct UnsavedComment {
        let text: String
        /// Why it was not saved, in words for the user.
        let problem: String
        /// The stored comment the draft started from.
        let base: String
        /// False for a refused text, which trying again cannot save.
        let canRetry: Bool

        func failing(_ problem: String, canRetry: Bool) -> UnsavedComment {
            UnsavedComment(text: text, problem: problem, base: base, canRetry: canRetry)
        }
    }

    private static let refusedCommentProblem =
        String(localized: "The comment contains a secret that could not be removed.")
    private static let failedCommentProblem = String(localized: "The comment could not be saved.")
    private static let outdatedCommentProblem =
        String(
            localized:
                "The comment was not saved because the snippet has a different comment in the meantime."
        )

    public init(
        store: SnippetStore, copyWriter: OwnCopyWriter = OwnCopyWriter(),
        creator: SnippetCreator? = nil, expansions: TextExpansionStore? = nil
    ) {
        self.store = store
        self.expansions = expansions
        listAbbreviations = { try expansions?.abbreviations() ?? [:] }
        self.creator = creator ?? SnippetCreator(store: store)
        self.copyWriter = copyWriter
    }

    // MARK: - Reading

    public var selected: Snippet? { shown.first { $0.id == selectedID } }

    /// How many snippets have a comment that is not stored: refused or failed ones and the edit
    /// in the comment field.
    public var unsavedCommentCount: Int {
        var ids = Set(unsavedComments.keys)
        if let id = commentTargetID, let snippet = all.first(where: { $0.id == id }) {
            if editedComment == (snippet.comment ?? "") {
                ids.remove(id)
            } else {
                ids.insert(id)
            }
        }
        return ids.count
    }

    public func topic(of snippet: Snippet) -> String? { topicByID[snippet.id] }

    public func abbreviation(of snippet: Snippet) -> String? { abbreviations[snippet.id] }

    /// The line under the title of a snippet: its abbreviation and its topic.
    public func subtitle(of snippet: Snippet) -> String? {
        let parts = [
            abbreviation(of: snippet).map(ExpansionMessages.label), topic(of: snippet),
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The variants to choose from, newest first; empty when the snippet has only one text.
    public var variants: [SnippetVariant] { loadedVariants.count > 1 ? loadedVariants : [] }

    /// The text of the chosen variant, or of the snippet itself when its variants could not be
    /// read. The detail view and "Kopieren" both read it, so the text shown is the text copied.
    public var displayedText: String {
        guard let selected else { return "" }
        return loadedVariants.first { $0.id == selectedVariantID }?.text ?? selected.text
    }

    public var countText: String {
        let total = all.count
        if shown.count == total { return String(localized: "\(total) snippets") }
        return String(localized: "\(shown.count) of \(total) snippets")
    }

    /// What the detail area says while nothing is selected.
    public var emptySelectionMessage: String {
        if loadFailed { return String(localized: "The snippets could not be loaded.") }
        if all.isEmpty {
            return
                String(
                    localized:
                        "No snippets yet. Copied code in Shell, SQL, YAML and common programming languages appears here automatically."
                )
        }
        return shown.isEmpty ? String(localized: "No snippet matches the filters.") : ""
    }

    /// The syntax check of the displayed variant of the selected snippet.
    public var syntaxCheck: SnippetCheck {
        guard let snippet = selected else { return .notChecked }
        return SnippetValidator.check(displayedText, language: snippet.language)
    }

    /// The info line for the selected snippet, led by the syntax check of the displayed variant.
    public var infoLine: String {
        ([syntaxCheck.statusText].compactMap { $0 } + detailParts).joined(separator: " · ")
    }

    /// The info line without the syntax check, which the view shows apart with colour and icon.
    public var detailLine: String { detailParts.joined(separator: " · ") }

    private var detailParts: [String] {
        guard let snippet = selected else { return [] }
        var parts: [String] = []
        parts.append(snippet.language.displayName)
        if snippet.variantCount > 1 {
            parts.append(String(localized: "\(snippet.variantCount) variants"))
        }
        if let topic = topicByID[snippet.id] { parts.append(String(localized: "Topic: \(topic)")) }
        parts.append(String(localized: "created \(AreaDateFormat.absolute(snippet.createdAt))"))
        parts.append(
            String(localized: "last copied \(AreaDateFormat.absolute(snippet.lastCopiedAt))"))
        parts.append(Self.originName(snippet.origin))
        if let app = snippet.appName { parts.append(String(localized: "from \(app)")) }
        return parts
    }

    /// A labelled fact about the selected snippet, shown in the info column of the detail.
    public struct Fact: Equatable, Sendable {
        public let label: String
        public let value: String
    }

    /// The facts of the selected snippet as labelled fields, in reading order. Empty without a
    /// selection. The app is left out when unknown.
    public var detailFacts: [Fact] {
        guard let snippet = selected else { return [] }
        var facts = [
            Fact(
                label: String(localized: "Created"),
                value: AreaDateFormat.absolute(snippet.createdAt)),
            Fact(
                label: String(localized: "Last used"),
                value: AreaDateFormat.absolute(snippet.lastCopiedAt)),
            Fact(label: String(localized: "Frequency"), value: "\(snippet.copyCount)×"),
            Fact(label: String(localized: "Origin"), value: Self.originName(snippet.origin)),
        ]
        if let app = snippet.appName { facts.append(Fact(label: "App", value: app)) }
        return facts
    }

    public func variantTitle(at index: Int) -> String {
        guard variants.indices.contains(index) else { return "" }
        let variant = variants[index]
        return SnippetExplorer.variantMenuTitle(
            position: index + 1, text: variant.text, copyCount: variant.copyCount,
            age: AreaDateFormat.relative(variant.lastCopiedAt))
    }

    public func guessLanguage(_ text: String) -> SnippetLanguage { creator.guessLanguage(text) }

    // MARK: - Loading and selecting

    /// Reads the snippets again, keeping the selection while the snippet is still listed.
    public func reload() {
        commitComment()
        load(selecting: selectedID)
    }

    /// Selecting the selected snippet again keeps the chosen variant: a double click and the
    /// context menu select their row before they act on it.
    public func select(_ id: Int64?) {
        notice = nil
        collidingSnippetID = nil
        commitComment()
        let listed = id.flatMap { id in shown.contains { $0.id == id } ? id : nil }
        guard listed != selectedID else { return }
        selectedID = listed
        selectionChanged()
    }

    public func setSort(_ key: SnippetSortKey, ascending: Bool) {
        query.sortKey = key
        query.ascending = ascending
    }

    // MARK: - Actions

    public func copySelected() {
        guard selected != nil, copyWriter.copy(displayedText) else { return }
        onCopied(.snippet)
    }

    /// Whether deleting has to be confirmed first; false without a selection, when there is
    /// nothing to ask about.
    public var asksBeforeDeletingSelected: Bool { selected != nil }

    public func deleteSelected() {
        guard let snippet = selected else { return }
        do {
            _ = try store.delete(id: snippet.id)
        } catch {
            Self.logger.error(
                "Deleting a snippet failed: \(String(describing: error), privacy: .public)")
            notice = String(localized: "The snippet could not be deleted.")
            return
        }
        unsavedComments[snippet.id] = nil
        selectedID = nil
        selectionChanged()
        load(selecting: nil)
    }

    /// Saves the edited comment to the snippet it was loaded for, then reloads so the list and
    /// its search text pick it up.
    /// Returns false when the comment could not be saved and the draft is still unsaved, so an
    /// action that must not lose it can stop. Such a draft stays with its snippet and is shown
    /// again when that snippet is selected.
    @discardableResult
    public func commitComment() -> Bool {
        guard let id = commentTargetID, let snippet = all.first(where: { $0.id == id }) else {
            return true
        }
        let edited = editedComment
        guard edited != (snippet.comment ?? "") else {
            if unsavedComments.removeValue(forKey: id) != nil { notice = nil }
            return true
        }
        do {
            // Trying a held draft again must not overwrite a comment stored meanwhile; editing
            // the draft makes saving it the user's choice.
            if let held = unsavedComments[id], held.canRetry, held.text == commentDraft,
                let stored = try store.snippet(id: id),
                Self.isOutdated(held, by: stored.comment ?? "")
            {
                return keepUnsavedComment(
                    of: id, problem: Self.outdatedCommentProblem, canRetry: true)
            }
            switch try creator.setComment(id: id, comment: edited) {
            case .saved, .cleared: notice = nil
            case .notFound: notice = String(localized: "The snippet no longer exists.")
            case .residualSecret:
                // Nothing is stored; the typed text stays in the field so it can be fixed.
                return keepUnsavedComment(
                    of: id, problem: Self.refusedCommentProblem, canRetry: false)
            }
        } catch {
            Self.logger.error(
                "Saving a snippet comment failed: \(String(describing: error), privacy: .public)")
            return keepUnsavedComment(of: id, problem: Self.failedCommentProblem, canRetry: true)
        }
        unsavedComments[id] = nil
        let message = notice
        load(selecting: selectedID)
        syncDraftFromSelected()
        notice = message
        return true
    }

    /// Whether the field holds a draft that could not be saved, so it can be given up.
    public var holdsCommentDraft: Bool {
        commentTargetID.map { unsavedComments[$0] != nil } ?? false
    }

    /// Gives up the held draft and shows the stored comment, which stays as it is.
    public func discardCommentDraft() {
        guard let id = commentTargetID, unsavedComments.removeValue(forKey: id) != nil else {
            return
        }
        // Read again first: the stored comment may be newer than the list.
        load(selecting: selectedID)
        syncDraftFromSelected()
        notice = nil
    }

    /// Before quitting: drops the drafts of snippets that are gone, saves the field and tries
    /// every comment that failed to save once more.
    public func saveBeforeQuit() {
        dropDraftsOfDeletedSnippets()
        dropTextEditOfDeletedSnippet()
        commitComment()
        retryFailedComments()
    }

    /// A text edit of a snippet or variant deleted past this model has nothing left to save. A
    /// failed read keeps it.
    private func dropTextEditOfDeletedSnippet() {
        guard let id = textEdit?.snippetID else { return }
        do {
            guard try store.snippet(id: id) != nil else { return cancelTextEdit() }
            if let variantID = textEdit?.variantID,
                try !store.variants(of: id).contains(where: { $0.id == variantID })
            {
                cancelTextEdit()
            }
        } catch {
            Self.logger.error(
                "Snippet lookup failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// A snippet can be deleted past this model, for example from the palette. A failed read
    /// says nothing about that and drops nothing.
    private func dropDraftsOfDeletedSnippets() {
        var ids = Set(unsavedComments.keys)
        if let commentTargetID { ids.insert(commentTargetID) }
        do {
            guard try ids.contains(where: { try store.snippet(id: $0) == nil }) else { return }
        } catch {
            Self.logger.error(
                "Reading snippets failed: \(String(describing: error), privacy: .public)")
            return
        }
        load(selecting: selectedID)
    }

    /// The comments of other snippets than the one in the field, which `commitComment()` covers.
    /// A draft whose snippet got another comment meanwhile stays held.
    private func retryFailedComments() {
        var savedAny = false
        for (id, held) in unsavedComments where held.canRetry && id != commentTargetID {
            let edited = held.text.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                guard let stored = try store.snippet(id: id) else { continue }
                if Self.isOutdated(held, by: stored.comment ?? "") {
                    unsavedComments[id] = held.failing(Self.outdatedCommentProblem, canRetry: true)
                    continue
                }
                switch try creator.setComment(id: id, comment: edited) {
                case .saved, .cleared, .notFound:
                    unsavedComments[id] = nil
                    savedAny = true
                case .residualSecret:
                    unsavedComments[id] = held.failing(
                        Self.refusedCommentProblem, canRetry: false)
                }
            } catch {
                Self.logger.error(
                    "Saving a snippet comment failed: \(String(describing: error), privacy: .public)"
                )
            }
        }
        if savedAny { load(selecting: selectedID) }
    }

    /// Whether the stored comment is neither the one the draft started from nor the draft.
    private static func isOutdated(_ held: UnsavedComment, by stored: String) -> Bool {
        stored != held.base
            && stored != held.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Moves a snippet to another language. Returns why it was refused, or nil when it was
    /// changed (or already had that language). A collision with another snippet is refused and
    /// remembered in `collidingSnippetID`, so the view can offer to show it.
    @discardableResult
    public func changeLanguage(of id: Int64, to language: SnippetLanguage) -> String? {
        guard commitComment() else { return notice }
        collidingSnippetID = nil
        let outcome: SnippetLanguageChangeOutcome
        do {
            outcome = try creator.changeLanguage(of: id, to: language)
        } catch {
            Self.logger.error(
                "Changing a snippet language failed: \(String(describing: error), privacy: .public)"
            )
            return refuse(String(localized: "The language could not be changed."))
        }
        switch outcome {
        case .changed: break
        case .unchanged: return nil
        case .differentShape:
            return refuse(
                String(
                    localized:
                        "The variants of this snippet no longer have the same structure as \(language.displayName). The language stays as it is."
                )
            )
        case .shapeTaken(let existingID):
            collidingSnippetID = existingID
            return refuse(
                String(
                    localized:
                        "Another snippet already has this structure as \(language.displayName). The language stays as it is."
                )
            )
        case .notFound: return refuse(String(localized: "The snippet no longer exists."))
        }
        notice = nil
        reloadKeepingVisible(id)
        return nil
    }

    /// Files a snippet under a topic of the user's choosing; nil, empty or blank goes back to
    /// the topic read from the text. Returns why it was refused, or nil when it was stored.
    @discardableResult
    public func setTopic(_ topic: String?, ofSnippet id: Int64) -> String? {
        guard commitComment() else { return notice }
        collidingSnippetID = nil
        let outcome: SnippetTopicOutcome
        do {
            outcome = try creator.setTopic(id: id, topic: topic)
        } catch {
            Self.logger.error(
                "Setting a snippet topic failed: \(String(describing: error), privacy: .public)")
            return refuse(String(localized: "The topic could not be saved."))
        }
        switch outcome {
        case .saved, .cleared: break
        case .residualSecret:
            return refuse(
                String(localized: "The topic contains a secret that could not be removed."))
        case .notFound: return refuse(String(localized: "The snippet no longer exists."))
        }
        notice = nil
        reloadKeepingVisible(id)
        return nil
    }

    /// Sets the abbreviation of a snippet; blank removes it. Returns whether it was taken,
    /// otherwise `abbreviationProblem` says why. An unchanged abbreviation is not written: after a
    /// failed read the sheet does not know the stored one and would remove it.
    public func setAbbreviation(_ text: String, ofSnippet id: Int64) -> Bool {
        guard let expansions else { return false }
        guard Abbreviation.normalised(text) != abbreviations[id] ?? "" else {
            abbreviationProblem = nil
            return true
        }
        do {
            abbreviationProblem = ExpansionMessages.problem(
                of: try expansions.set(text, for: .snippet(id)))
        } catch {
            Self.logger.error(
                "Saving an abbreviation failed: \(String(describing: error), privacy: .public)")
            abbreviationProblem = String(localized: "The abbreviation could not be saved.")
        }
        loadAbbreviations()
        return abbreviationProblem == nil
    }

    public func clearAbbreviationProblem() {
        abbreviationProblem = nil
    }

    /// A failed read keeps the abbreviations as last read: an empty table would make every stored
    /// abbreviation look removed.
    private func loadAbbreviations() {
        do {
            abbreviations = try listAbbreviations().reduce(into: [:]) { result, entry in
                if case .snippet(let id) = entry.key { result[id] = entry.value }
            }
        } catch {
            Self.logger.error(
                "Loading abbreviations failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Selects the snippet a refused language change collided with, clearing the filters when
    /// they hide it.
    public func showCollidingSnippet() {
        guard let id = collidingSnippetID else { return }
        // A refused comment does not stop the move: it stays with its snippet.
        commitComment()
        notice = nil
        collidingSnippetID = nil
        reloadKeepingVisible(id)
    }

    /// The topic read from the text, which applies while none is chosen.
    public func derivedTopic(of snippet: Snippet) -> String? { SnippetTopic.derived(snippet) }

    /// Every topic in use over all languages, most frequent first, as suggestions for the topic
    /// field.
    public var topicSuggestions: [String] {
        SnippetExplorer.topics(in: all, language: nil).map(\.name)
    }

    /// The text edit in progress: the snippet and variant it started on, the text it started
    /// from and what is typed. It lives here rather than in the view so that it survives leaving
    /// the area and closing the window, and so that quitting can count it.
    public struct TextEdit: Equatable, Sendable {
        public let snippetID: Int64?
        public let variantID: Int64?
        public let original: String
        public var draft: String
    }

    public private(set) var textEdit: TextEdit?
    /// Why the last save of the text edit was refused; cleared when the edit ends.
    public private(set) var textEditError: String?

    public var isEditingText: Bool { textEdit != nil }

    /// Whether the edit holds typed text that differs from the text it started from.
    public var hasUnsavedTextEdit: Bool {
        guard let textEdit else { return false }
        return textEdit.draft != textEdit.original
    }

    /// The text of the edit, for the text field; writing it without an edit does nothing.
    public var textEditDraft: String {
        get { textEdit?.draft ?? "" }
        set { textEdit?.draft = newValue }
    }

    /// Starts editing the text of the shown snippet and variant.
    public func startTextEdit() {
        textEdit = TextEdit(
            snippetID: selectedID, variantID: selectedVariantID, original: displayedText,
            draft: displayedText)
        textEditError = nil
    }

    /// Ends the edit and drops what was typed.
    public func cancelTextEdit() {
        textEdit = nil
        textEditError = nil
    }

    /// Stores the typed text in the variant the edit started on and ends the edit; a refused
    /// text stays in the edit with the reason in `textEditError`.
    public func saveTextEdit() {
        guard let textEdit else { return }
        if let reason = saveEditedText(textEdit.draft, ofVariant: textEdit.variantID) {
            textEditError = reason
        } else {
            cancelTextEdit()
        }
    }

    /// Replaces the text of the variant the edit started on; no other one is ever written.
    /// Returns why it was refused, or nil when it was stored. The selection and the chosen
    /// variant stay.
    public func saveEditedText(_ text: String, ofVariant variantID: Int64?) -> String? {
        guard let snippet = selected else { return String(localized: "No snippet selected.") }
        guard let variantID else { return String(localized: "The snippet no longer exists.") }
        commitComment()
        let outcome: SnippetTextEditOutcome
        do {
            outcome = try creator.editText(ofVariant: variantID, to: text)
        } catch {
            Self.logger.error(
                "Editing a snippet failed: \(String(describing: error), privacy: .public)")
            return String(localized: "Saving the snippet failed.")
        }
        switch outcome {
        case .saved: break
        case .empty: return String(localized: "The text is empty.")
        case .tooLarge: return String(localized: "The text is too large for a snippet.")
        case .residualSecret:
            return String(localized: "The text contains a secret that could not be removed.")
        case .duplicate:
            return String(localized: "Another variant of this snippet has exactly this text.")
        case .differentShape:
            return
                String(
                    localized:
                        "The change alters the structure of the snippet so much that the text no longer fits its other variants. Create a new snippet for it."
                )
        case .shapeTaken:
            return String(
                localized: "Another snippet already has this structure. Delete one of the two.")
        case .notFound: return String(localized: "The snippet no longer exists.")
        }
        load(selecting: snippet.id)
        return nil
    }

    /// Adds a snippet by hand. Returns why it was refused, or nil when it was stored or joined an
    /// existing one. The filters are cleared so the new snippet cannot be hidden by them.
    public func create(text: String, language: SnippetLanguage, comment: String) -> String? {
        commitComment()
        let outcome: SnippetCreateOutcome
        do {
            outcome = try creator.create(text: text, language: language, comment: comment)
        } catch {
            Self.logger.error(
                "Creating a snippet failed: \(String(describing: error), privacy: .public)")
            return String(localized: "Saving the snippet failed.")
        }
        let snippetID: Int64
        var message: String?
        switch outcome {
        case .empty: return String(localized: "The text is empty.")
        case .tooLarge: return String(localized: "The text is too large for a snippet.")
        case .residualSecret:
            return String(localized: "The text contains a secret that could not be removed.")
        case .commentResidualSecret:
            return String(localized: "The comment contains a secret that could not be removed.")
        case .created(let id): snippetID = id
        case .joined(let id, let commentKept):
            snippetID = id
            message =
                commentKept
                ? String(localized: "Added to an existing snippet. The existing comment was kept.")
                : String(localized: "Added to an existing snippet.")
        }
        notice = nil
        collidingSnippetID = nil
        clearFilters()
        load(selecting: snippetID)
        // Moving to the new snippet may have left a refused comment behind; both are said.
        let messages = [message, notice].compactMap { $0 }
        notice = messages.isEmpty ? nil : messages.joined(separator: " ")
        return nil
    }

    // MARK: - Private

    private var editedComment: String {
        commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Remembers the draft of a comment that was not saved. Always returns false.
    private func keepUnsavedComment(of id: Int64, problem: String, canRetry: Bool) -> Bool {
        unsavedComments[id] = UnsavedComment(
            text: commentDraft, problem: problem,
            base: unsavedComments[id]?.base ?? loadedComment, canRetry: canRetry)
        notice = problem
        return false
    }

    /// Sets the message and returns it.
    private func refuse(_ message: String) -> String {
        notice = message
        return message
    }

    /// Reads the snippets again and selects this one. A change can move a snippet out of the
    /// active filters (its topic or language no longer matches), so the filters are cleared
    /// then, as `create` does, and the snippet stays selected and visible.
    private func reloadKeepingVisible(_ id: Int64) {
        load(selecting: id)
        if !shown.contains(where: { $0.id == id }) {
            clearFilters()
            load(selecting: id)
        }
        // Dropping a vanished topic filter refilters with the old selection, so it may be lost.
        if selectedID != id { select(id) }
    }

    private func clearFilters() {
        query.text = ""
        query.language = nil
        query.topic = nil
    }

    private func load(selecting id: Int64?) {
        loadFailed = false
        do {
            all = try store.list(limit: Self.loadLimit)
        } catch {
            Self.logger.error(
                "Loading snippets failed: \(String(describing: error), privacy: .public)")
            all = []
            loadFailed = true
        }
        // A snippet that is gone takes its draft with it; a failed read says nothing about that.
        if !loadFailed, !unsavedComments.isEmpty {
            let existing = Set(all.map(\.id))
            unsavedComments = unsavedComments.filter { existing.contains($0.key) }
        }
        topicByID = Dictionary(
            all.compactMap { snippet in SnippetTopic.of(snippet).map { (snippet.id, $0) } },
            uniquingKeysWith: { first, _ in first })
        loadAbbreviations()
        refilter(keeping: id)
    }

    private func queryChanged(from old: SnippetExplorerQuery) {
        // A comment still being edited is saved before the list underneath changes.
        commitComment()
        if query.language != old.language { dropVanishedTopic() }
        refilter(keeping: selectedID)
    }

    private func dropVanishedTopic() {
        let available = SnippetExplorer.topics(in: all, language: query.language)
        if let current = query.topic, !available.contains(where: { $0.name == current }) {
            query.topic = nil
        }
    }

    private func refilter(keeping id: Int64?) {
        topics = SnippetExplorer.topics(in: all, language: query.language)
        if let current = query.topic, !topics.contains(where: { $0.name == current }) {
            query.topic = nil
            return  // the assignment above refilters
        }
        shown = SnippetExplorer.apply(query, to: all)
        let kept = id.flatMap { id in shown.contains { $0.id == id } ? id : nil }
        let changed = kept != selectedID
        selectedID = kept
        if changed {
            selectionChanged()
        } else {
            refreshSelectedSnippet()
        }
    }

    /// The selected snippet may have changed underneath (a capture added a variant, a join set
    /// its comment): refill what is still untouched, never an edit in progress.
    private func refreshSelectedSnippet() {
        guard let snippet = selected else { return }
        if editedComment == loadedComment { syncDraftFromSelected() }
        loadVariants(of: snippet)
    }

    private func syncDraftFromSelected() {
        guard let snippet = selected else { return }
        commentDraft = snippet.comment ?? ""
        loadedComment = commentDraft
    }

    private func selectionChanged() {
        let leftID = commentTargetID
        commentTargetID = selectedID
        loadedComment = ""
        commentDraft = ""
        syncDraftFromSelected()
        if let selectedID, let unsaved = unsavedComments[selectedID] {
            commentDraft = unsaved.text
            notice = unsaved.problem
        } else if let leftID, leftID != selectedID, let unsaved = unsavedComments[leftID] {
            notice =
                unsaved.problem + String(localized: " The draft stays with the previous snippet.")
        }
        loadedVariants = []
        selectedVariantID = nil
        if let snippet = selected { loadVariants(of: snippet) }
    }

    /// Reads the texts of the selected snippet. The chosen variant stays chosen while it still
    /// exists, otherwise the newest one is chosen. A failed read changes nothing.
    private func loadVariants(of snippet: Snippet) {
        do {
            loadedVariants = try store.variants(of: snippet.id)
        } catch {
            Self.logger.error(
                "Loading snippet variants failed: \(String(describing: error), privacy: .public)")
            return
        }
        if !loadedVariants.contains(where: { $0.id == selectedVariantID }) {
            selectedVariantID = loadedVariants.first?.id
        }
    }

    public static func originName(_ origin: SnippetOrigin) -> String {
        switch origin {
        case .clipboard: String(localized: "adopted from the clipboard")
        case .manual: String(localized: "added by hand")
        case .auto: String(localized: "captured automatically")
        }
    }
}

extension Snippet: Identifiable {}
