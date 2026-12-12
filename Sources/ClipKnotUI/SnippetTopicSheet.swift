import ClipKnotCore
import SwiftUI

/// The sheet of the context menu entry "Thema festlegen …": a text field with the topics in use
/// as suggestions, and a way back to the topic read from the text.
struct SnippetTopicSheet: View {
    let model: SnippetsModel
    let snippet: Snippet

    @State private var draft = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set topic").font(AreaFont.heading)
            Text(
                "The topic classifies the snippet in the list and in the filter. Without a topic of its own, the one read from the text applies."
            )
            .font(AreaFont.note)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                InputField(
                    text: $draft,
                    prompt: snippetAutomaticTopicPrompt(model.derivedTopic(of: snippet))
                )
                .onSubmit { save() }
                SnippetTopicSuggestionMenu(suggestions: model.topicSuggestions) { draft = $0 }
            }
            if let problem {
                ToneLabel(tone: .failure, text: problem)
            }
            HStack {
                Button("Automatic") { draft = "" }
                    .disabled(draft.isEmpty)
                    .help("Clear the field so the topic from the text applies again")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { draft = snippet.topicOverride ?? "" }
        .onChange(of: draft) { problem = nil }
    }

    private func save() {
        if let refusal = model.setTopic(SnippetTopic.normalised(draft), ofSnippet: snippet.id) {
            problem = refusal
        } else {
            dismiss()
        }
    }
}
