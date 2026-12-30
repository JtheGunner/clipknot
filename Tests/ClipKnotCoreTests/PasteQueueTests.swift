import AppKit
import Foundation
import Testing

@testable import ClipKnotCore

@MainActor
private final class RecordingPasteSystem: PasteSystem {
    var isAccessibilityGranted = true
    private(set) var pastes = 0
    /// Runs while the focus is being returned, to change the queue in the middle of a paste.
    var onActivate: (() -> Void)?

    func activate(_ target: PasteTarget) async -> Bool {
        onActivate?()
        // Lets work started by onActivate run while this paste is still in progress.
        await Task.yield()
        return true
    }

    func sendPaste() { pastes += 1 }
}

private final class TextLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var texts: [String] { lock.withLock { values } }
    func add(_ text: String) { lock.withLock { values.append(text) } }
}

private final class SteppingPasteboard: PasteboardReading, @unchecked Sendable {
    private let lock = NSLock()
    private var current = PasteboardSnapshot(changeCount: 0)

    var changeCount: Int { lock.withLock { current.changeCount } }
    func snapshot() -> PasteboardSnapshot? { lock.withLock { current } }
    func put(_ text: String) {
        lock.withLock {
            current = PasteboardSnapshot(changeCount: current.changeCount + 1, text: text)
        }
    }
}

private struct EditorSource: SourceAppProviding {
    func sources(from start: Date, to end: Date) -> [CopyContext] {
        [CopyContext(appBundleID: "com.example.editor")]
    }
}

@Suite struct PasteQueueTests {
    private func queue(_ texts: String...) -> PasteQueue {
        let queue = PasteQueue()
        for text in texts { queue.append(text) }
        return queue
    }

    private func texts(of queue: PasteQueue) -> [String] { queue.entries.map(\.text) }

    // MARK: - Order and sequence mode

    @Test func entriesKeepTheOrderTheyWereAddedIn() {
        let queue = queue("first", "second", "third")
        #expect(texts(of: queue) == ["first", "second", "third"])
        #expect(queue.next?.text == "first")
    }

    @Test func copiesAreOnlyAppendedInSequenceMode() {
        let queue = PasteQueue()
        #expect(!queue.appendCopy("ignored"))
        queue.setSequenceMode(true)
        #expect(queue.appendCopy("kept"))
        queue.setSequenceMode(false)
        #expect(!queue.appendCopy("ignored again"))
        #expect(texts(of: queue) == ["kept"])
    }

    @Test func turningSequenceModeOffKeepsTheQueue() {
        let queue = queue("a", "b")
        queue.setSequenceMode(true)
        queue.setSequenceMode(false)
        #expect(queue.count == 2)
    }

    @Test func theSameTextCanBeQueuedTwice() {
        let queue = queue("same", "same")
        #expect(queue.count == 2)
    }

