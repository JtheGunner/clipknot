import AppKit
import Foundation

@testable import ClipKnotCore

/// A pasteboard of its own per test, never the one of the user.
final class TestBoard: Sendable {
    let board: SystemSafePasteBoard
    nonisolated(unsafe) let pasteboard: NSPasteboard

    init() {
        pasteboard = NSPasteboard(
            name: NSPasteboard.Name("li.wuermli.clipknot.test.\(UUID().uuidString)"))
        board = SystemSafePasteBoard(pasteboard: pasteboard)
    }

    deinit { pasteboard.releaseGlobally() }

    static let forms = SafePasteForms.standard()
}
