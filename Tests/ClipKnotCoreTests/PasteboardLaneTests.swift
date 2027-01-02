import AppKit
import Foundation
import Testing

@testable import ClipKnotCore

/// Every test uses a pasteboard of its own, never the general one.
@Suite(.serialized) struct PasteboardLaneTests {
    /// A pasteboard under a unique name that is released at the end of the test.
    private final class Board: @unchecked Sendable {
        let pasteboard = NSPasteboard(
            name: NSPasteboard.Name("li.wuermli.clipknot.test.\(UUID().uuidString)"))
        var reader: SystemPasteboard { SystemPasteboard(pasteboard: pasteboard) }

        /// A copy by another app: without the marker of ClipKnot's own copies.
        @MainActor func copy(_ text: String) {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }

        @MainActor var text: String? { pasteboard.string(forType: .string) }

        func scriptClipboard(limit: DispatchTimeInterval = .seconds(60)) -> SystemScriptClipboard {
            SystemScriptClipboard(writer: OwnCopyWriter(pasteboard: pasteboard), limit: limit)
        }

        deinit { pasteboard.releaseGlobally() }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    private struct FixedSource: SourceAppProviding {
        func sources(from start: Date, to end: Date) -> [CopyContext] {
            [CopyContext(appBundleID: "com.example.editor", appName: "Editor")]
        }
    }

    /// Runs `body` on a background thread while the main thread is held up, and lets the main
    /// thread go afterwards.
    private func whileMainThreadIsBlocked<Value: Sendable>(
        _ body: @escaping @Sendable () -> Value
    ) async -> Value {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let blocked = DispatchSemaphore(value: 0)
                let release = DispatchSemaphore(value: 0)
                DispatchQueue.main.async {
                    blocked.signal()
                    release.wait()
                }
                blocked.wait()
                let value = body()
                release.signal()
                continuation.resume(returning: value)
            }
        }
    }

    @Test func workFromABackgroundThreadRunsOnTheMainThread() async {
        let results = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: [
                    Thread.isMainThread,
                    PasteboardLane.onMain { Thread.isMainThread },
                    PasteboardLane.onMain(limit: .seconds(60)) { Thread.isMainThread } ?? false,
                ])
            }
        }
        #expect(results == [false, true, true])
    }

    @MainActor @Test func workFromTheMainThreadRunsDirectly() {
        #expect(PasteboardLane.onMain { Thread.isMainThread })
        #expect(PasteboardLane.onMain { PasteboardLane.onMain { 1 } } == 1)
        // Never withdrawn, however short the limit.
        #expect(PasteboardLane.onMain(limit: .nanoseconds(0)) { 2 } == 2)
    }

    /// An alert opened from a main queue block or a task runs a loop of its own inside that block.
    /// The main queue stands still meanwhile, and copies must be captured all the same.
    @Test func workRunsWhileAMainQueueBlockRunsItsOwnLoop() async {
        let isDone = Flag()
        let isInTime = await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                DispatchQueue.global().async {
                    let value = PasteboardLane.onMain(limit: .seconds(20)) { true }
                    isDone.set()
                    continuation.resume(returning: value ?? false)
                }
                while !isDone.isSet {
                    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
                }
            }
        }
        #expect(isInTime)
    }

    /// With the main thread held up, no access may get through; the pause only has to be long
    /// enough to catch one that does.
    @Test func everyPasteboardAccessWaitsForTheMainThread() async {
        let board = Board()
        await board.copy("before")
        let accesses: [@Sendable () -> Void] = [
            { _ = board.reader.changeCount },
            { _ = board.reader.snapshot() },
            { _ = board.scriptClipboard().write("after") },
        ]
        let finished = DispatchGroup()
        let flags = accesses.map { _ in Flag() }
        let early = await whileMainThreadIsBlocked {
            for (access, flag) in zip(accesses, flags) {
                finished.enter()
                Thread.detachNewThread {
                    access()
                    flag.set()
                    finished.leave()
                }
            }
            Thread.sleep(forTimeInterval: 0.2)
            return flags.map(\.isSet)
        }
        #expect(early == [false, false, false])
        await withCheckedContinuation { continuation in
            finished.notify(queue: .global()) { continuation.resume() }
        }
        #expect(await board.text == "after")
    }

    @Test func aWriteOverTheLimitIsWithdrawnForGood() async {
        let board = Board()
        await board.copy("before")
        let changeCount = board.reader.changeCount
        let isWritten = await whileMainThreadIsBlocked {
            board.scriptClipboard(limit: .milliseconds(20)).write("too late")
        }
        #expect(!isWritten)
        // Queued behind the withdrawn write, so that one has had its turn when this returns.
        #expect(board.reader.changeCount == changeCount)
        #expect(await board.text == "before")
    }

    /// Work that has begun cannot be taken back, so its result counts even past the limit.
    @Test func workThatHasBegunIsWaitedFor() async {
        let value = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                var value: Int?
                // Repeated because a busy main thread may not even begin within the limit.
                while value == nil {
                    value = PasteboardLane.onMain(limit: .milliseconds(50)) {
                        Thread.sleep(forTimeInterval: 0.15)
                        return 1
                    }
                }
                continuation.resume(returning: value)
            }
        }
        #expect(value == 1)
    }

    @MainActor private static func copyAndBackUp(on board: Board, rounds: Int) async {
        let writer = OwnCopyWriter(pasteboard: board.pasteboard)
        for round in 0..<rounds {
            writer.copy("main \(round)")
            _ = writer.backup()
            await Task.yield()
        }
    }

    /// AppKit's type cache can break, and end the process, when two threads use one pasteboard.
    @Test func simultaneousAccessFromManyPlacesIsSafe() async {
        let board = Board()
        await board.copy("start")
        let rounds = 200
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    for _ in 0..<rounds {
                        _ = board.reader.changeCount
                        _ = board.reader.snapshot()
                    }
                }
            }
            group.addTask {
                for round in 0..<rounds {
                    #expect(board.scriptClipboard().write("script \(round)"))
                }
            }
            group.addTask { await Self.copyAndBackUp(on: board, rounds: rounds) }
        }
        await board.copy("end")
        #expect(board.reader.snapshot()?.text == "end")
    }

    @Test func everyCopyIsRecordedExactlyOnceNextToOtherReaders() async throws {
        let temp = try TemporaryDatabase()
        let database = try temp.open()
        let board = Board()
        await board.copy("present at start")
        let poller = ClipboardPoller(
            pasteboard: board.reader, source: FixedSource(),
            pipeline: CapturePipeline(store: ContentStore(database: database)))
        let isDone = Flag()
        let otherReader = Task.detached {
            while !isDone.isSet {
                _ = board.reader.snapshot()
                await Task.yield()
            }
        }
        #expect(poller.poll() == nil)
        for number in 0..<20 {
            await board.copy("copy number \(number)")
            if case .recorded(let recorded) = poller.poll() {
                #expect(recorded.isNewContent)
            } else {
                Issue.record("copy \(number) was not recorded")
            }
            #expect(poller.poll() == nil)
        }
        #expect(board.scriptClipboard().write("copy by a script"))
        #expect(poller.poll() == .skipped(.ownCopy))
        isDone.set()
        await otherReader.value
    }
}
