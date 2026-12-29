import ClipKnotCore
import SwiftUI

/// Safe paste: its switch, the targets, the permission, the known secrets and the policy of the
/// organisation.
struct SettingsSafePasteSection: View {
    @Bindable var model: SettingsModel
    @State private var asksToForget = false

    private var rules: SafePasteRules { model.safePasteRules }

    var body: some View {
        Section("Safe paste") {
            Toggle(
                isOn: Binding(get: { rules.isEnabled }, set: { model.setSafePaste($0) })
            ) {
                Text("Replace secrets when pasting")
                Text(
                    "In AI chats, terminals and editors, keys and passwords arrive as numbered placeholders. In what you copy from an AI chat, the real values come back. Everything happens on this Mac."
                )
            }
            .disabled(rules.isLocked)
            policy
            if rules.isEnabled {
                targets
                permission
                if model.safePasteState.isVaultVolatile {
                    ToneLabel(
                        tone: .warning,
                        text: String(
                            localized:
                                "The Keychain could not be used. Placeholders get their values back only until you quit ClipKnot."
                        ), font: AreaFont.note)
                }
            }
            secrets
        }
    }

    @ViewBuilder private var policy: some View {
        if let problem = rules.managed.problem {
            ToneLabel(tone: .failure, text: text(for: problem), font: AreaFont.note)
        } else if rules.managed.policy != nil {
            LabeledContent(
                rules.isLocked
                    ? String(localized: "Managed by") : String(localized: "Preset by"),
                value: rules.organisation ?? String(localized: "your organisation"))
        }
        ForEach(rules.managed.warnings, id: \.self) { warning in
            ToneLabel(
                tone: .warning, text: String(localized: "Policy: \(warning)"), font: AreaFont.note)
        }
        if rules.auditPolicy != nil {
            Text(
                "Your organisation keeps a log of counts, times and apps on this Mac. It never holds copied text."
            )
            .font(AreaFont.note).foregroundStyle(.secondary)
        }
    }

    private func text(for problem: ManagedSafePastePolicy.Problem) -> String {
        let reason =
            switch problem {
            case .unreadable: String(localized: "The file cannot be read.")
            case .notProtected:
                String(localized: "The file must belong to root, and nobody else may write to it.")
            case .invalid(let message): message
            }
        return String(
            localized:
                "The policy of your organisation is broken, so the strictest rules apply. \(reason)"
        )
    }

    @ViewBuilder private var targets: some View {
        LabeledContent("AI chats", value: String(localized: "always protected"))
        Picker(
            "Terminals",
            selection: Binding(
                get: { model.safePasteChoices.terminals },
                set: { model.setSafePasteTerminals($0) })
        ) {
            Text("always").tag(SafePasteControl.Terminals.always)
            Text("only while an AI tool runs").tag(SafePasteControl.Terminals.withAITool)
        }
        .disabled(rules.isLocked)
        Toggle(
            isOn: Binding(
                get: { model.safePasteChoices.protectsEditors },
                set: { model.setSafePasteEditors($0) })
        ) {
            Text("Editors")
            Text("Editors with a built-in AI chat stay protected.")
        }
        .disabled(rules.isLocked)
        Text(
            "A browser tab counts as an AI chat as long as ClipKnot may not read its address. You allow that under General > System permissions."
        )
        .font(AreaFont.note).foregroundStyle(.secondary)
    }

    @ViewBuilder private var permission: some View {
        if model.isSafePasteKeyTapSupported {
            LabeledContent("Checking right before each paste (Accessibility)") {
                if model.isSafePasteKeyTapRunning {
                    Text("Allowed")
                } else {
                    Button("Allow …") { model.askForSafePasteAccessibility() }
                }
            }
        }
        Text(
            model.isSafePasteKeyTapRunning
                ? String(
                    localized:
                        "ClipKnot holds ⌘V back until the clipboard is safe. A paste with the mouse, or while macOS hides the keyboard for a password, is not held back; there the clipboard follows within a moment."
                )
                : String(
                    localized:
                        "Without Accessibility, the clipboard follows the app in front, within a quarter of a second. Not covered: pasting right after copying, right after changing the browser tab, and into floating AI windows. Within a second after leaving a protected app, a paste may still give placeholders."
                )
        )
        .font(AreaFont.note).foregroundStyle(.secondary)
        LabeledContent("Paste original", value: originalText)
    }

    private var originalText: String {
        switch rules.original {
        case .allowed: model.safePasteOriginalShortcut
        case .reason: String(localized: "\(model.safePasteOriginalShortcut), with a reason")
        case .forbidden: String(localized: "not allowed by your organisation")
        }
    }

    @ViewBuilder private var secrets: some View {
        LabeledContent("Known secrets") {
            HStack {
                Text(model.safePasteState.secrets.formatted())
                Button("Forget all …") { asksToForget = true }
                    .disabled(model.safePasteState.secrets == 0)
            }
        }
        .confirmationDialog("Forget all known secrets?", isPresented: $asksToForget) {
            Button("Forget all", role: .destructive) { model.forgetSafePasteSecrets() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Placeholders in answers you have not copied yet will not get their values back.")
        }
    }
}
