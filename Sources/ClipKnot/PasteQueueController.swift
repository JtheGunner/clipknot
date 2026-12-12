import AppKit
import ClipKnotCore

/// Pastes the queued entries one by one when the shortcut is pressed and tells the user how far
/// the queue is.
@MainActor
final class PasteQueueController {
    let queue: PasteQueue
    private let paster: QueuePaster
    private let pasteControl: PasteControl
    private let notice = NoticeHUD()

    init(queue: PasteQueue, pasteControl: PasteControl, coordinator: PasteCoordinator) {
        self.queue = queue
        self.pasteControl = pasteControl
        paster = QueuePaster(queue: queue, coordinator: coordinator)
    }

    /// Pastes the next entry into the app that is in front now: the shortcut is global and does
    /// not take the focus away from it.
    func pasteNext() {
        let target = PaletteController.frontmostForeignTarget()
        let restorePrevious = pasteControl.restoresClipboard
        Task { [paster, notice] in
            let result = await paster.pasteNext(into: target, restorePrevious: restorePrevious)
            if let message = Self.notice(for: result) { notice.show(message) }
        }
    }

    func clear() {
        queue.clear()
    }

    static func notice(for result: QueuePasteResult) -> String? {
        switch result {
        case .busy: nil
        case .queueEmpty: String(localized: "The queue is empty.")
        case .handled(let outcome, let remaining):
            PaletteController.notice(for: outcome)
                ?? (remaining == 0
                    ? String(localized: "Pasted – the queue is empty.")
                    : String(localized: "Pasted – \(remaining) left in the queue."))
        }
    }
}
