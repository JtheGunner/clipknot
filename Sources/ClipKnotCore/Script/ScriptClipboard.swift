import Foundation

/// Puts text on the system clipboard on behalf of the scriptable interface.
public protocol ScriptClipboard: Sendable {
    /// Writes plain text; false when the pasteboard refused it.
    func write(_ text: String) -> Bool
}

/// Writes through `OwnCopyWriter`, so the clipboard watcher skips the copy instead of storing it
/// a second time.
public struct SystemScriptClipboard: ScriptClipboard {
    private let writer: OwnCopyWriter
    private let patience: TimeInterval

    /// - Parameter patience: how long to wait for a busy main thread before giving up.
    public init(writer: OwnCopyWriter = OwnCopyWriter(), patience: TimeInterval = 2) {
        self.writer = writer
        self.patience = patience
    }

    public func write(_ text: String) -> Bool {
        // When the app quits, the main thread waits for the request that is under way.
        PasteboardLane.shared.access(limit: patience) { [writer] in writer.copy(text) }
            ?? false
    }
}
