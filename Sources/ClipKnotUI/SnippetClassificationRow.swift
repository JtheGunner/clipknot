import ClipKnotCore
import SwiftUI

/// The prompt of an empty topic field: the topic that applies while none is chosen.
func snippetAutomaticTopicPrompt(_ derived: String?) -> String {
    String(localized: "Automatic (\(derived ?? String(localized: "no topic")))")
}

/// A menu of the topics already in use, to pick one instead of typing it.
struct SnippetTopicSuggestionMenu: View {
    let suggestions: [String]
    let choose: (String) -> Void

    var body: some View {
        Menu {
            ForEach(suggestions, id: \.self) { name in
                Button(name) { choose(name) }
            }
        } label: {
            Label("Suggestions", systemImage: "list.bullet")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(suggestions.isEmpty)
        .help("Choose a topic that is already in use")
    }
}

/// The language and topic of the selected snippet, stacked to fit the info column and changeable
/// in place. Both go through the
/// model, as the context menu does. The controls are off while the text is being edited.
struct SnippetClassificationRow: View {
    @Bindable var model: SnippetsModel
    let snippet: Snippet
    let isDisabled: Bool

    @State private var topicDraft = ""
    @FocusState private var topicFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AreaSpacing.heading) {
            HStack {
                Text("Language").font(AreaFont.detail).foregroundStyle(.secondary)
                SnippetLanguagePicker(
                    selection: Binding(
                        get: { snippet.language },
                        set: { model.changeLanguage(of: snippet.id, to: $0) })
                )
                .labelsHidden()
                .help("Change the language of the snippet; structure and syntax check follow it")
                Spacer(minLength: 0)
            }
            Text("Topic").font(AreaFont.detail).foregroundStyle(.secondary)
            InputField(
                text: $topicDraft,
                prompt: snippetAutomaticTopicPrompt(model.derivedTopic(of: snippet)),
                focus: $topicFocused
            )
            .onSubmit { applyTopic() }
            HStack {
                SnippetTopicSuggestionMenu(suggestions: model.topicSuggestions) {
                    topicDraft = $0
                    applyTopic()
                }
                Button("Automatic") {
                    topicDraft = ""
                    applyTopic()
                }
                .disabled(snippet.topicOverride == nil)
                .help("Use the topic from the text again")
                Spacer(minLength: 0)
            }
        }
        .disabled(isDisabled)
        .onChange(of: snippet.id, initial: true) { topicDraft = snippet.topicOverride ?? "" }
        .onChange(of: snippet.topicOverride) { topicDraft = snippet.topicOverride ?? "" }
        .onChange(of: topicFocused) { if !topicFocused { applyTopic() } }
    }

    /// Stores the typed topic when it differs from the stored one. A refusal leaves the text in
    /// the field; the model shows why.
    private func applyTopic() {
        let typed = SnippetTopic.normalised(topicDraft)
        guard typed != snippet.topicOverride else { return }
        model.setTopic(typed, ofSnippet: snippet.id)
    }
}
