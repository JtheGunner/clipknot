import Foundation

/// The menu text shown when capture could not start.
public enum CaptureProblem {
    private static let prefix = String(localized: "Recording inactive: ")

    /// Names the reason when the user can fix it; otherwise keeps a generic text, because other
    /// errors carry technical detail that does not belong in the menu. Long explanations get a
    /// short title that points to the dialog text from `detailText(for:)`.
    public static func menuText(for error: Error) -> String {
        if case DatabaseError.schemaTooNew = error {
            return prefix
                + String(localized: "The database comes from a newer version – update ClipKnot")
        }
        if error is Sandbox.SandboxError {
            return prefix + String(localized: "Start the sandbox only through sandbox.sh")
        }
        guard let migrationError = error as? LegacyMigrationError else {
            return prefix + String(localized: "Database or settings unreadable")
        }
        switch migrationError {
        case .legacyKeyMissing:
            return prefix + String(localized: "Key missing – details …")
        case .databaseKeyMismatch:
            return prefix + String(localized: "Key does not match – details …")
        case .legacyAppRunning, .keychainAccessDenied:
            return prefix + (migrationError.errorDescription ?? "")
        }
    }

    /// The full explanation with the recovery steps for problems whose menu title only points
    /// to it; nil when the menu text already says everything.
    public static func detailText(for error: Error) -> String? {
        guard let migrationError = error as? LegacyMigrationError else { return nil }
        switch migrationError {
        case .legacyKeyMissing, .databaseKeyMismatch:
            return migrationError.errorDescription
        case .legacyAppRunning, .keychainAccessDenied:
            return nil
        }
    }
}
