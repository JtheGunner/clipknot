import AppKit
import ClipKnotCore
@preconcurrency import UserNotifications
import os

/// Tells the user that a copy was taken for a secret and offers "Not a secret" for a short time.
final class SecretNotifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    /// How long the undo button stays on screen.
    static let undoWindow: TimeInterval = 60

    private nonisolated static let logger = Logger(
        subsystem: AppInfo.bundleIdentifier, category: "notifications")
    private static let categoryID = "secretParked"
    private static let actionID = "notSecret"

    private let lock = NSLock()
    private var undoHandler: (@Sendable (Int64) async -> Bool)?

    /// Called with the secret's id when the user presses "Not a secret"; true if it worked.
    func setUndoHandler(_ handler: @escaping @Sendable (Int64) async -> Bool) {
        lock.withLock { undoHandler = handler }
    }

    /// Notifications need an app bundle; a bare executable (swift run) has none.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func start() {
        guard let center else { return }
        center.delegate = self
        let undo = UNNotificationAction(
            identifier: Self.actionID, title: String(localized: "Not a secret"),
            options: [.authenticationRequired])
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.categoryID, actions: [undo], intentIdentifiers: [])
        ])
        center.requestAuthorization(options: [.alert]) { _, error in
            if let error {
                Self.logger.error(
                    "Notification permission failed: \(String(describing: error), privacy: .public)"
                )
            }
        }
    }

    func secretParked(_ secret: ParkedSecret) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Secret secured")
        content.body = secret.label
        content.categoryIdentifier = Self.categoryID
        content.userInfo = ["id": Int(secret.id)]
        post(content, identifier: "secret-\(secret.id)", expiresAfter: Self.undoWindow)
    }

    /// A detected secret could not be parked and was not stored. One fixed identifier, so a
    /// series of failures shows a single notification instead of a stack.
    func secretNotParked() {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Secret not secured")
        content.body =
            String(localized: "The keychain was not accessible. The copied secret was not stored.")
        post(content, identifier: "secret-not-parked", expiresAfter: 60)
    }

    private func post(
        _ content: UNMutableNotificationContent, identifier: String, expiresAfter: TimeInterval
    ) {
        guard let center else { return }
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) {
            error in
            if let error {
                Self.logger.error(
                    "Notification failed: \(String(describing: error), privacy: .public)")
            }
        }
        // The undo button must not outlive its window.
        DispatchQueue.global().asyncAfter(deadline: .now() + expiresAfter) {
            UNUserNotificationCenter.current().removeDeliveredNotifications(
                withIdentifiers: [identifier])
        }
    }

    private func report(_ message: String) {
        let content = UNMutableNotificationContent()
        content.title = "ClipKnot"
        content.body = message
        post(content, identifier: "secret-result-\(UUID().uuidString)", expiresAfter: 10)
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == Self.actionID,
            let number = response.notification.request.content.userInfo["id"] as? Int
        else { return }
        let id = Int64(number)
        // Pressed after the window (a notification kept in the Notification Center): too late.
        guard Date().timeIntervalSince(response.notification.date) <= Self.undoWindow else {
            report(String(localized: "Undo no longer possible"))
            return
        }
        let handler = lock.withLock { undoHandler }
        let worked = await handler?(id) ?? false
        report(
            worked
                ? String(localized: "Restored as a normal entry")
                : String(localized: "Restoring failed"))
    }
}
