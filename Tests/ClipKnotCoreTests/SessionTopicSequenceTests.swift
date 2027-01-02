import Foundation
import Testing

@testable import ClipKnotCore

/// Goes through every short sequence of copying, copying a deleted text again, deleting, undoing
/// and locking, and checks after each step where the locked topics are.
///
/// Longer sequences, with a summary of the accepted exceptions, run on request:
///
///     CLIPKNOT_SEQUENCE_STEPS=7 ./scripts/test.sh --filter SessionTopicSequenceTests
@Suite struct SessionTopicSequenceTests {
    private static let requestedSteps = ProcessInfo.processInfo
        .environment["CLIPKNOT_SEQUENCE_STEPS"].flatMap(Int.init)
    private static let shards = 8

    enum Step: Equatable, CustomStringConvertible {
        /// Copies a new text on the website `a.example` or `b.example`.
        case copy(String)
        /// Texts are numbered in the order in which they were first copied.
        case copyAgain(Int)
        case delete(Int)
        case undo(Int)
        /// Gives the running session a topic of its own by hand.
        case lock

        var description: String {
            switch self {
            case .copy(let site): "copy \(site)"
            case .copyAgain(let text): "copy #\(text) again"
            case .delete(let text): "delete #\(text)"
            case .undo(let text): "undo #\(text)"
            case .lock: "lock"
            }
        }
    }

    /// One stored copy with the session it is in.
    private struct Entry {
        let id: Int64
        let isVisible: Bool
        let site: String
        let session: Int64
        let lockedTopic: Int64?
        /// All stored fields of the session, to notice any change.
        let fingerprint: String
    }

    @Test(arguments: 0..<shards)
    func lockedTopicsStayWhereTheDecisionsPutThem(shard: Int) throws {
        let length = Self.requestedSteps ?? 6
        let sequences = Self.sequences(length: length)
        let share = (sequences.count + Self.shards - 1) / Self.shards
        let walker = try Walker()
        defer { walker.temp.remove() }
        for sequence in sequences.dropFirst(shard * share).prefix(share) {
            try walker.walk(sequence)
        }
        for (violation, example) in walker.violations.sorted(by: { $0.key < $1.key }) {
            Issue.record("\(violation), \(example.count) times, for example \(example.sequence)")
        }
        if Self.requestedSteps != nil {
            print("shard \(shard): \(walker.checkedSteps) states")
            for (exception, example) in walker.exceptions.sorted(by: { $0.key < $1.key }) {
                print("accepted: \(exception) | \(example.count) | \(example.sequence)")
            }
        }
    }

    /// All sequences of this length that lock a session and go on afterwards. Shorter ones are
    /// their beginnings. The first step is a copy on `a`; starting on `b` is the same by symmetry.
    private static func sequences(length: Int) -> [[Step]] {
        var found: [[Step]] = []
        func extend(_ steps: [Step], isDeleted: [Bool], lockIsUseful: Bool) {
            guard steps.count < length else {
                if steps.contains(.lock), steps.last != .lock { found.append(steps) }
                return
            }
            for site in ["a", "b"] {
                extend(steps + [.copy(site)], isDeleted: isDeleted + [false], lockIsUseful: true)
            }
            for (text, deleted) in isDeleted.enumerated() {
                var changed = isDeleted
                changed[text].toggle()
                let next: [Step] = deleted ? [.copyAgain(text), .undo(text)] : [.delete(text)]
                for step in next {
                    extend(steps + [step], isDeleted: changed, lockIsUseful: true)
                }
            }
            if lockIsUseful { extend(steps + [.lock], isDeleted: isDeleted, lockIsUseful: false) }
        }
        extend([.copy("a")], isDeleted: [false], lockIsUseful: true)
        return found
    }

    /// Plays sequences in one database and judges each step by the state before and after it.
    private final class Walker {
        struct Finding {
            var count = 0
            var sequence: [Step]
        }

