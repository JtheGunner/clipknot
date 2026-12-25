import AppKit

extension NSAlert {
    /// Adds a button that Escape presses as well. AppKit gives Escape only to a button titled
    /// exactly "Cancel", which a translated title such as "Abbrechen" is not.
    @discardableResult
    public func addCancelButton(withTitle title: String) -> NSButton {
        let button = addButton(withTitle: title)
        button.keyEquivalent = "\u{1b}"
        return button
    }
}
