import AppKit
import Testing

/// A wait in a UI test that checks its condition once per turn of the main actor.
///
/// It gives up only once its deadline has passed and it has checked the condition at least
/// `minimumTurns` times. Elapsed time alone is no measure on a loaded CI runner: other tests can
/// hold the main actor, so a single turn can take many seconds, and a deadline could pass before
/// the condition was checked often enough to hold. The bound stays finite: every turn ends, so a
/// condition that never holds ends the wait after the later of the deadline and `minimumTurns`
/// turns.
struct TurnWait: CustomStringConvertible {
    /// How long a wait keeps checking on an idle machine.
    static let deadline: Duration = .seconds(60)

    /// How often a wait checks its condition before it may give up, however long that takes. The
    /// longest wait needs three turns: one that sees the column fit take over and two fitted ones
    /// after it. Twenty leaves room for work that the main queue runs late.
    static let minimumTurns = 20

    /// Whether the condition held in the last turn.
    let holds: Bool
    /// How often the condition was checked.
    let turns: Int
    let elapsed: Duration

    var description: String { "\(turns) turns in \(elapsed)" }

    /// Whether a wait that has checked its condition `turns` times over `elapsed` gives up.
    static func givesUp(
        after elapsed: Duration, turns: Int, deadline: Duration = deadline,
        minimumTurns: Int = minimumTurns
    ) -> Bool {
        elapsed >= deadline && turns >= minimumTurns
    }

    /// Takes turns until one reports that the condition holds or the wait gives up. A turn lets
    /// the main actor run, for example by sleeping, and then checks the condition.
    @MainActor static func run(
        deadline: Duration = deadline, minimumTurns: Int = minimumTurns,
        _ turn: () async throws -> Bool
    ) async rethrows -> TurnWait {
        let start = ContinuousClock.now
        var turns = 0
        while true {
            let holds = try await turn()
            turns += 1
            let elapsed = ContinuousClock.now - start
            let givesUp = givesUp(
                after: elapsed, turns: turns, deadline: deadline, minimumTurns: minimumTurns)
            if holds || givesUp {
                return TurnWait(holds: holds, turns: turns, elapsed: elapsed)
            }
        }
    }

    /// Waits until `condition` holds, laying `window` out in every turn if there is one. Fails the
    /// test if the wait gives up first, saying that it waited for `expectation`.
    @MainActor static func require(
        _ expectation: String, layingOut window: NSWindow? = nil,
        deadline: Duration = deadline, minimumTurns: Int = minimumTurns,
        sourceLocation: SourceLocation = #_sourceLocation,
        until condition: () throws -> Bool
    ) async throws {
        let wait = try await run(deadline: deadline, minimumTurns: minimumTurns) {
            window?.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
            return try condition()
        }
        try #require(
            wait.holds, "Gave up waiting for \(expectation) after \(wait)",
            sourceLocation: sourceLocation)
    }

    /// Lays the window out for at least the given time and the minimum number of turns, for
    /// updates that no condition shows. A single sleep is one turn only: on a loaded runner it can
    /// end before the work that the main queue still has to do.
    @MainActor static func settle(
        _ window: NSWindow, for duration: Duration, minimumTurns: Int = minimumTurns
    ) async throws {
        _ = try await run(deadline: duration, minimumTurns: minimumTurns) {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
            return false
        }
        window.layoutIfNeeded()
    }
}
