import AppKit
import Foundation
import Testing

@testable import ClipKnotCore

/// The pasteboard with everybody at it at once, as in the running app. A mistake here is no failed
/// expectation: AppKit ends the process.
@Suite(.timeLimit(SafePasteTests.timeLimit)) struct SafePastePasteboardLaneTests {
    private final class Results<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [T] = []
        func add(_ value: T) { lock.withLock { values.append(value) } }
        var all: [T] { lock.withLock { values } }
    }

    /// The history, the scriptable interface, safe paste and the main thread, each as fast as it
    /// can.
    @MainActor
    @Test func everybodyUsesThePasteboardAtOnce() async throws {
        let rig = RunnerRig(watches: true)
        let pasteboard = rig.test.pasteboard
        let writer = OwnCopyWriter(pasteboard: pasteboard)
        let secret = "token: " + SafePasteFixture.token
        rig.start()
        let end = Date(timeIntervalSinceNow: 2)
        let rounds = Results<String>()
        let group = DispatchGroup()
        func hammer(_ name: String, _ step: @escaping @Sendable () -> Void) {
            DispatchQueue(label: name).async(group: group) {
                while Date() < end {
                    step()
                    rounds.add(name)
                }
            }
        }
        let history = SystemPasteboard(pasteboard: pasteboard)
        hammer("history") {
            _ = history.changeCount
            _ = history.snapshot()
        }
        let script = SystemScriptClipboard(writer: writer)
        hammer("script") { _ = script.write("from a script") }
        hammer("safe paste") {
            rig.front.showChat()
            rig.runner.applicationDidChange()
            rig.front.showOther()
            rig.runner.applicationDidChange()
            rig.runner.waitUntilIdle()
        }
        while Date() < end {
            pasteboard.clearContents()
            pasteboard.setString(secret, forType: .string)
            _ = pasteboard.types
            _ = writer.changeCount
            _ = pasteboard.string(forType: .string)
            rounds.add("main")
            try await Task.sleep(for: .milliseconds(1))
        }
        await withCheckedContinuation { continuation in
            group.notify(queue: .main) { continuation.resume() }
        }
        #expect(Set(rounds.all) == ["history", "script", "safe paste", "main"])

        // And it still does what it is there for.
        rig.test.copy(secret)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(SafePasteFixture.token))
        rig.runner.stop()
        #expect(rig.test.text == secret)
    }

    /// `stop` waits on the main thread for work that needs the main thread.
    @MainActor
    @Test func switchingOffOnTheMainThreadDoesNotWaitForItself() {
        let rig = RunnerRig()
        rig.start()
        for _ in 0..<20 {
            rig.test.copy(SafePasteFixture.config)
            rig.front.showChat()
            rig.look()
            #expect(!rig.test.holds(SafePasteFixture.password))
            // Work that is still under way when the switch moves.
            rig.runner.applicationDidChange()
            let start = ProcessInfo.processInfo.systemUptime
            rig.runner.stop()
            #expect(ProcessInfo.processInfo.systemUptime - start < 1)
            #expect(rig.test.text == SafePasteFixture.config)
            rig.runner.start()
        }
        rig.runner.stop()
    }

    /// The paste key while the main thread is busy: typing goes on, and nothing gets through.
    @MainActor
    @Test func aBusyMainThreadHoldsThePasteAndNotTheKeyboard() async throws {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy("token: " + SafePasteFixture.token)
        rig.front.showChat()
        let handled = Results<(passed: Bool, took: TimeInterval)>()
        let posted = Results<[String]>()
        let gate = SafePasteKeyGate<String>(
            prepare: { rig.runner.preparePaste($0) }, post: { posted.add($0) })
        DispatchQueue(label: "keys").async {
            for (key, isPaste) in [("v", true), ("a", false)] {
                let start = ProcessInfo.processInfo.systemUptime
                let passed = gate.handle(key, isPaste: isPaste)
                handled.add((passed, ProcessInfo.processInfo.systemUptime - start))
            }
        }
        Self.block(for: 0.6)
        #expect(handled.all.map(\.passed) == [false, false])
        #expect(handled.all.allSatisfy { $0.took < 0.5 })
        #expect(posted.all.isEmpty)
        for _ in 0..<100 where posted.all.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(posted.all == [["v", "a"]])
        #expect(!rig.test.holds(SafePasteFixture.token))
        rig.runner.stop()
    }

    /// Quitting waits on the main thread for the request of a script, which may be about to copy.
    @MainActor
    @Test func quittingDuringACopyOfAScriptDoesNotWaitForEver() async throws {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy("before")
        let script = SystemScriptClipboard(
            writer: OwnCopyWriter(pasteboard: rig.test.pasteboard), patience: 0.3)
        let results = Results<Bool>()
        let requests = DispatchQueue(label: "requests")
        requests.async { results.add(script.write("from a script")) }
        let start = ProcessInfo.processInfo.systemUptime
        Self.shutDown(requests)
        #expect(ProcessInfo.processInfo.systemUptime - start < 2)
        #expect(results.all == [false])
        // What was given up does not happen later either.
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.test.text == "before")
        rig.runner.stop()
    }

    private static func shutDown(_ queue: DispatchQueue) { queue.sync {} }

    private static func block(for seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    @Test func whileSafePasteIsOffTheHistoryReadsOnItsOwnThread() async {
        let lane = PasteboardLane()
        let onMain = await withCheckedContinuation { continuation in
            DispatchQueue(label: "history").async {
                let before = lane.access { Thread.isMainThread }
                lane.claim()
                let during = lane.access { Self.isServedByMainQueue }
                lane.release()
                let after = lane.access { Thread.isMainThread }
                continuation.resume(returning: [before, during, after])
            }
        }
        #expect(onMain == [false, true, false])
    }

    private static var isServedByMainQueue: Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        return true
    }

    /// Switching on waits for a look at the pasteboard that began on another thread before.
    @Test func safePasteBeginsWhenOtherThreadsAreDone() async {
        let lane = PasteboardLane()
        let steps = Results<String>()
        await withCheckedContinuation { continuation in
            let isReading = DispatchSemaphore(value: 0)
            DispatchQueue(label: "history").async {
                lane.access {
                    isReading.signal()
                    Thread.sleep(forTimeInterval: 0.2)
                    steps.add("read")
                }
            }
            DispatchQueue(label: "safe paste").async {
                isReading.wait()
                lane.claim()
                steps.add("claimed")
                lane.release()
                continuation.resume()
            }
        }
        #expect(steps.all == ["read", "claimed"])
    }

    /// A lane that is gone must leave nothing on the main queue: a key made later can get the same
    /// address, and its owner would take the main thread for a queue of its own.
    @MainActor
    @Test func aLaneThatIsGoneLeavesNoMarkOnTheMainQueue() {
        for _ in 0..<200 { _ = PasteboardLane() }
        let keys = (0..<2000).map { _ in DispatchSpecificKey<Void>() }
        #expect(keys.allSatisfy { DispatchQueue.main.getSpecific(key: $0) == nil })
    }
}
