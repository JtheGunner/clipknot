/// What quitting would lose, counted after everything that can be saved has been saved.
public struct UnsavedWork: Equatable, Sendable {
    public let comments: Int
    public let snippetTexts: Int
    public let templates: Int
    public let notes: Int

    public init(comments: Int, snippetTexts: Int = 0, templates: Int, notes: Int) {
        self.comments = comments
        self.snippetTexts = snippetTexts
        self.templates = templates
        self.notes = notes
    }

    /// What is unsaved, in words for the user; nil when there is nothing.
    public var summary: String? {
        let parts = [
            snippetTexts == 0 ? nil : String(localized: "\(snippetTexts) snippet texts"),
            comments == 0 ? nil : String(localized: "\(comments) snippet comments"),
            templates == 0 ? nil : String(localized: "\(templates) templates"),
            notes == 0 ? nil : String(localized: "\(notes) notes"),
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Saves the pending comment and note texts, then counts what is still not stored. Templates
    /// and an edited snippet text are stored only through their save button, so they are never
    /// saved here.
    @MainActor
    static func afterSaving(
        snippets: SnippetsModel?, templates: TemplatesModel?, notes: NotesAreaModel?,
        noteWindows: [NoteEditorModel]
    ) -> UnsavedWork {
        snippets?.saveBeforeQuit()
        notes?.flush()
        let lostWindows = noteWindows.filter { $0.flushAndCheckForLoss() }
        return UnsavedWork(
            comments: snippets?.unsavedCommentCount ?? 0,
            snippetTexts: snippets?.hasUnsavedTextEdit == true ? 1 : 0,
            templates: templates?.unsavedDraftCount ?? 0,
            notes: (notes?.unsavedNoteCount ?? 0) + lostWindows.count)
    }
}

extension AppServicesModel {
    /// `UnsavedWork` of the areas and of the note windows; the areas exist once the database is
    /// open.
    public func saveBeforeQuit(noteWindows: [NoteEditorModel]) -> UnsavedWork {
        UnsavedWork.afterSaving(
            snippets: services?.snippets, templates: services?.templates, notes: services?.notes,
            noteWindows: noteWindows)
    }
}
