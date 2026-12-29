import ClipKnotCore
import SwiftUI

/// Safe paste: its switch, the permission it needs and what it does not cover.
struct SettingsSafePasteSection: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section("Safe paste") {
            Toggle(
                isOn: Binding(
                    get: { model.isSafePasteEnabled }, set: { model.setSafePaste($0) })
            ) {
                Text("Replace secrets when pasting")
                Text(
                    "In AI chats and terminals, also in those inside a code editor, keys and passwords arrive as numbered placeholders. The text window of an editor and the address bar of a browser get the original; that needs Accessibility. In what you copy from an AI chat, the real values come back. Everything happens on this Mac."
                )
            }
            if model.isSafePasteEnabled {
                if model.isSafePasteKeyTapSupported {
                    LabeledContent("Checking right before each paste (Accessibility)") {
                        if model.isSafePasteKeyTapRunning {
                            Text("Allowed")
                        } else {
                            Button("Allow …") { model.askForSafePasteAccessibility() }
                        }
                    }
                }
                Text(coverage).font(AreaFont.note).foregroundStyle(.secondary)
                Text(
                    "\(model.safePasteOriginalShortcut) pastes the original. A browser tab counts as an AI chat as long as ClipKnot may not read its address; you allow that under General > System permissions."
                )
                .font(AreaFont.note).foregroundStyle(.secondary)
            }
        }
    }

    private var coverage: String {
        model.isSafePasteKeyTapRunning
            ? String(
                localized:
                    "ClipKnot holds ⌘V back until the clipboard is safe. A paste with the mouse, or while macOS hides the keyboard for a password, is not held back; there the clipboard follows within a moment."
            )
            : String(
                localized:
                    "Without Accessibility, the clipboard follows the app in front, within a quarter of a second. Not covered: pasting right after copying, right after changing the browser tab, and into floating AI windows. Within a second after leaving a protected app, a paste may still give placeholders."
            )
    }
}
