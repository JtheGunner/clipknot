/// Short explanations shown in the areas that need one.
enum HelpTexts {
    static let templates =
        String(
            localized:
                "A template is a text block with fields. Pick it in the search palette (Tab until “Templates”); ClipKnot asks for the fields and inserts the finished result. Templates never appear in the clipboard and are not checked for secrets."
        )

    static let templateFields =
        String(
            localized:
                "Fields: {{name}} free text · {{name:date}} date · {{name:clipboard}} clipboard content · {{name:choice:a|b|c}} choice"
        )

    static let filters =
        String(
            localized:
                "A filter transforms an entry when it is pasted. It consists of steps that run from top to bottom: built-in transformations, prefix, suffix or replace. Below, the preview shows Before and After. With the abbreviation you apply the filter in the search palette (⌥Return, then “Enter abbreviation …”); ⌃⌥F pastes the newest entry with the last used filter. Filters do not affect images."
        )
}

extension HelpTexts {
    static let pasteboards =
        String(
            localized:
                "A pasteboard is a named group of entries from the clipboard history. No automatic cleanup removes entries that are in a pasteboard; only you take them out again.\n\nCreate: click “New pasteboard” at the top and give it a name. Add entries: in the clipboard, in the “Pasteboard” menu of an entry.\n\nUse: type “@Name” in the search palette to search only this pasteboard. With an abbreviation (right-click an entry, “Set abbreviation …”), the entry is at the top as soon as you type the abbreviation in the palette. Delete removes only the group, not the entries."
        )

    static let templatesHelp =
        String(
            localized:
                "A template is a text block with fields that you need often.\n\nCreate: click “New template” at the top, enter a name and the text with fields, and save with ⌘S.\n\nUse: in the search palette, press Tab until “Templates” and pick one. ClipKnot asks for the fields in a form and inserts the finished result; Cancel inserts nothing. Templates never appear in the clipboard history and are not checked for secrets.\n\n"
        )
        + templateFields

    static let snippets =
        String(
            localized:
                "Snippets are collected code and configuration texts. Shell, SQL, YAML and common programming languages are captured automatically; by hand you can also choose other languages or plain text. Secrets in them are replaced by placeholders; Shell, SQL and YAML texts that differ only in values such as paths or numbers form one snippet with several variants. ⌃⌥S opens the palette on the snippets. With the plus you add a snippet by hand; its language is suggested from the text, or plain text when ClipKnot is not sure. You change language and topic in the detail or by right-clicking a row; without a topic of its own, the one read from the text applies."
        )

    static let notes =
        String(
            localized:
                "Notes are texts that you keep in ClipKnot. Create one at the top with the plus or with ⌃⌥K. With the window symbol at the right of the row, a note can be detached as a floating note in its own window."
        )

    static let importFile =
        String(
            localized:
                "The import reads a text file with collected entries and stores them in the clipboard history. Choose the file, set what the entries are split at, check the preview and import. The previous imports are listed below; you can delete an import again."
        )

    static var all: [String] {
        [
            templates, templateFields, filters, scriptInterface, pasteboards, templatesHelp,
            snippets, notes, importFile,
        ]
    }

    static let scriptInterface =
        String(
            localized:
                "With the “clipknot” command in the terminal or in scripts, you search and read your clipboard history, copy entries to the clipboard and create new ones. ClipKnot has to be running for this. The same switch applies to the ClipKnot actions in the Shortcuts app; for those, macOS starts ClipKnot when needed."
        )
}
