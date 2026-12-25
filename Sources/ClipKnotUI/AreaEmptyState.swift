import SwiftUI

/// An empty state in the style of every area: a symbol, a title and one line of help.
struct AreaEmptyState: View, Equatable {
    let title: String
    let systemImage: String
    let description: String

    var body: some View {
        ContentUnavailableView(title, systemImage: systemImage, description: Text(description))
    }

    /// The notes area; also tells when the notes could not be read.
    static func notes(loadFailed: Bool) -> AreaEmptyState {
        AreaEmptyState(
            title: loadFailed
                ? String(localized: "Notes unreadable") : String(localized: "No notes"),
            systemImage: "note.text",
            description: loadFailed
                ? String(localized: "The notes could not be loaded.")
                : String(localized: "Create a note above or press ⌃⌥K."))
    }

    static let pasteboards = AreaEmptyState(
        title: String(localized: "No pasteboards"), systemImage: "rectangle.stack",
        description: String(localized: "Create a pasteboard above."))

    /// A search that hides every item of a list that is not empty.
    static let noResults = AreaEmptyState(
        title: String(localized: "No matches"), systemImage: "magnifyingglass",
        description: String(localized: "Change or clear the search term."))

    /// The state of a searched list: no results when items exist but the search hides all of
    /// them, else the usual state of the area.
    static func searched(total: Int, visible: Int, usual: AreaEmptyState) -> AreaEmptyState {
        total > 0 && visible == 0 ? .noResults : usual
    }

    static let clipboard = AreaEmptyState(
        title: String(localized: "No entries"), systemImage: "tray",
        description: String(localized: "Copy something and it appears here."))

    static let pasteboardEntries = AreaEmptyState(
        title: String(localized: "No entries"), systemImage: "tray",
        description: String(localized: "Add entries in the clipboard via “Pasteboard”."))

    static let templates = AreaEmptyState(
        title: String(localized: "No templates"), systemImage: "doc.text",
        description: String(localized: "Create the first template above."))
}
