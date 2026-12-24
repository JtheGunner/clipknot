import Foundation

/// What a copy action put on the clipboard. It names the kind only, so a confirmation can never
/// carry content.
public enum CopiedItem: Equatable, Sendable {
    /// A clipboard history entry; nil when its stored kind is unknown.
    case entry(ContentKind?)
    case snippet
    case note

    /// The German name shown to the user.
    var kindName: String {
        switch self {
        case .snippet: "Snippet"
        case .note: String(localized: "Note")
        case .entry(let kind):
            switch kind {
            case .text: "Text"
            case .url: "Link"
            case .email: String(localized: "Email address")
            case .path: String(localized: "Path")
            case .command: String(localized: "Command")
            case .json: "JSON"
            case .stacktrace: "Stacktrace"
            case .code: "Code"
            case .number: String(localized: "Number")
            case .color: String(localized: "Colour")
            case .phone: String(localized: "Phone number")
            case .image: String(localized: "Image")
            // A secret entry is never copied by these actions.
            case .secret, nil: String(localized: "Entry")
            }
        }
    }
}

/// Where a notification is shown. The app implements it with the Notification Center.
public protocol NotificationDelivery: Sendable {
    /// Shows a notification; one with the same identifier is replaced.
    func deliver(identifier: String, title: String, body: String)
    func remove(identifier: String)
}

/// Confirms a copy with a short-lived notification, unless the user switched it off. All
/// confirmations share one identifier, so copies in quick succession never stack.
public final class CopyConfirmation: @unchecked Sendable {
    public typealias Scheduler = @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void

    static let identifier = "copy-confirmation"
    /// How long a confirmation stays, in seconds.
    static let lifetime: TimeInterval = 4

    private let control: CopyNotificationControl
    private let delivery: any NotificationDelivery
    private let schedule: Scheduler
    private let lock = NSLock()
    /// Counts the confirmations, so only the newest one's timer withdraws the notification.
    private var latest = 0

    public init(
        control: CopyNotificationControl, delivery: any NotificationDelivery,
        schedule: @escaping Scheduler = { delay, work in
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.control = control
        self.delivery = delivery
        self.schedule = schedule
    }

    /// Call after something was really written to the clipboard.
    public func copied(_ item: CopiedItem) {
        guard control.isOn else { return }
        let number = lock.withLock {
            latest += 1
            delivery.deliver(
                identifier: Self.identifier, title: String(localized: "Copied to the clipboard"),
                body: item.kindName)
            return latest
        }
        schedule(Self.lifetime) { [self] in
            lock.withLock {
                if latest == number { delivery.remove(identifier: Self.identifier) }
            }
        }
    }
}
