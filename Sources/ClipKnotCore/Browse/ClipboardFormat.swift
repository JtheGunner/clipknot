import Foundation

/// The texts of the clipboard history window. Dates follow the language the app runs in.
public struct ClipboardFormat: Sendable {
    private let calendar: Calendar
    private let locale: Locale
    private let now: Date

    public init(now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) {
        self.now = now
        self.calendar = calendar
        self.locale = locale
    }

    private func formatter(_ pattern: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter
    }

    /// "Today", "Yesterday" or "Mon 26.10.2026".
    public func dayTitle(_ day: Date, relativeTo: Bool = true) -> String {
        if relativeTo, calendar.isDate(day, inSameDayAs: now) { return String(localized: "Today") }
        if relativeTo, let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(day, inSameDayAs: yesterday)
        {
            return String(localized: "Yesterday")
        }
        return formatter("EE dd.MM.yyyy").string(from: day)
    }

    /// "November 2026", the heading of a month in the day filter.
    public func monthTitle(_ date: Date) -> String { formatter("LLLL yyyy").string(from: date) }

    public func time(_ date: Date) -> String { formatter("HH:mm").string(from: date) }

    public func dateTime(_ date: Date) -> String {
        formatter("dd.MM.yyyy HH:mm").string(from: date)
    }

    /// "09:15–10:02 · 12 Einträge", the title of a session row.
    public func sessionTitle(_ session: SessionSummary) -> String {
        let entries = String(localized: "\(session.eventCount) entries")
        return "\(time(session.startedAt))–\(time(session.endedAt)) · \(entries)"
    }

    /// Apps and entities of a session, for the second line of its row.
    public func sessionSubtitle(_ session: SessionSummary) -> String {
        var parts = session.dominantApps.map(\.bundleID).map(Self.appName)
        parts += session.topEntities.prefix(2).map(\.value)
        return parts.joined(separator: " · ")
    }

    /// "3 sessions · Today" style summary of a topic.
    public func topicSubtitle(_ topic: TopicSummary) -> String {
        let sessions = String(localized: "\(topic.sessionCount) sessions")
        let span =
            calendar.isDate(topic.startedAt, inSameDayAs: topic.endedAt)
            ? dayTitle(topic.endedAt)
            : String(localized: "\(dayTitle(topic.startedAt)) to \(dayTitle(topic.endedAt))")
        return "\(sessions) · \(span)"
    }

    public func entityTitle(_ entity: EntityFilter) -> String {
        "\(Self.entityKindName(entity.kind)): \(entity.value)"
    }

    public static func entityKindName(_ kind: String) -> String {
        switch kind {
        case "repo": "Repo"
        case "domain": "Domain"
        case "ticket": "Ticket"
        default: kind
        }
    }

    /// The last path component of a bundle id is the best name we have without asking the system.
    static func appName(_ bundleID: String) -> String {
        bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    /// Lines for the score explanation: one per component that contributes, then the total.
    public func scoreLines(_ score: ScoreExplanation) -> [String] {
        let names = [
            "frecency": String(localized: "Recency and frequency"),
            "repetition": String(localized: "Repetition"),
            "kind": String(localized: "Kind"), "length": String(localized: "Length"),
            "app": String(localized: "Source app"), "star": String(localized: "Star"),
            "feedback": String(localized: "Feedback"), "pin": String(localized: "Pinned"),
        ]
        var lines = score.components.filter { $0.value != 0 }.map { component in
            "\(names[component.name] ?? component.name): \(Self.signed(component.value))"
        }
        lines.append(
            String(
                localized:
                    "Total: \(Self.signed(score.total)) → importance \(Int((score.importance * 100).rounded())) %"
            )
        )
        lines.append(String(localized: "Tier: \(Self.tierName(score.tier))"))
        return lines
    }

    static func signed(_ value: Double) -> String {
        String(format: "%+.2f", value)
    }

    static func tierName(_ tier: Tier) -> String {
        switch tier {
        case .hot: String(localized: "current")
        case .warm: String(localized: "older")
        case .archive: String(localized: "Archive")
        }
    }
}
