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
                    permissions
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

    /// Each permission on its own row, and what is still in the way.
    @ViewBuilder private var permissions: some View {
        permission(
            "Seeing where you paste (Accessibility)",
            isGranted: model.safePasteReadiness != .nothingReplaced
        ) { model.askForSafePasteAccessibility() }
        if model.showsSafePasteInputMonitoring {
            permission(
                "Holding ⌘V back (Input Monitoring)", isGranted: model.inputMonitoringGranted
            ) { model.askForInputMonitoring() }
        }
        switch model.safePasteReadiness {
        case .held:
            EmptyView()
        case .needsRestart:
            ToneLabel(
                tone: .failure,
                text: String(
                    localized: "Quit ClipKnot and open it again. Only then does macOS apply this."),
                font: AreaFont.note)
        case .nothingReplaced, .needsInputMonitoring:
            Text(
                "After you allow it, quit ClipKnot and open it again. Still not allowed here? Remove ClipKnot in System Settings and add it again."
            )
            .font(AreaFont.note).foregroundStyle(.secondary)
        }
    }

    private func permission(
        _ title: LocalizedStringKey, isGranted: Bool, allow: @escaping () -> Void
    ) -> some View {
        LabeledContent(title) {
            if isGranted {
                Text("Allowed")
            } else {
                Button("Allow …", action: allow)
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
        switch model.safePasteReadiness {
        case .held:
            String(
                localized:
                    "ClipKnot holds ⌘V back until the clipboard is safe. A paste with the mouse, or while macOS hides the keyboard for a password, is not held back; there the clipboard follows within a moment."
            )
        case .nothingReplaced:
            String(
                localized:
                    "Without Accessibility nothing is replaced: ClipKnot cannot see where you paste, so every place gets the original. The shortcut for placeholders works all the same."
            )
        case .needsInputMonitoring, .needsRestart:
            String(
                localized:
                    "⌘V is not held back at the moment: secrets are replaced when you switch to another app, but a very fast paste can still get the original."
            )
        }
    }
}