        let temp: TemporaryDatabase
        private let database: Database
        private let store: ContentStore
        private let actions: ItemActions
        private let service: SessionService
        private let base = Date(timeIntervalSince1970: 1_800_000_000)

        private(set) var violations: [String: Finding] = [:]
        private(set) var exceptions: [String: Finding] = [:]
        private(set) var checkedSteps = 0
        private var previous: [Step] = []
        /// Entries that were visible in a session when it was locked, and not deleted since.
        private var lockedWith: [Int64: Int64] = [:]
        /// Visible entries of locked sessions in which no such entry is left.
        private var lockedByOthers: Set<Int64> = []

        init() throws {
            temp = try TemporaryDatabase()
            database = try temp.open()
            store = ContentStore(database: database)
            actions = ItemActions(database: database)
            service = SessionService(database: database)
        }

        func walk(_ sequence: [Step]) throws {
            // The common beginning was checked with the previous sequence.
            let known = zip(sequence, previous).prefix { $0 == $1 }.count
            previous = sequence
            try reset()
            var texts: [(id: Int64, site: String)] = []
            var before: [Entry] = []
            for (index, step) in sequence.enumerated() {
                try play(step, minute: index, texts: &texts)
                let after = try entries()
                let played = Array(sequence.prefix(index + 1))
                let isNew = index >= known
                if step == .lock {
                    markLocked(in: after)
                } else {
                    judge(step, before: before, after: after, played: played, isNew: isNew)
                }
                if isNew {
                    checkedSteps += 1
                    try checkRebuild(after, played: played)
                }
                before = after
            }
        }

        private func reset() throws {
            lockedWith = [:]
            lockedByOthers = []
            try database.write { connection in
                for table in ["feedback_events", "copy_events", "contents", "sessions", "topics"] {
                    try connection.execute("DELETE FROM \(table)")
                }
            }
        }

        private func play(
            _ step: Step, minute: Int, texts: inout [(id: Int64, site: String)]
        ) throws {
            let time = base.addingTimeInterval(Double(minute) * 60)
            func copy(text: Int, site: String) throws -> Int64 {
                try store.record(
                    text: "text \(text)", copiedAt: time,
                    context: CopyContext(url: "https://\(site)/")
                ).contentID
            }
            switch step {
            case .copy(let name):
                let site = "\(name).example"
                texts.append((try copy(text: texts.count, site: site), site))
            case .copyAgain(let text): _ = try copy(text: text, site: texts[text].site)
            case .delete(let text): try actions.delete(contentID: texts[text].id, now: time)
            case .undo(let text): try actions.restore(contentID: texts[text].id, now: time)
            case .lock:
                try database.write { connection in
                    try connection.execute(
                        "INSERT INTO topics (label, created_at) VALUES ('t', 0)")
                    try connection.execute(
                        """
                        UPDATE sessions SET topic_id = ?, topic_locked = 1 WHERE id =
                            (SELECT session_id FROM copy_events ORDER BY copied_at DESC LIMIT 1)
                        """, [.int(connection.lastInsertRowID)])
                }
            }
        }

        private func entries() throws -> [Entry] {
            try database.read { connection in
                try connection.query(
                    """
                    SELECT e.id, c.deleted_at IS NULL, e.url, s.id,
                        CASE WHEN s.topic_locked THEN s.topic_id END,
                        s.id || '|' || s.first_event_id || '|' || s.event_count || '|'
                            || s.start_reason || '|' || s.start_detail || '|'
                            || ifnull(s.topic_id, '-') || '|' || s.topic_locked
                    FROM copy_events e JOIN contents c ON c.id = e.content_id
                    JOIN sessions s ON s.id = e.session_id ORDER BY e.copied_at, e.id
                    """
                ) {
                    Entry(
                        id: $0.int(0), isVisible: $0.int(1) != 0, site: $0.text(2),
                        session: $0.int(3), lockedTopic: $0.isNull(4) ? nil : $0.int(4),
                        fingerprint: $0.text(5))
                }
            }
        }

