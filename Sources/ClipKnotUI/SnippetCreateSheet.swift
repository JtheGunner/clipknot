import ClipKnotCore
import SwiftUI

/// The sheet for adding a snippet by hand: text, language and comment. The language follows the
/// detector while the user types, until they pick one; plain text when nothing is detected.
struct SnippetCreateSheet: View {
    let model: SnippetsModel

    @State private var text = ""
    @State private var language = SnippetLanguage.plaintext
    @State private var languageChosenByUser = false
    @State private var comment = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add snippet").font(AreaFont.heading)
            Text("Text").font(AreaFont.detail).foregroundStyle(.secondary)
            InputTextArea(text: $text, accessibilityTitle: "Text", minHeight: 180)
            SyntaxStatusView(check: SnippetValidator.check(text, language: language))
            SnippetLanguagePicker(
                selection: Binding(
                    get: { language },
                    set: {
                        language = $0
                        languageChosenByUser = true
                    }))
            Text("Comment").font(AreaFont.detail).foregroundStyle(.secondary)
            InputField(text: $comment, prompt: String(localized: "Add comment"))
            if let problem {
                ToneLabel(tone: .failure, text: problem)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                // Plain Return belongs to the multiline text; the shortcut is Command-Return.
                Button("Save", action: save)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onChange(of: text) {
            problem = nil
            if !languageChosenByUser { language = model.guessLanguage(text) }
        }
    }

    private func save() {
        if let refusal = model.create(text: text, language: language, comment: comment) {
            problem = refusal
        } else {
            dismiss()
        }
    }
}
