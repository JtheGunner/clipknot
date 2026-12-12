import ClipKnotCore
import SwiftUI

/// An import that waits for the user because it would write entries older than the retention
/// period, which the next maintenance pass deletes.
public struct ImportRetentionPrompt: Equatable, Sendable {
    public let period: RetentionPeriod
    public let affected: Int

    public static let countFailedMessage =
        String(
            localized:
                "It could not be checked whether the retention would delete entries. Nothing was imported."
        )

    private var days: Int { Int(period.days ?? 0) }

    public var title: String { String(localized: "Import despite a retention of \(days) days?") }

    public var message: String {
        let period = String(localized: "\(days) days")
        return String(
            localized:
                "\(affected) entries are older than \(period) and will be permanently deleted in the next maintenance run (within about an hour). To keep them, first set the retention to “Forever” under Settings > Clipboard."
        )
    }
}

extension View {
    /// Asks before an import writes entries that the retention would delete.
    func importRetentionDialog(
        _ prompt: ImportRetentionPrompt?, confirm: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) -> some View {
        confirmationDialog(
            prompt?.title ?? "",
            isPresented: Binding(get: { prompt != nil }, set: { if !$0 { cancel() } }),
            presenting: prompt
        ) { _ in
            Button("Import anyway", role: .destructive, action: confirm)
            Button("Cancel", role: .cancel, action: cancel)
        } message: {
            Text($0.message)
        }
    }
}
