import AppKit
import Testing

/// Counts its layouts and asks for another one after each, on the next turn of the main queue.
private final class LayoutCounter: NSView {
    private(set) var layouts = 0

    override func layout() {
        super.layout()
        layouts += 1
        DispatchQueue.main.async { self.needsLayout = true }
    }
}

@Suite("Turn wait")
struct TurnWaitTests {
    @Test func aWaitKeepsGoingBeforeItsDeadline() {
        #expect(!TurnWait.givesUp(after: .seconds(59), turns: 0))
        #expect(!TurnWait.givesUp(after: .seconds(59), turns: 1_000))
    }

    /// A starved main actor: the deadline has passed after a few turns only, as on the loaded CI
    /// runner where a single turn took many seconds.
    @Test func aWaitKeepsGoingPastItsDeadlineUntilItHasTakenTheMinimumTurns() {
        #expect(!TurnWait.givesUp(after: .seconds(375), turns: 1))
        #expect(!TurnWait.givesUp(after: .seconds(375), turns: TurnWait.minimumTurns - 1))
    }

    @Test func aWaitGivesUpOnceItsDeadlineHasPassedAndItHasTakenTheMinimumTurns() {
        #expect(TurnWait.givesUp(after: .seconds(60), turns: TurnWait.minimumTurns))
        #expect(TurnWait.givesUp(after: .seconds(375), turns: TurnWait.minimumTurns + 1))
    }

    /// The longest wait for the area table columns needs a turn that sees the probe take over and
    /// two fitted turns after it; the minimum leaves room for late work of the main queue as well.
    @Test func theMinimumTurnsLeaveRoomForATakeOverAndTwoFittedTurns() {
        #expect(TurnWait.minimumTurns >= 3 * 3)
    }

    @MainActor
    @Test func aConditionThatNeverHoldsEndsTheWaitAfterTheMinimumTurns() async {
        var calls = 0
        let wait = await TurnWait.run(deadline: .zero, minimumTurns: 3) {
            calls += 1
            return false
        }
        #expect(!wait.holds)
        #expect(wait.turns == 3)
        #expect(calls == 3)
        #expect(wait.description.hasPrefix("3 turns in "))
    }

    @MainActor
    @Test func aWaitEndsAtTheTurnItsConditionHolds() async {
        var calls = 0
        let wait = await TurnWait.run(deadline: .seconds(60), minimumTurns: 3) {
            calls += 1
            return calls == 2
        }
        #expect(wait.holds)
        #expect(wait.turns == 2)
    }

    @MainActor
    @Test func anErrorOfATurnEndsTheWait() async {
        struct Stop: Error {}
        var calls = 0
        await #expect(throws: Stop.self) {
            _ = try await TurnWait.run(deadline: .zero, minimumTurns: 3) {
                calls += 1
                throw Stop()
            }
        }
        #expect(calls == 1)
    }

    /// A wait whose condition never holds fails the test in finite time and names what was missing.
    @MainActor
    @Test func aRequiredConditionThatNeverHoldsFailsNamingWhatWasWaitedFor() async throws {
        var checks = 0
        try await withKnownIssue {
            try await TurnWait.require(
                "the area to settle", deadline: .zero, minimumTurns: 3
            ) {
                checks += 1
                return false
            }
        } matching: { issue in
            issue.comments.contains {
                $0.rawValue.hasPrefix("Gave up waiting for the area to settle after 3 turns in ")
            }
        }
        #expect(checks == 3)
    }

    /// However short the time is, work that takes several turns of the main queue gets them.
    @MainActor
    @Test func settlingTakesTheMinimumTurns() async throws {
        let view = LayoutCounter()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view

        try await TurnWait.settle(window, for: .zero, minimumTurns: 5)

        #expect(view.layouts >= 5)
    }

    @MainActor
    @Test func aRequiredConditionThatHoldsEndsTheWait() async throws {
        var checks = 0
        try await TurnWait.require("the third check", deadline: .zero, minimumTurns: 5) {
            checks += 1
            return checks == 3
        }
        #expect(checks == 3)
    }
}
