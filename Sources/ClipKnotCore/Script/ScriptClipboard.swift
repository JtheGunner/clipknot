import Foundation

/// Puts text on the system clipboard on behalf of the scriptable interface.
public protocol ScriptClipboard: Sendable {
    /// Writes plain text; false when the pasteboard refused it or was not reachable in time.
    func write(_ text: String) -> Bool
}

/// Writes through `OwnCopyWriter`, so the clipboard watcher skips the copy instead of storing it
/// a second time. The write runs on the main thread, see PasteboardLane. When that thread does not
/// get to it within the limit, the write is withdrawn: a script that was told "failed" must not
/// find its text on the clipboard later.
public struct SystemScriptClipboard: ScriptClipboard {
    private let writer: OwnCopyWriter
    private let limit: DispatchTimeInterval

    public init(
        writer: OwnCopyWriter = OwnCopyWriter(), limit: DispatchTimeInterval = .seconds(2)
    ) {
        self.writer = writer
        self.limit = limit
    }

    public func write(_ text: String) -> Bool {
        PasteboardLane.onMain(limit: limit) { writer.copy(text) } ?? false
    }
}
