import AppKit

/// What all pastes on one pasteboard share, whichever coordinator runs them: whether one is under
/// way, and the user's content that is set aside while a paste has its own copy there.
@MainActor
final class PasteActivity {
    private static var activities: [NSPasteboard.Name: PasteActivity] = [:]

    static func shared(for pasteboard: NSPasteboard.Name) -> PasteActivity {
        if let activity = activities[pasteboard] { return activity }
        let activity = PasteActivity()
        activities[pasteboard] = activity
        return activity
    }

    /// Pastes under way, replacements of typed text not counted.
    var runningPastes = 0
    private var setAside: (backup: ClipboardBackup, changeCount: Int)?

    /// The content set aside for the copy that has this change count. A paste that starts now
    /// must restore it, not the copy of the other paste.
    func backup(setAsideAt changeCount: Int) -> ClipboardBackup? {
        setAside?.changeCount == changeCount ? setAside?.backup : nil
    }

    func setAside(_ backup: ClipboardBackup, at changeCount: Int) {
        setAside = (backup, changeCount)
    }

    /// The paste with this copy is over: what is on the pasteboard now is the user's content.
    func release(at changeCount: Int) {
        if setAside?.changeCount == changeCount { setAside = nil }
    }
}
