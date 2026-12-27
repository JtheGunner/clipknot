import AppKit
import ClipKnotCore
import ClipKnotUI
import SwiftUI

/// The form that asks for the fields of a template before it is pasted. Return confirms, Escape
/// and "Cancel" cancel, Tab moves between the fields.
@MainActor
enum TemplateFormController {
    /// The text on the clipboard, unless it is marked concealed or transient or looks like a
    /// secret: a template must not quietly show a copied password in a form field.
    static func clipboardText() -> String {
        OwnCopyWriter.shareableText() ?? ""
    }

    /// Shows the form and returns the filled values by field name, or nil when cancelled.
    /// `onKeyboardTaken` runs once the keys go to the form, possibly more than once.
    static func ask(
        templateName: String, fields: [TemplateField],
        onKeyboardTaken: @escaping @MainActor () -> Void = {}
    ) -> [String: String]? {
        let alert = NSAlert()
        alert.messageText = templateName
        alert.informativeText = String(localized: "Fill in fields")
        alert.addButton(withTitle: String(localized: "Insert"))
        alert.addCancelButton(withTitle: String(localized: "Cancel"))

        let model = TemplateFillModel(fields: fields, clipboard: clipboardText())
        let form = NSHostingView(rootView: TemplateFillView(model: model))
        form.setFrameSize(form.fittingSize)
        alert.accessoryView = form

        let observers = observeKeyboard(of: alert.window, onKeyboardTaken)
        defer {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
        }
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return model.result()
    }

    /// The window gets the keys once it is key and the app is active, in either order.
    private static func observeKeyboard(
        of window: NSWindow, _ onKeyboardTaken: @escaping @MainActor () -> Void
    ) -> [any NSObjectProtocol] {
        [NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) {
                [weak window] _ in
                MainActor.assumeIsolated {
                    if NSApp.isActive, window?.isKeyWindow == true { onKeyboardTaken() }
                }
            }
        }
    }
}
