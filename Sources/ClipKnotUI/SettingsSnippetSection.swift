import SwiftUI

/// Whether copies are collected as snippets, the backfill from the clipboard history and the
/// cleaning of stored value remainders.
struct SettingsSnippetCaptureSection: View {
    @Bindable var model: SettingsModel
    @State private var confirmsBackfill = false

    var body: some View {
        Section("Capture") {
            Toggle(
                "Capture snippets automatically",
                isOn: Binding(
                    get: { model.capturesSnippets }, set: { model.setCapturesSnippets($0) }))
            if model.services.promoter != nil { backfillRow }
            if model.services.snippets != nil { remainderRow }
        }
        .onAreaVisit(leave: {
            confirmsBackfill = false
            model.leaveRemainderCleanup()
        })
    }

    @ViewBuilder private var remainderRow: some View {
        HStack {
            Button("Clean up password remnants …") { model.startRemainderCheck() }
                .disabled(!model.canCleanRemainders)
            if model.remainderCleanup == .running {
                ProgressView().controlSize(.small)
                Text("Checking snippets …").foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(
            "Clean up password remnants?",
            isPresented: Binding(
                get: { model.remainderPrompt != nil },
                set: { if !$0 { model.cancelRemainderCleanup() } }),
            presenting: model.remainderPrompt
        ) { _ in
            Button("Clean up", role: .destructive) { model.confirmRemainderCleanup() }
            Button("Cancel", role: .cancel) { model.cancelRemainderCleanup() }
        } message: { affected in
            Text(
                "Affected snippets: \(affected). They still hold a remnant of a replaced value behind a placeholder such as <VALUE>, a password in typographic quotes such as “…”, or a password behind an option whose “--” macOS replaced, such as “—password”. It is removed from texts, comments and topics; snippets are not deleted. This cannot be undone."
            )
        }
        .sheet(
            item: Binding(
                get: { model.remainderReview },
                set: { if $0 == nil { model.cancelRemainderReview() } })
        ) { review in
            RemainderReviewSheet(
                review: review, apply: model.applyRemainderReview,
                cancel: model.cancelRemainderReview)
        }
        if case .finished(let text) = model.remainderCleanup {
            Text(text).font(AreaFont.note).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var backfillRow: some View {
        HStack {
            Button("Adopt snippets from the clipboard …") { confirmsBackfill = true }
                .disabled(!model.canBackfillSnippets)
            if model.backfill == .running {
                ProgressView().controlSize(.small)
                Text("Adopting snippets …").foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(
            "Adopt snippets from the clipboard?", isPresented: $confirmsBackfill
        ) {
            Button("Adopt") { model.startBackfill() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "ClipKnot searches the clipboard for code in Shell, SQL, YAML and common programming languages and adopts it anonymised as snippets. Deleted snippets do not come back; the clipboard stays unchanged."
            )
        }
        if case .finished(let text) = model.backfill {
            Text(text).font(AreaFont.note).foregroundStyle(.secondary)
        }
    }
}
