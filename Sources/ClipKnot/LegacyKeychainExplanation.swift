import AppKit
import ClipKnotCore
import Foundation

/// Tells a user upgrading from Clipkeep why macOS is about to ask for the Keychain password.
enum LegacyKeychainExplanation {
    private static let shownKey = "legacyKeychainExplanationShown"

    /// Shows the explanation the first time only. Blocks the calling background task until the
    /// user confirms, so the macOS prompt does not appear before it.
    static func showOnce() {
        guard !UserDefaults.standard.bool(forKey: shownKey) else { return }
        UserDefaults.standard.set(true, forKey: shownKey)
        DispatchQueue.main.sync {
            let alert = NSAlert()
            alert.messageText = String(
                localized: "\(AppInfo.name) takes over your data from Clipkeep")
            alert.informativeText = String(
                localized: """
                    macOS may ask for your keychain password several times, because the database \
                    key and the parked secrets are still shared with Clipkeep. Please allow \
                    access, preferably with “Always Allow”.
                    """)
            alert.addButton(withTitle: String(localized: "Continue"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}