        private func markLocked(in entries: [Entry]) {
            for entry in entries where entry.session == entries.last?.session && entry.isVisible {
                lockedWith[entry.id] = entry.lockedTopic
                lockedByOthers.remove(entry.id)
            }
        }

        /// The rules, worded on what is stored before and after a step:
        /// - A visible entry of a locked session keeps the topic and the lock. Exceptions: the
        ///   newest copy confirms the context switch that cuts the entry off, or an earlier
        ///   visible entry of another locked session is in the same session now.
        /// - A visible session is locked to a topic only if one of its visible entries was locked
        ///   to it before the step, and was not cut off by the newest copy.
        private func judge(
            _ step: Step, before: [Entry], after: [Entry], played: [Step], isNew: Bool
        ) {
            let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
            for session in Dictionary(grouping: after, by: \.session).values {
                let origin = cutOffOrigin(of: session, step: step, old: old, after: after)
                let visible = session.filter(\.isVisible)
                let expected = visible.lazy.compactMap { entry -> Int64? in
                    guard let was = old[entry.id], was.session != origin else { return nil }
                    return was.lockedTopic
                }.first
                guard let topic = visible.first.map(\.lockedTopic) else { continue }
                guard topic == expected else {
                    let violation =
                        expected == nil
                        ? "a lock reached entries that had none"
                        : (topic == nil ? "a lock was lost" : "the wrong lock won")
                    if isNew { note(violation, played, in: &violations) }
                    continue
                }
                noteExceptions(
                    visible, topic: topic, isCutOff: origin != nil, step: step, played: played,
                    isNew: isNew)
            }
            for entry in after where !entry.isVisible { lockedWith[entry.id] = nil }
        }

        /// The session that the newest copy cut this one off from: it goes on in an earlier
        /// session, and this one starts on the website of the newest copy.
        private func cutOffOrigin(
            of session: [Entry], step: Step, old: [Int64: Entry], after: [Entry]
        ) -> Int64? {
            switch step {
            case .copy, .copyAgain: break
            case .delete, .undo, .lock: return nil
            }
            guard let first = session.first, first.isVisible, first.site == after.last?.site,
                let origin = old[first.id]?.session,
                after.contains(where: { $0.id < first.id && old[$0.id]?.session == origin })
            else { return nil }
            return origin
        }

        /// What the rules allow although the entries themselves tell a different story.
        private func noteExceptions(
            _ visible: [Entry], topic: Int64?, isCutOff: Bool, step: Step, played: [Step],
            isNew: Bool
        ) {
            let kind = String(step.description.prefix { $0 != " " })
            for entry in visible {
                guard let own = lockedWith[entry.id], own != topic else { continue }
                lockedWith[entry.id] = topic
                let reason = isCutOff ? "cut off by the newest copy" : "joined another locked one"
                guard isNew else { continue }
                note("\(kind): entry lost its lock, \(reason)", played, in: &exceptions)
            }
            let ids = visible.map(\.id)
            let hasLockedEntry = visible.contains { lockedWith[$0.id] == topic }
            guard topic != nil, !hasLockedEntry else {
                lockedByOthers.subtract(ids)
                return
            }
            // Later copies that join such a session are no new exception.
            if isNew, lockedByOthers.isDisjoint(with: ids) {
                note("\(kind): lock without an entry locked by hand", played, in: &exceptions)
            }
            lockedByOthers.formUnion(ids)
        }

        private func checkRebuild(_ stored: [Entry], played: [Step]) throws {
            for _ in 0..<2 {
                try service.rebuild()
                if try entries().map(\.fingerprint) != stored.map(\.fingerprint) {
                    note("a rebuild changed the sessions", played, in: &violations)
                }
            }
        }

        private func note(
            _ text: String, _ played: [Step], in findings: inout [String: Finding]
        ) {
            var finding = findings[text] ?? Finding(sequence: played)
            finding.count += 1
            if played.count < finding.sequence.count { finding.sequence = played }
            findings[text] = finding
        }
    }
}
