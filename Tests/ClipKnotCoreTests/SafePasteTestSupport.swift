import AppKit
import Foundation

@testable import ClipKnotCore

/// A pasteboard of its own per test, never the one of the user.
final class TestBoard: Sendable {
    let board: SystemSafePasteBoard
    nonisolated(unsafe) let pasteboard: NSPasteboard

    init() {
        // Everything a test does to a pasteboard happens on the main thread, as in the app.
        pasteboard =
            PasteboardLane.shared.onMain {
                Box(
                    pasteboard: NSPasteboard(
                        name: NSPasteboard.Name("li.wuermli.clipknot.test.\(UUID().uuidString)")))
            }.pasteboard
        board = SystemSafePasteBoard(pasteboard: pasteboard)
    }

    deinit {
        let box = Box(pasteboard: pasteboard)
        DispatchQueue.main.async { box.pasteboard.releaseGlobally() }
    }

    private struct Box: @unchecked Sendable {
        let pasteboard: NSPasteboard
    }

    static let forms = SafePasteForms.standard()
}
