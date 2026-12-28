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

/// A cancel button that is also the default button: Return presses it, and Escape does too while
/// the alert runs through `runModal(cancellingOnEscapeWith:)`.
///
/// A button has a single key equivalent, and the first button of an alert holds Return. A dialog
/// that guards against losing data keeps "Cancel" first, so that Return cannot discard anything,
/// and the destructive button behind it gets no key at all. Escape then needs a key monitor for
/// the time of the modal run, independent of the button's title.
extension NSAlert {
    private static let escapeKeyCode: UInt16 = 53
    private static let modifiersThatChangeEscape: NSEvent.ModifierFlags = [
        .shift, .control, .option, .command,
    ]

    /// Adds the first button, which Return presses. Call it before any other `addButton`.
    @discardableResult
    public func addDefaultCancelButton(withTitle title: String) -> NSButton {
        let button = addButton(withTitle: title)
        assert(buttons.first === button, "The default cancel button must be the alert's first.")
        button.keyEquivalent = "\r"
        return button
    }

    /// Runs the alert like `runModal()`, and a plain Escape presses `cancelButton`.
    public func runModal(
        cancellingOnEscapeWith cancelButton: NSButton
    ) -> NSApplication.ModalResponse {
        let alertWindow = window
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let isForAlert = event.window === alertWindow
            let keyCode = event.keyCode
            let modifierFlags = event.modifierFlags
            let didCancel = MainActor.assumeIsolated {
                guard
                    isForAlert,
                    Self.cancelsOnEscape(
                        keyCode: keyCode, modifierFlags: modifierFlags,
                        isAlertWindowKey: alertWindow.isKeyWindow)
                else { return false }
                cancelButton.performClick(nil)
                return true
            }
            return didCancel ? nil : event
        }
        defer {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        return runModal()
    }

    /// Whether a key press cancels the alert: Escape without Shift, Control, Option or Command,
    /// while the alert is the key window. Caps Lock does not matter.
    static func cancelsOnEscape(
        keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags, isAlertWindowKey: Bool
    ) -> Bool {
        guard isAlertWindowKey, keyCode == escapeKeyCode else { return false }
        return modifierFlags.intersection(modifiersThatChangeEscape).isEmpty
    }
}