    @Test func aFullQueueRefusesMoreEntries() {
        let queue = PasteQueue()
        for index in 0..<PasteQueue.maximumEntries { #expect(queue.append("entry \(index)")) }
        #expect(!queue.append("one too many"))
        queue.setSequenceMode(true)
        #expect(!queue.appendCopy("one too many"))
        #expect(queue.count == PasteQueue.maximumEntries)
    }

    // MARK: - Reordering

    @Test func anEntryMovesTowardsTheFrontAndTheBack() {
        let queue = queue("a", "b", "c")
        #expect(queue.move(at: 2, by: -1) == 1)
        #expect(texts(of: queue) == ["a", "c", "b"])
        #expect(queue.move(at: 0, by: 1) == 1)
        #expect(texts(of: queue) == ["c", "a", "b"])
    }

    @Test func aMoveStopsAtBothEnds() {
        let queue = queue("a", "b", "c")
        #expect(queue.move(at: 0, by: -1) == 0)
        #expect(queue.move(at: 2, by: 1) == 2)
        #expect(texts(of: queue) == ["a", "b", "c"])
    }

    @Test func movingAnEntryThatDoesNotExistChangesNothing() {
        let queue = queue("a")
        #expect(queue.move(at: 3, by: -1) == nil)
        #expect(queue.move(at: -1, by: 1) == nil)
        #expect(texts(of: queue) == ["a"])
    }

    @Test func anEntryCanBeRemovedAndAnUnknownIndexIsIgnored() {
        let queue = queue("a", "b", "c")
        queue.remove(at: 1)
        queue.remove(at: 7)
        #expect(texts(of: queue) == ["a", "c"])
    }

    /// The palette has no selection (-1) when a copy arrives while it is open on an empty queue.
    @Test func removingWithoutASelectionReportsThatNothingWasRemoved() {
        let queue = PasteQueue()
        queue.setSequenceMode(true)
        queue.appendCopy("copied while open")

        #expect(!queue.remove(at: -1))
        #expect(texts(of: queue) == ["copied while open"])
        #expect(queue.remove(at: 0))
        #expect(queue.count == 0)
    }

    @Test func theQueueShowsAsPaletteRowsInPasteOrder() throws {
        let queue = queue("one", "two")
        let rows = try PasteQueueSource(queue: queue).rows(for: "ignored query", now: Date())
        #expect(rows.map(\.text) == ["one", "two"])
        #expect(rows.map(\.contentID) == [0, 1])
        #expect(rows[0].subtitle.contains("next"))
    }

    // MARK: - Abort

    @Test func clearingEmptiesTheQueueAndKeepsTheMode() {
        let queue = queue("a", "b")
        queue.setSequenceMode(true)
        queue.clear()
        #expect(queue.count == 0)
        #expect(queue.next == nil)
        #expect(queue.isSequenceMode)
    }

    @Test func completingAnEntryThatIsGoneChangesNothing() throws {
        let queue = queue("a", "b")
        let first = try #require(queue.next)
        queue.clear()
        queue.append("new")
        queue.complete(first)
        #expect(texts(of: queue) == ["new"])
    }

    // MARK: - Shortcuts

    @Test func commandReturnAddsOnlyOutsideTheQueueView() {
        let add = PaletteQueueShortcut.decision(
            keyCode: 36, modifiers: .command, isRepeat: false, inQueueView: false)
        let repeated = PaletteQueueShortcut.decision(
            keyCode: 36, modifiers: .command, isRepeat: true, inQueueView: false)
        let inQueue = PaletteQueueShortcut.decision(
            keyCode: 36, modifiers: .command, isRepeat: false, inQueueView: true)
        let plain = PaletteQueueShortcut.decision(
            keyCode: 36, modifiers: [], isRepeat: false, inQueueView: false)
        #expect(add == .addToQueue)
        #expect(repeated == .consume)
        #expect(inQueue == .notShortcut)
        #expect(plain == .notShortcut)
    }

    @Test func optionArrowsMoveAndCommandDeleteRemoveInTheQueueView() {
        func decide(_ key: Int, _ modifiers: NSEvent.ModifierFlags, inQueue: Bool = true)
            -> PaletteQueueShortcut.Decision
        {
            PaletteQueueShortcut.decision(
                keyCode: key, modifiers: modifiers, isRepeat: false, inQueueView: inQueue)
        }
        #expect(decide(126, .option) == .moveUp)
        #expect(decide(125, .option) == .moveDown)
        #expect(decide(51, .command) == .removeFromQueue)
        #expect(decide(126, .option, inQueue: false) == .notShortcut)
        #expect(decide(51, .command, inQueue: false) == .notShortcut)
        #expect(decide(51, [.command, .shift]) == .notShortcut)
    }
}

@MainActor
@Suite struct QueuePasterTests {
    private let target = PasteTarget(processID: 42, bundleID: "com.example.editor")

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("li.wuermli.clipknot.test.\(UUID().uuidString)"))
    }

    private func paster(
        _ queue: PasteQueue, _ pasteboard: NSPasteboard, _ system: RecordingPasteSystem
    ) -> QueuePaster {
        QueuePaster(
            queue: queue,
            coordinator: PasteCoordinator(
                writer: OwnCopyWriter(pasteboard: pasteboard), system: system, sleep: { _ in }))
    }

    @Test func eachCallPastesTheNextEntryInOrderAndAdvances() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let queue = PasteQueue()
        for text in ["name", "street", "city"] { queue.append(text) }
        let paster = paster(queue, pasteboard, RecordingPasteSystem())

        var pasted: [String] = []
        var results: [QueuePasteResult] = []
        for _ in 0..<3 {
            results.append(await paster.pasteNext(into: target, restorePrevious: false))
            pasted.append(pasteboard.string(forType: .string) ?? "")
        }

        #expect(pasted == ["name", "street", "city"])
        #expect(
            results == [
                .handled(.pasted, remaining: 2), .handled(.pasted, remaining: 1),
                .handled(.pasted, remaining: 0),
            ])
    }

    @Test func atTheEndOfTheQueueNothingIsPastedAnymore() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let queue = PasteQueue()
        queue.append("only")
        let system = RecordingPasteSystem()
        let paster = paster(queue, pasteboard, system)

        _ = await paster.pasteNext(into: target, restorePrevious: false)
        let result = await paster.pasteNext(into: target, restorePrevious: false)

        #expect(result == .queueEmpty)
        #expect(system.pastes == 1)
        #expect(pasteboard.string(forType: .string) == "only")
    }

    @Test func aClearedQueueIsNotPastedFrom() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let queue = PasteQueue()
        queue.append("a")
        queue.append("b")
        let system = RecordingPasteSystem()
        queue.clear()

        let result = await paster(queue, pasteboard, system)
            .pasteNext(into: target, restorePrevious: false)

        #expect(result == .queueEmpty)
        #expect(system.pastes == 0)
    }

    @Test func clearingDuringAPasteLeavesAnEmptyQueue() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let queue = PasteQueue()
        queue.append("a")
        queue.append("b")
        let system = RecordingPasteSystem()
        system.onActivate = { queue.clear() }

        let result = await paster(queue, pasteboard, system)
            .pasteNext(into: target, restorePrevious: false)

        #expect(result == .handled(.pasted, remaining: 0))
        #expect(queue.count == 0)
    }

    @Test func anEntryThatWasOnlyCopiedStillAdvancesTheQueue() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let queue = PasteQueue()
        queue.append("a")
        queue.append("b")
        let system = RecordingPasteSystem()
        system.isAccessibilityGranted = false

        let result = await paster(queue, pasteboard, system)
            .pasteNext(into: target, restorePrevious: false)

        #expect(result == .handled(.copiedOnly(.accessibilityMissing), remaining: 1))
        #expect(pasteboard.string(forType: .string) == "a")
        #expect(queue.next?.text == "b")
    }

    @Test func aSecondPasteWhileOneIsRunningIsTurnedAway() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let queue = PasteQueue()
        queue.append("a")
        queue.append("b")
        let system = RecordingPasteSystem()
        let paster = paster(queue, pasteboard, system)
        var nested: QueuePasteResult?
        system.onActivate = {
            Task { @MainActor in
                nested = await paster.pasteNext(into: target, restorePrevious: false)
            }
        }

        _ = await paster.pasteNext(into: target, restorePrevious: false)

        #expect(nested == .busy)
        #expect(queue.count == 1)
    }
}

