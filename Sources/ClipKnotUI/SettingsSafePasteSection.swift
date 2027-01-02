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
                    "In AI chats and terminals, also in those inside a code editor, keys and passwords arrive as numbered placeholders. The text window of an editor and the address bar of a browser get the original. In what you copy from an AI chat, the real values come back. Everything happens on this Mac."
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
                shortcut("Shortcut that pastes the original", for: .pasteOriginal)
                shortcut("Shortcut that pastes placeholders", for: .pastePlaceholders)
                Text(
                    "A web page gets placeholders only when ClipKnot recognises it as an AI chat or an online code editor; every other page gets the original."
                )
                .font(AreaFont.note).foregroundStyle(.secondary)
            }
        }
    }

    private func shortcut(_ title: LocalizedStringKey, for action: ShortcutAction) -> some View {
        LabeledContent(title) {
            Button(model.safePasteShortcuts[action] ?? String(localized: "Choose …")) {
                model.showShortcuts()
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
                    "Without Accessibility nothing is replaced: ClipKnot cannot see where you paste, so every place gets the original. The shortcut for placeholders works all the same."
            )
    }
}
