import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct SafePasteKeyGateTests {
    /// The gate with everything around it under the control of the test.
    private final class Rig: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [@Sendable (SafePasteVerdict) -> Void] = []
        private var timeouts: [@Sendable () -> Void] = []
        private var postedEvents: [[String]] = []
        private var drops = 0
        private var silent = 0
        private(set) var gate: SafePasteKeyGate<String>!

        /// - Parameter immediate: the answer that comes at once.
        init(immediate: SafePasteVerdict? = nil) {
            gate = SafePasteKeyGate(
                limit: 0.02,
                prepare: { [unowned self] done in
                    lock.withLock { answers.append(done) }
                    if let immediate { done(immediate) }
                },
                post: { [unowned self] events in lock.withLock { postedEvents.append(events) } },
                onDropped: { [unowned self] in lock.withLock { drops += 1 } },
                onSilentDrop: { [unowned self] in lock.withLock { silent += 1 } },
                runLater: { [unowned self] _, body in lock.withLock { timeouts.append(body) } })
        }

        var prepared: Int { lock.withLock { answers.count } }
        var posted: [[String]] { lock.withLock { postedEvents } }
        var dropped: Int { lock.withLock { drops } }
        var silentDrops: Int { lock.withLock { silent } }
        func answer(_ verdict: SafePasteVerdict) { lock.withLock { answers.last }?(verdict) }
        func runOutOfPatience() { lock.withLock { timeouts.last }?() }
    }

    @Test func anyOtherKeyPassesUnseen() {
        let rig = Rig()
        #expect(rig.gate.handle("a", isPaste: false))
        #expect(rig.prepared == 0)
    }

    @Test func aPasteThatIsReadyInTimePasses() {
        let rig = Rig(immediate: .ready)
        #expect(rig.gate.handle("paste", isPaste: true))
        #expect(rig.posted.isEmpty)
    }

    @Test func aRefusedPasteDoesNotPass() {
        let rig = Rig(immediate: .refused)
        #expect(!rig.gate.handle("paste", isPaste: true))
        #expect(rig.dropped == 1)
        #expect(rig.gate.handle("a", isPaste: false))
    }

    @Test func aLatePasteIsHeldWithEverythingTypedAfterIt() {
        let rig = Rig()
        #expect(!rig.gate.handle("paste", isPaste: true), "a timeout never lets a paste through")
        #expect(!rig.gate.handle("a", isPaste: false))
        #expect(!rig.gate.handle("return", isPaste: false))
        #expect(rig.posted.isEmpty)
        rig.answer(.ready)
        #expect(rig.posted == [["paste", "a", "return"]])
        #expect(rig.gate.handle("b", isPaste: false))
        // Too late to matter.
        rig.runOutOfPatience()
        #expect(rig.posted.count == 1)
        #expect(rig.dropped == 0)
    }

    @Test(arguments: [true, false])
    func aLatePasteThatFailsIsDroppedButNotTheTyping(byTimeout: Bool) {
        let rig = Rig()
        #expect(!rig.gate.handle("paste", isPaste: true))
        #expect(!rig.gate.handle("a", isPaste: false))
        if byTimeout { rig.runOutOfPatience() } else { rig.answer(.refused) }
        #expect(rig.posted == [["a"]])
        #expect(rig.dropped == 1)
        // Who refused has said why; a timeout has nobody else to tell.
        #expect(rig.silentDrops == (byTimeout ? 1 : 0))
        rig.answer(.ready)
        #expect(rig.posted == [["a"]])
    }

    /// The pasteboard was prepared for one paste, into what was in front then. A second paste
    /// key typed meanwhile is never posted, and nothing typed after it.
    @Test(arguments: [
        (SafePasteVerdict.ready, ["paste", "a"]), (.refused, ["a"]),
    ])
    func aSecondPasteTypedMeanwhileIsDropped(verdict: SafePasteVerdict, posted: [String]) {
        let rig = Rig()
        #expect(!rig.gate.handle("paste", isPaste: true))
        #expect(!rig.gate.handle("a", isPaste: false))
        #expect(!rig.gate.handle("second paste", isPaste: true))
        #expect(!rig.gate.handle("return", isPaste: false))
        rig.answer(verdict)
        #expect(rig.posted == [posted])
        #expect(rig.prepared == 1)
        #expect(rig.silentDrops == 1)
        // The next one is looked at like any other.
        #expect(!rig.gate.handle("third paste", isPaste: true))
        #expect(rig.prepared == 2)
        rig.answer(.ready)
        #expect(rig.posted == [posted, ["third paste"]])
        #expect(rig.silentDrops == 1)
    }

    @Test func theKeysThatPaste() {
        func isPaste(
            _ keyCode: Int, _ characters: String, command: Bool = false, control: Bool = false,
            shift: Bool = false
        ) -> Bool {
            SafePasteKeys.isPaste(
                keyCode: keyCode, characters: characters, command: command, control: control,
                shift: shift)
        }
        #expect(isPaste(9, "v", command: true))
        #expect(isPaste(9, "V", command: true, shift: true))
        #expect(isPaste(9, "\u{16}", control: true))
        #expect(isPaste(47, "v", command: true), "Dvorak")
        #expect(isPaste(114, "\u{F746}", shift: true))
        #expect(!isPaste(114, "\u{F746}"))
        #expect(!isPaste(9, "v"))
        #expect(!isPaste(9, "V", shift: true))
        #expect(!isPaste(8, "c", command: true))
    }
}
