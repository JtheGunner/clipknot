import AppKit
import Testing

@testable import ClipKnotCore

@MainActor
private final class FakePasteSystem: PasteSystem {
    var isAccessibilityGranted = true
    var activationSucceeds = true
    private(set) var events: [String] = []
    /// Runs when the paste is posted, to look at the pasteboard at that moment.
    var onPaste: (() -> Void)?
    /// Runs while the activation is awaited, for what overlaps a paste.
    var whileActivating: (() async -> Void)?

    func activate(_ target: PasteTarget) async -> Bool {
        events.append("activate:\(target.processID)")
        await whileActivating?()
        return activationSucceeds
    }

    func sendPaste() {
        events.append("paste")
        onPaste?()
    }
}

@MainActor
@Suite struct PasteCoordinatorTests {
    private let target = PasteTarget(processID: 42, bundleID: "com.example.editor")

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("li.wuermli.clipknot.test.\(UUID().uuidString)"))
    }

    private func coordinator(
        _ pasteboard: NSPasteboard, _ system: FakePasteSystem
    ) -> PasteCoordinator {
        PasteCoordinator(
            writer: OwnCopyWriter(pasteboard: pasteboard), system: system, sleep: { _ in })
    }

    @Test func returnsTheFocusThenPastesTheTextCarryingTheOwnCopyMarker() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let system = FakePasteSystem()
        var textWhenPasting: String?
        var markedWhenPasting = false
        system.onPaste = {
            textWhenPasting = pasteboard.string(forType: .string)
            markedWhenPasting =
                pasteboard.types?.contains(.init(OwnCopyWriter.markerType)) == true
        }

        let outcome = await coordinator(pasteboard, system)
            .paste("hello", into: target, restorePrevious: false)

        #expect(outcome == .pasted)
        #expect(system.events == ["activate:42", "paste"])
        #expect(textWhenPasting == "hello")
        #expect(markedWhenPasting)
    }

    @Test func withoutAccessibilityTheTextIsOnlyCopied() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let system = FakePasteSystem()
        system.isAccessibilityGranted = false

        let outcome = await coordinator(pasteboard, system)
            .paste("hello", into: target, restorePrevious: true)

        #expect(outcome == .copiedOnly(.accessibilityMissing))
        #expect(system.events.isEmpty)
        #expect(pasteboard.string(forType: .string) == "hello")
    }

    @Test func withoutATargetTheTextIsOnlyCopied() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let system = FakePasteSystem()

        let outcome = await coordinator(pasteboard, system)
            .paste("hello", into: nil, restorePrevious: false)

        #expect(outcome == .copiedOnly(.noTargetApp))
        #expect(system.events.isEmpty)
        #expect(pasteboard.string(forType: .string) == "hello")
    }

    @Test func aTargetThatDoesNotComeToTheFrontGetsNoPaste() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let system = FakePasteSystem()
        system.activationSucceeds = false

        let outcome = await coordinator(pasteboard, system)
            .paste("hello", into: target, restorePrevious: false)

        #expect(outcome == .copiedOnly(.focusNotReturned))
        #expect(system.events == ["activate:42"])
        #expect(pasteboard.string(forType: .string) == "hello")
    }

    @Test func thePreviousContentIsPutBackWhenRequested() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.declareTypes([.string, .html], owner: nil)
        pasteboard.setString("before", forType: .string)
        pasteboard.setString("<b>before</b>", forType: .html)

        await coordinator(pasteboard, FakePasteSystem())
            .paste("hello", into: target, restorePrevious: true)

        #expect(pasteboard.string(forType: .string) == "before")
        #expect(pasteboard.string(forType: .html) == "<b>before</b>")
        #expect(pasteboard.types?.contains(.init(OwnCopyWriter.markerType)) == true)
    }

    @Test func thePreviousContentStaysGoneWhenNotRequested() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("before", forType: .string)

        await coordinator(pasteboard, FakePasteSystem())
            .paste("hello", into: target, restorePrevious: false)

        #expect(pasteboard.string(forType: .string) == "hello")
    }

    @Test func aCopyMadeAfterThePasteIsNotOverwrittenByTheRestore() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("before", forType: .string)
        let writer = OwnCopyWriter(pasteboard: pasteboard)
        let coordinator = PasteCoordinator(
            writer: writer, system: FakePasteSystem(),
            sleep: { _ in
                pasteboard.declareTypes([.string], owner: nil)
                pasteboard.setString("copied meanwhile", forType: .string)
            })

        await coordinator.paste("hello", into: target, restorePrevious: true)

        #expect(pasteboard.string(forType: .string) == "copied meanwhile")
    }

    @Test func anEmptyPasteboardIsEmptyAgainAfterTheRestore() async {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()

        await coordinator(pasteboard, FakePasteSystem())
            .paste("hello", into: target, restorePrevious: true)

        #expect(pasteboard.string(forType: .string) == nil)
    }
}

/// Two pastes on one pasteboard that overlap, as an expansion and the palette can.
@MainActor
@Suite struct OverlappingPasteTests {
    private let target = PasteTarget(processID: 42, bundleID: "com.example.editor")
    private let pasteboard: NSPasteboard
    private let first = FakePasteSystem()
    private let second = FakePasteSystem()

    init() {
        pasteboard = NSPasteboard(
            name: NSPasteboard.Name("li.wuermli.clipknot.test.\(UUID().uuidString)"))
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("before", forType: .string)
    }

    private func coordinator(_ system: FakePasteSystem) -> PasteCoordinator {
        PasteCoordinator(
            writer: OwnCopyWriter(pasteboard: pasteboard), system: system, sleep: { _ in })
    }

    private var clipboard: String? { pasteboard.string(forType: .string) }

