import AppKit
import Foundation
import Testing

@testable import ClipKnotCore

/// A pasteboard of its own per test, never the one of the user. For what macOS has a part in; what
/// only follows the rules of ClipKnot uses `MemoryBoard`.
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

enum SafePasteTests {
    /// Ends a test that waits for ever. The time a test spends in the queue counts: on a small
    /// runner, where the whole test run needs more than ten minutes, a test that takes milliseconds
    /// was seen to end after nine.
    static let timeLimit = TimeLimitTrait.Duration.minutes(20)
}
