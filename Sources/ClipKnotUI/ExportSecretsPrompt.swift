import SwiftUI

/// An export that waits for the user because it would write notes or templates that hold a secret.
public struct ExportSecretsPrompt: Equatable, Sendable {
    public let notes: Int
    public let templates: Int

    public var title: String { String(localized: "Export secrets as plain text?") }

    public var message: String {
        String(
            localized:
                "ClipKnot found possible secrets in notes (\(notes)) and templates (\(templates)). Anyone who can open the export can read them. To leave them out, cancel and remove them from the texts first."
        )
    }
}

extension View {
    /// Asks before an export writes secrets from notes and templates.
    func exportSecretsDialog(
        _ prompt: ExportSecretsPrompt?, confirm: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) -> some View {
        confirmationDialog(
            prompt?.title ?? "",
            isPresented: Binding(get: { prompt != nil }, set: { if !$0 { cancel() } }),
            presenting: prompt
        ) { _ in
            Button("Export anyway", role: .destructive, action: confirm)
            Button("Cancel", role: .cancel, action: cancel)
        } message: {
            Text($0.message)
        }
    }
}
