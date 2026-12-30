import Foundation

/// Decides which stored session each re-cut segment continues, and which topic it carries.
///
/// The row is found by the segment's first event. If that event is gone, or no longer comes first,
/// the segment takes over the row of the session its earliest known event belonged to, unless
/// another segment has that row; then it gets a new one.
///
/// The topic follows the entries that are not deleted, because a session without any is invisible
/// and leaves its topic (see `TopicService.releaseInvisibleSessions`):
/// - When the stored entries of a locked session fall apart, for example through a deletion, every
///   part keeps the topic and the lock. A context switch that only the newest copy confirms is no
///   such split: the entries it cuts off joined the session provisionally, so they start without
///   a topic.
/// - When sessions are joined, a locked topic wins over an automatic or missing one, and among
///   several locked ones the one with the earliest entry.
/// - Otherwise the topic stays with the row. If the row's own session has no entry left, the
///   session of the earliest entry passes on its topic.
struct SessionMatcher {
    /// A session as stored before the re-cut.
    struct Stored {
        let id: Int64
        let firstEventID: Int64?
        let topic: SessionTopic
    }

    /// Where an event stood before the re-cut.
    struct Membership {
        let sessionID: Int64?
        let isDeleted: Bool
    }

    struct Match {
        /// The stored session to continue; nil asks for a new row.
        let stored: Stored?
        /// Whether the session still starts with the same event.
        let keepsFirstEvent: Bool
        let topic: SessionTopic
    }

    static let noTopic = SessionTopic(topicID: nil, reason: "", similarity: 0, isLocked: false)

    private let storedByID: [Int64: Stored]
    private let storedByFirstEvent: [Int64: Stored]
    private let memberships: [Int64: Membership]
    /// Sessions that still have an entry that is not deleted.
    private let visibleSessions: Set<Int64>

    init(stored: [Stored], memberships: [Int64: Membership]) {
        storedByID = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })
        storedByFirstEvent = Dictionary(
            uniqueKeysWithValues: stored.compactMap { session in
                session.firstEventID.map { ($0, session) }
            })
        self.memberships = memberships
        visibleSessions = Set(
            memberships.values.filter { !$0.isDeleted }.compactMap(\.sessionID))
    }

    /// One match per draft, in the same order. `newCuts` holds the first events of the drafts that
    /// start there only because of the copy just made.
    func matches(for drafts: [SessionDraft], newCuts: Set<Int64>) -> [Match] {
        // Rows found by first event are taken before any other segment may reuse them.
        var taken = Set(drafts.compactMap { storedByFirstEvent[$0.firstEventID]?.id })
        return drafts.map { draft in
            if let known = storedByFirstEvent[draft.firstEventID] {
                return Match(
                    stored: known, keepsFirstEvent: true,
                    topic: topic(of: draft, row: known, cutOffFrom: nil))
            }
            let previous = draft.events.lazy.compactMap { storedSession(of: $0) }.first
            let reused = previous.flatMap { taken.insert($0.id).inserted ? $0 : nil }
            let isCutOff = reused == nil && newCuts.contains(draft.firstEventID)
            return Match(
                stored: reused, keepsFirstEvent: false,
                topic: topic(of: draft, row: reused, cutOffFrom: isCutOff ? previous?.id : nil))
        }
    }

    private func storedSession(of event: SessionEvent) -> Stored? {
        memberships[event.id]?.sessionID.flatMap { storedByID[$0] }
    }

    /// `origin` is the session a new copy cut the draft off from; it passes on nothing.
    private func topic(
        of draft: SessionDraft, row: Stored?, cutOffFrom origin: Int64?
    ) -> SessionTopic {
        let visibleEvents = draft.events.filter { memberships[$0.id]?.isDeleted == false }
        let sources = visibleEvents.compactMap { storedSession(of: $0) }
            .filter { $0.id != origin }.map(\.topic)
        if let locked = sources.first(where: { $0.isLocked && $0.topicID != nil }) { return locked }
        guard let row else { return Self.noTopic }
        // A segment without visible entries keeps its topic until clustering releases it, so an
        // undo right after the deletion brings the session back unchanged.
        if visibleEvents.isEmpty || visibleSessions.contains(row.id) { return row.topic }
        return sources.first ?? Self.noTopic
    }
}