    @Test func aPasteDuringAnotherPasteRestoresWhatTheUserHad() async {
        defer { pasteboard.releaseGlobally() }
        let other = coordinator(second)
        first.whileActivating = {
            await other.paste("two", into: target, restorePrevious: true)
        }

        await coordinator(first).paste("one", into: target, restorePrevious: true)

        #expect(clipboard == "before")
    }

    @Test func aPasteDuringAReplacementTakesOverTheClipboardAndStopsIt() async {
        defer { pasteboard.releaseGlobally() }
        let other = coordinator(second)
        first.whileActivating = {
            await other.paste("two", into: target, restorePrevious: true)
        }
        var askedToDelete = false

        let replaced = await coordinator(first).replace(with: "one", into: target) {
            askedToDelete = true
            return true
        }

        #expect(!replaced)
        #expect(!askedToDelete)
        #expect(first.events == ["activate:42"])
        #expect(clipboard == "before")
    }

    @Test func noReplacementStartsWhileAPasteIsUnderWay() async {
        defer { pasteboard.releaseGlobally() }
        let expansion = coordinator(second)
        var replaced: Bool?
        first.whileActivating = {
            replaced = await expansion.replace(with: "two", into: target) { true }
        }

        await coordinator(first).paste("one", into: target, restorePrevious: true)

        #expect(replaced == false)
        #expect(second.events.isEmpty)
        #expect(clipboard == "before")
    }

    @Test func aReplacementDeletesNothingAfterTheUserCopiedSomethingElse() async {
        defer { pasteboard.releaseGlobally() }
        first.whileActivating = {
            pasteboard.declareTypes([.string], owner: nil)
            pasteboard.setString("copied meanwhile", forType: .string)
        }
        var askedToDelete = false

        let replaced = await coordinator(first).replace(with: "one", into: target) {
            askedToDelete = true
            return true
        }

        #expect(!replaced)
        #expect(!askedToDelete)
        #expect(clipboard == "copied meanwhile")
    }

    @Test func aPasteWhileAReplacementAwaitsItsRestoreRestoresWhatTheUserHad() async {
        defer { pasteboard.releaseGlobally() }
        let other = coordinator(second)
        var waits = 0
        let expansion = PasteCoordinator(
            writer: OwnCopyWriter(pasteboard: pasteboard), system: first,
            sleep: { _ in
                // The first wait is the one for pending input, the second the restore delay.
                waits += 1
                guard waits == 2 else { return }
                await other.paste("two", into: target, restorePrevious: true)
            })

        let replaced = await expansion.replace(with: "one", into: target) { true }

        #expect(replaced)
        #expect(second.events == ["activate:42", "paste"])
        #expect(clipboard == "before")
    }

    /// A copy that stays on the clipboard is the user's content from then on.
    @Test func aPasteAfterACopyThatStayedRestoresThatCopy() async {
        defer { pasteboard.releaseGlobally() }
        let paster = coordinator(first)
        await paster.paste("stays", into: nil, restorePrevious: true)

        await paster.paste("one", into: target, restorePrevious: true)

        #expect(clipboard == "stays")
    }
}

/// An aborted replacement of a secret could not put it back, so it must never take it away.
@MainActor
@Suite struct AbortedReplacementTests {
    enum Abort: CaseIterable {
        case refused, activationFails, accessibilityMissing
    }

    enum Secret: CaseIterable {
        case markedConcealed, flaggedByTheDetector

        var text: String {
            switch self {
            case .markedConcealed: "hunter2"
            // The documented AWS example key, built from parts so no secret scanner trips on it.
            case .flaggedByTheDetector: "AKIA" + "IOSFODNN7EXAMPLE"
            }
        }

        func put(on pasteboard: NSPasteboard) {
            let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
            let marker = self == .markedConcealed ? [concealed] : []
            pasteboard.declareTypes([.string] + marker, owner: nil)
            pasteboard.setString(text, forType: .string)
        }
    }

    private let target = PasteTarget(processID: 42, bundleID: "com.example.editor")

    @Test(arguments: Abort.allCases, Secret.allCases)
    func anAbortedReplacementLeavesASecretOnThePasteboard(abort: Abort, secret: Secret) async {
        let pasteboard = NSPasteboard(
            name: NSPasteboard.Name("li.wuermli.clipknot.test.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        secret.put(on: pasteboard)
        let changeCount = pasteboard.changeCount
        let system = FakePasteSystem()
        system.activationSucceeds = abort != .activationFails
        system.isAccessibilityGranted = abort != .accessibilityMissing
        let coordinator = PasteCoordinator(
            writer: OwnCopyWriter(pasteboard: pasteboard), system: system, sleep: { _ in })

        let replaced = await coordinator.replace(with: "one", into: target) {
            abort != .refused
        }

        #expect(!replaced)
        #expect(!system.events.contains("paste"))
        #expect(pasteboard.string(forType: .string) == secret.text)
        #expect(pasteboard.changeCount == changeCount)
    }
}

@Suite struct PasteControlTests {
    @Test func restoringIsOffByDefaultAndSurvivesARestart() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let settings = SettingsStore(database: try temp.open())

        let first = try PasteControl(settings: settings)
        #expect(!first.restoresClipboard)
        try first.setRestoresClipboard(true)

        #expect(try PasteControl(settings: settings).restoresClipboard)
    }

    @Test func aCorruptSettingFallsBackToNotRestoring() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let settings = SettingsStore(database: try temp.open())
        try settings.set("maybe", for: "paste.restoreClipboard")
        var reported = false

        let control = PasteControl.loadOrDefault(
            settings: settings, onError: { _ in reported = true })

        #expect(!control.restoresClipboard)
        #expect(reported)
    }
}
