import AppKit
import SwiftUI
import Testing

@testable import ClipKnotUI

@MainActor @Observable private final class ProbeState {
    var presence: AreaPresence
    var isRemoved = false
    /// The hierarchy has replaced the removed probe.
    var hasReplacedProbe = false
    /// The presence the hierarchy has caught up with.
    var seenPresence: AreaPresence?
    var calls: [String] = []
    var pollCount = 0

    init(presence: AreaPresence) {
        self.presence = presence
    }
}

private struct ProbeRoot: View {
    let state: ProbeState

    var body: some View {
        if state.isRemoved {
            Color.clear.onAppear { state.hasReplacedProbe = true }
        } else {
            Color.clear
                .onAreaVisit(
                    arrive: { state.calls.append("arrive") },
                    leave: { state.calls.append("leave") }
                )
                .pollWhileAreaSettled(every: .milliseconds(10)) { state.pollCount += 1 }
                .onChange(of: state.presence, initial: true) { _, presence in
                    state.seenPresence = presence
                }
                .environment(\.areaPresence, state.presence)
        }
    }
}

private struct DismissalRoot: View {
    let state: ProbeState
    let isShown: Binding<Bool>

    var body: some View {
        Color.clear
            .dismissedOnAreaLeave(isShown)
            .onChange(of: state.presence, initial: true) { _, presence in
                state.seenPresence = presence
            }
            .environment(\.areaPresence, state.presence)
    }
}

/// The probe in a window that is never shown.
@MainActor private struct HostedProbe {
    let state: ProbeState
    let window: NSWindow

    init(presence: AreaPresence) async throws {
        state = ProbeState(presence: presence)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ProbeRoot(state: state))
        host.sizingOptions = []
        window.contentView = host
        try await wait { state.seenPresence == presence }
    }

    func show(_ presence: AreaPresence) async throws {
        state.presence = presence
        try await wait { state.seenPresence == presence }
    }

    /// Lays the window out until `condition` holds, for at most a minute: other tests can hold the
    /// main actor for seconds.
    func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        repeat {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        } while !condition() && ContinuousClock.now < deadline
        try #require(condition())
    }
}

/// Blocks the main thread, as other tests do in a parallel run.
@MainActor private func holdMainThread(for seconds: TimeInterval) {
    Thread.sleep(forTimeInterval: seconds)
}

@MainActor
@Suite("Area visit", .serialized)
struct AreaVisitTests {
    @Test func aFirstVisitArrivesAtOnceAndOnlyOnce() async throws {
        let probe = try await HostedProbe(presence: .arriving)
        #expect(probe.state.calls == ["arrive"])

        try await probe.show(.settled)
        #expect(probe.state.calls == ["arrive"])
    }

    @Test func aReturnArrivesOnlyOnceSettled() async throws {
        let probe = try await HostedProbe(presence: .settled)
        try await probe.show(.hidden)
        #expect(probe.state.calls == ["arrive", "leave"])

        try await probe.show(.arriving)
        #expect(probe.state.calls == ["arrive", "leave"])

        try await probe.show(.settled)
        #expect(probe.state.calls == ["arrive", "leave", "arrive"])
    }

    @Test func leavingBeforeSettlingStillLeaves() async throws {
        let probe = try await HostedProbe(presence: .settled)
        try await probe.show(.hidden)
        try await probe.show(.arriving)
        try await probe.show(.hidden)
        #expect(probe.state.calls == ["arrive", "leave", "leave"])
    }

    @Test func removingAShownViewLeaves() async throws {
        let probe = try await HostedProbe(presence: .settled)
        probe.state.isRemoved = true
        try await probe.wait { probe.state.calls.last == "leave" }
        #expect(probe.state.calls == ["arrive", "leave"])
    }

    @Test func removingAHiddenViewDoesNotLeaveAgain() async throws {
        let probe = try await HostedProbe(presence: .settled)
        try await probe.show(.hidden)
        probe.state.isRemoved = true
        try await probe.wait { probe.state.hasReplacedProbe }
        #expect(probe.state.calls == ["arrive", "leave"])
    }

    @Test func aViewAppearingHiddenArrivesOnlyOnceSettled() async throws {
        let probe = try await HostedProbe(presence: .hidden)
        #expect(probe.state.calls.isEmpty)

        try await probe.show(.settled)
        #expect(probe.state.calls == ["arrive"])
    }

    @Test func leavingDismissesWhatWasShown() async throws {
        let state = ProbeState(presence: .settled)
        var isShown = true
        let binding = Binding(get: { isShown }, set: { isShown = $0 })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(
            rootView: DismissalRoot(state: state, isShown: binding))
        host.sizingOptions = []
        window.contentView = host
        func wait(until condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(60)
            repeat {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            } while !condition() && ContinuousClock.now < deadline
            try #require(condition())
        }
        try await wait { state.seenPresence == .settled }
        #expect(isShown)

        state.presence = .hidden
        try await wait { !isShown }
    }

    @Test func pollingRunsOnlyWhileSettled() async throws {
        let probe = try await HostedProbe(presence: .settled)
        try await probe.wait { probe.state.pollCount > 0 }

        for presence in [AreaPresence.hidden, .arriving] {
            try await probe.show(presence)
            let count = probe.state.pollCount
            try await Task.sleep(for: .milliseconds(200))
            #expect(probe.state.pollCount == count)
        }

        let count = probe.state.pollCount
        try await probe.show(.settled)
        try await probe.wait { probe.state.pollCount > count }
    }

    /// Leaving an area cancels its polling. On a busy main actor, an interval can end before that
    /// while the poll after it has not run yet.
    @Test func aPollThatIsDueWhenThePollingIsCancelledDoesNotRun() async throws {
        var pollCount = 0
        let polling = Task { await pollUntilCancelled(every: .milliseconds(10)) { pollCount += 1 } }
        let wait = try await TurnWait.run {
            try await Task.sleep(for: .milliseconds(10))
            return pollCount > 0
        }
        try #require(wait.holds, "No poll in \(wait)")

        // No await until the task is cancelled: the interval ends, but the poll has to wait.
        holdMainThread(for: 0.1)
        let count = pollCount
        polling.cancel()
        await polling.value
        #expect(pollCount == count)
    }
}