@Suite struct QueueCaptureTests {
    @Test func everyStoredCopyIsReportedAndSkippedOnesAreNot() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let log = TextLog()
        let pipeline = CapturePipeline(
            store: ContentStore(database: try temp.open()),
            onRecorded: { log.add($0) })
        let source = CopyContext(appBundleID: "com.example.editor")

        _ = try pipeline.process(
            PasteboardSnapshot(changeCount: 1, text: "  first value  "), source: source)
        _ = try pipeline.process(
            PasteboardSnapshot(
                changeCount: 2, types: ["org.nspasteboard.ConcealedType"], text: "hidden"),
            source: source)
        _ = try pipeline.process(PasteboardSnapshot(changeCount: 3, text: "x"), source: source)
        _ = try pipeline.process(
            PasteboardSnapshot(changeCount: 4, text: "second value"), source: source)

        #expect(log.texts == ["first value", "second value"])
    }

    @Test func aPausedCaptureReportsNothing() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let log = TextLog()
        let pipeline = CapturePipeline(
            store: ContentStore(database: try temp.open()),
            control: CaptureControl(paused: true), onRecorded: { log.add($0) })

        _ = try pipeline.process(
            PasteboardSnapshot(changeCount: 1, text: "while paused"),
            source: CopyContext(appBundleID: "com.example.editor"))

        #expect(log.texts.isEmpty)
    }

    /// The clipboard and the script interface share one pipeline and one queue, as in the app.
    private struct SharedPipelineFixture {
        let temp: TemporaryDatabase
        let queue = PasteQueue()
        let sink = RecordingSecretSink()
        let pipeline: CapturePipeline
        let handler: ScriptCommandHandler

        init() throws {
            temp = try TemporaryDatabase()
            let database = try temp.open()
            let queue = queue
            queue.setSequenceMode(true)
            pipeline = CapturePipeline(
                store: ContentStore(database: database), secretSink: sink,
                onRecorded: { queue.appendCopy($0) })
            handler = ScriptCommandHandler(
                database: database, search: SearchService(database: database), filters: { [] },
                pipeline: pipeline, clipboard: RecordingScriptClipboard())
        }

        /// Feeds a copy through the poller, the way the running app does.
        func copy(_ text: String) -> CaptureOutcome? {
            let pasteboard = SteppingPasteboard()
            let poller = ClipboardPoller(
                pasteboard: pasteboard, source: EditorSource(), pipeline: pipeline)
            pasteboard.put(text)
            return poller.poll()
        }
    }

    @Test func aScriptAddStaysOutOfTheQueueWhileClipboardCopiesAreAppended() throws {
        let fixture = try SharedPipelineFixture()
        defer { fixture.temp.remove() }

        _ = fixture.copy("copied first")
        let reply = fixture.handler.handle(.add(text: "added by a script"))
        _ = fixture.copy("copied second")

        guard case .added(_, isDuplicate: false) = reply else {
            Issue.record("Expected a new entry, got \(reply)")
            return
        }
        #expect(fixture.queue.entries.map(\.text) == ["copied first", "copied second"])
    }

    @Test func aTextAddedByAScriptIsQueuedOnceTheUserCopiesIt() throws {
        let fixture = try SharedPipelineFixture()
        defer { fixture.temp.remove() }

        _ = fixture.handler.handle(.add(text: "same text"))
        #expect(fixture.queue.entries.isEmpty)
        _ = fixture.copy("same text")
        _ = fixture.handler.handle(.add(text: "same text"))

        #expect(fixture.queue.entries.map(\.text) == ["same text"])
    }

    @Test func theShortcutsActionStaysOutOfTheQueue() async throws {
        let fixture = try SharedPipelineFixture()
        defer { fixture.temp.remove() }
        let actions = ScriptActions(readinessTimeout: 600)
        actions.connect(
            handler: fixture.handler, interfaceSwitch: ScriptInterfaceSwitch(isOn: true))

        let id = try await actions.add("added by a shortcut")

        #expect(try await actions.text(id: id, filter: nil) == "added by a shortcut")
        #expect(fixture.queue.entries.isEmpty)
    }

    @Test func aSecretIsParkedOnBothPathsAndNeverQueued() throws {
        let fixture = try SharedPipelineFixture()
        defer { fixture.temp.remove() }
        let copied = "sk-ant-api03-" + String(repeating: "aB3dE6gH9k", count: 8)
        let added = "sk-ant-api03-" + String(repeating: "kL4mN7pQ2r", count: 8)

        #expect(fixture.copy(copied) == .skipped(.secret))
        #expect(fixture.handler.handle(.add(text: added)) == .notStored(reason: "secret"))

        #expect(fixture.sink.texts == [copied, added])
        #expect(fixture.queue.entries.isEmpty)
    }
}
