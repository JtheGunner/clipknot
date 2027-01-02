import AppKit
import Foundation
import Testing

@testable import ClipKnotCore

/// Safe paste together with the real pasteboard, the clipboard history, the Keychain and the
/// settings. Pasteboard, Keychain item and database are of the test's own.
@MainActor
@Suite(.timeLimit(SafePasteTests.timeLimit)) struct SafePasteSystemTests {
    private struct EditorSource: SourceAppProviding {
        func sources(from start: Date, to end: Date) -> [CopyContext] {
            [CopyContext(appBundleID: "com.example.editor")]
        }
    }

    private final class Parked: SecretSink, @unchecked Sendable {
        private let lock = NSLock()
        private var received: [String] = []
        var texts: [String] { lock.withLock { received } }
        func handle(secret text: String, context: CopyContext, copiedAt: Date) {
            lock.withLock { received.append(text) }
        }
    }

    // MARK: - Pasteboard

    @Test func theSystemPasteboardKeepsEveryFlavourAndItem() throws {
        let test = TestBoard()
        let clip = SafePasteClip(items: [
            SafePasteClip.item([
                ("public.html", "<b>one</b>"), ("public.utf8-plain-text", "one"),
                ("com.example.custom", "x\u{0}y"),
            ]),
            SafePasteClip.item([("public.file-url", "file:///tmp/a%20b.txt")]),
        ])
        let count = test.board.write(clip)
        #expect(test.board.changeCount == count)
        #expect(test.contents.items.count == 2)
        for (item, expected) in zip(test.contents.items, clip.items) {
            for flavour in expected.flavours {
                #expect(item.flavours.contains(flavour), "\(flavour.type)")
            }
        }
        test.pasteboard.clearContents()
        #expect(test.board.read(at: count) == .changed)
    }

    /// Universal Clipboard would carry a password or restored values to other devices.
    @Test func onlyAConcealedClipIsKeptOnThisMac() {
        let concealed = SafePasteClip.rich([
            ("public.utf8-plain-text", "rosebud"), ("org.nspasteboard.ConcealedType", ""),
        ])
        #expect(SystemSafePasteBoard.options(for: concealed) == .currentHostOnly)
        #expect(SystemSafePasteBoard.options(for: SafePasteClip(text: "hello")) == [])
    }

    @Test func appKitReadsThePlaceholders() {
        let test = TestBoard()
        test.pasteboard.clearContents()
        test.pasteboard.setString("token: " + SafePasteFixture.token, forType: .string)
        let clipboard = SafePasteClipboard(board: test.board, forms: TestBoard.forms, now: { 0 })
        clipboard.update(for: .aiChat, isPaste: true)
        let text = test.pasteboard.string(forType: .string)
        #expect(text?.hasPrefix("token: CK_GITHUB_TOKEN_1_") == true)
        clipboard.returnOriginal()
        #expect(test.pasteboard.string(forType: .string) == "token: " + SafePasteFixture.token)
    }

    /// The checks of the history for HTML and RTF, as the app uses them.
    @Test func formattedTextFromAppKitIsChecked() throws {
        let test = TestBoard()
        let rich = NSMutableAttributedString(string: "see " + SafePasteFixture.token)
        rich.addAttribute(
            .font, value: NSFont.boldSystemFont(ofSize: 12), range: NSRange(location: 4, length: 9))
        test.pasteboard.clearContents()
        test.pasteboard.writeObjects([rich])
        #expect(test.types.contains("public.rtf"))
        let clipboard = SafePasteClipboard(board: test.board, forms: TestBoard.forms, now: { 0 })
        clipboard.update(for: .aiChat, isPaste: true)
        #expect(!test.types.contains("public.rtf"))
        #expect(test.text?.contains("CK_GITHUB_TOKEN_1_") == true)
        clipboard.returnOriginal()
        let back = test.pasteboard.readObjects(forClasses: [NSAttributedString.self])
        #expect((back?.first as? NSAttributedString)?.string == rich.string)
    }

    // MARK: - History

    private func count(_ table: String, _ database: Database) throws -> Int64 {
        try database.read {
            try $0.query("SELECT count(*) FROM \(table)") { $0.int(0) }.first ?? 0
        }
    }

    @Test func theHistoryGetsTheCopyAndNoneOfTheSwaps() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let parked = Parked()
        let test = TestBoard()
        let system = SystemPasteboard(pasteboard: test.pasteboard)
        let poller = ClipboardPoller(
            pasteboard: system, source: EditorSource(),
            pipeline: CapturePipeline(store: ContentStore(database: database), secretSink: parked),
            onError: { _ in Issue.record("capture failed") })
        let clock = ManualClock()
        let clipboard = SafePasteClipboard(
            board: test.board, forms: TestBoard.forms, now: { clock.time },
            willReplace: {
                guard let snapshot = system.snapshot() else { return }
                poller.record(ahead: snapshot)
            })

        clipboard.update(for: .aiChat)
        test.copy("token: " + SafePasteFixture.token)
        // Replaced before the history looked, which is what a fast paste does.
        clipboard.update(for: .aiChat, source: .other, isPaste: true)
        #expect(parked.texts == ["token: " + SafePasteFixture.token])
        _ = poller.poll()
        let sent = try #require(test.text)

        // An answer goes into the history with its placeholders, and only once.
        let placeholder = sent.replacingOccurrences(of: "token: ", with: "")
        let answer = "Use \(placeholder) here"
        test.copy(answer)
        clipboard.update(for: .aiChat)
        _ = poller.poll()
        clock.advance(2)
        clipboard.update(for: .other)
        clock.advance(2)
        clipboard.update(for: .other)
        #expect(test.text == "Use \(SafePasteFixture.token) here")
        _ = poller.poll()
        clipboard.update(for: .aiChat, isPaste: true)
        _ = poller.poll()
        #expect(parked.texts.count == 1)
        #expect(try count("copy_events", database) == 1)
        let texts = try database.read { try $0.query("SELECT text FROM contents") { $0.text(0) } }
        #expect(texts == [answer])

        // Behind a name like "token:" the detector takes most placeholders for a secret, depending
        // on their random ending. The answer is parked then, otherwise it goes into the history:
        // once, and as it was copied. Its values never are in either.
        test.copy("Sure: " + sent)
        clipboard.update(for: .aiChat)
        _ = poller.poll()
        clock.advance(2)
        clipboard.update(for: .other)
        #expect(test.text == "Sure: token: " + SafePasteFixture.token)
        _ = poller.poll()
        let stored = try database.read { try $0.query("SELECT text FROM contents") { $0.text(0) } }
        #expect(parked.texts.first == "token: " + SafePasteFixture.token)
        #expect(
            (parked.texts.dropFirst() + stored).sorted() == [answer, "Sure: " + sent].sorted())
        #expect(try count("copy_events", database) == Int64(stored.count))
    }

    @Test func aCopyReadAheadIsNotRecordedTwice() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let test = TestBoard()
        let system = SystemPasteboard(pasteboard: test.pasteboard)
        let poller = ClipboardPoller(
            pasteboard: system, source: EditorSource(),
            pipeline: CapturePipeline(store: ContentStore(database: database)))
        test.copy("hello")
        let snapshot = try #require(system.snapshot())
        #expect(poller.record(ahead: snapshot) != nil)
        #expect(poller.record(ahead: snapshot) == nil)
        #expect(poller.poll() == nil)
        #expect(try count("copy_events", database) == 1)
    }

    // MARK: - Keychain and settings

    @Test func theVaultSurvivesInTheKeychainAndLeavesNothingBehind() throws {
        let service = "li.wuermli.clipknot.test.\(UUID().uuidString)"
        let store = KeychainSafePasteVaultStore(service: service)
        defer { try? store.save(SafePasteVault()) }
        #expect(try store.load() == nil)
        var vault = SafePasteVault()
        _ = SafePasteEngine().protect(SafePasteFixture.config, vault: &vault)
        try store.save(vault)
        #expect(try KeychainSafePasteVaultStore(service: service).load() == vault)
        _ = SafePasteEngine().protect("token: " + SafePasteFixture.token, vault: &vault)
        try store.save(vault)
        #expect(try store.load()?.entries.count == 2)
        try store.save(SafePasteVault())
        #expect(try store.load() == nil)
    }

    @Test func theSwitchIsSavedAndOffInDoubt() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let settings = SettingsStore(database: try temp.open())
        let control = try SafePasteControl(settings: settings)
        #expect(!control.isEnabled)
        try control.setEnabled(true)
        #expect(try SafePasteControl(settings: settings).isEnabled)
        try settings.set("maybe", for: "safePaste.enabled")
        var reported = 0
        let fallback = SafePasteControl.loadOrDisabled(settings: settings) { _ in reported += 1 }
        #expect(reported == 1)
        #expect(!fallback.isEnabled)
        try fallback.setEnabled(true)
        #expect(try SafePasteControl(settings: settings).isEnabled)
    }

    // MARK: - The system calls

    @Test func theProcessesOfThisMacCanBeListed() {
        let own = TerminalPrograms.snapshot().first { $0.id == getpid() }
        #expect(own != nil)
        #expect(own?.parent == getppid())
        #expect(TerminalPrograms.commandLine(of: getpid())?.isEmpty == false)
    }
}

@MainActor
private final class PastingSystem: PasteSystem {
    var isAccessibilityGranted = true
    var activationSucceeds = true
    /// What the target finds at the moment of the paste.
    var pasted: [String?] = []
    var onActivate: () -> Void = {}
    let read: () -> String?

    init(read: @escaping () -> String?) { self.read = read }

    func activate(_ target: PasteTarget) async -> Bool {
        onActivate()
        return activationSucceeds
    }
    func sendPaste() { pasted.append(read()) }
}

/// Safe paste that says no right before Command+V.
private final class RefusingProtection: PasteProtecting {
    private let runner: SafePasteRunner

    init(_ runner: SafePasteRunner) { self.runner = runner }

    var isActive: Bool { runner.isActive }
    func setAside() async -> SafePasteClipboard.SetAside? { await runner.setAside() }
    func place(
        _ content: SafePasteClip, for target: PasteTarget,
        setAside: SafePasteClipboard.SetAside?
    ) async -> Int? {
        await runner.place(content, for: target, setAside: setAside)
    }
    func keepPlaced(_ id: Int) async { await runner.keepPlaced(id) }
    func confirmPaste() async -> Bool { false }
    func putBack(_ setAside: SafePasteClipboard.SetAside, after id: Int) async {
        await runner.putBack(setAside, after: id)
    }
}

/// ClipKnot's own pastes with safe paste switched on.
@MainActor
@Suite(.timeLimit(SafePasteTests.timeLimit)) struct SafePasteCoordinatorTests {
    private let rig = RunnerRig()
    private let system: PastingSystem
    private let coordinator: PasteCoordinator
    private let chat = PasteTarget(processID: 2, bundleID: "com.openai.chat")
    private let finder = PasteTarget(processID: 3, bundleID: "com.apple.finder")
    private let secret = "token: " + SafePasteFixture.token

    init() {
        let test = rig.test
        system = PastingSystem(read: { test.text })
        coordinator = PasteCoordinator(
            writer: OwnCopyWriter(pasteboard: test.pasteboard), system: system, sleep: { _ in })
        coordinator.protection = rig.runner
        rig.start()
    }

    @Test func aPasteIntoAChatGivesPlaceholdersAndTheClipComesBackSafe() async {
        rig.front.showChat()
        rig.test.copy(SafePasteFixture.config)
        let outcome = await coordinator.paste(secret, into: chat, restorePrevious: true)
        #expect(outcome == .pasted)
        #expect(system.pasted.count == 1)
        #expect(system.pasted.first??.hasPrefix("token: CK_GITHUB_TOKEN_1_") == true)
        #expect(!rig.test.holds(SafePasteFixture.password))
        rig.front.showOther()
        #expect(await rig.paste() == .ready)
        #expect(rig.test.text == SafePasteFixture.config)
    }

    @Test func aPasteElsewhereGivesTheContentAndTheClipComesBack() async {
        rig.front.showOther()
        rig.test.copy(SafePasteFixture.config)
        #expect(await coordinator.paste(secret, into: finder, restorePrevious: true) == .pasted)
        #expect(system.pasted == [secret])
        #expect(rig.test.text == SafePasteFixture.config)
    }

    @Test func anotherTargetInFrontIsNoticedRightBeforeThePaste() async {
        rig.front.showOther()
        system.onActivate = { [rig] in rig.front.showChat() }
        #expect(await coordinator.paste(secret, into: finder, restorePrevious: false) == .pasted)
        #expect(system.pasted.first??.contains(SafePasteFixture.token) == false)
    }

    @Test func withoutTheFocusTheContentIsOnlyCopied() async {
        rig.front.showOther()
        rig.test.copy(SafePasteFixture.config)
        system.activationSucceeds = false
        let outcome = await coordinator.paste(secret, into: finder, restorePrevious: true)
        #expect(outcome == .copiedOnly(.focusNotReturned))
        #expect(system.pasted.isEmpty)
        #expect(rig.test.text == secret)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(SafePasteFixture.token))
    }

    /// The typed abbreviation is deleted only once the paste is certain.
    @Test func aReplacementThatMayNotBePastedLeavesTheTypedText() async {
        rig.front.showOther()
        rig.test.copy("before")
        let refusing = RefusingProtection(rig.runner)
        coordinator.protection = refusing
        defer { withExtendedLifetime(refusing) {} }
        var deleted = false
        let replaced = await coordinator.replace(with: secret, into: finder) {
            deleted = true
            return true
        }
        #expect(!replaced && !deleted)
        #expect(system.pasted.isEmpty)
        #expect(rig.test.text == "before")
    }

    @Test func aRefusedDeletionBringsTheClipBack() async {
        rig.front.showOther()
        rig.test.copy("before")
        #expect(await coordinator.replace(with: secret, into: finder) { false } == false)
        #expect(system.pasted.isEmpty)
        #expect(rig.test.text == "before")
    }

    @Test func switchedOffEverythingIsAsBefore() async {
        rig.runner.stop()
        rig.front.showChat()
        rig.test.copy("before")
        #expect(await coordinator.paste(secret, into: chat, restorePrevious: true) == .pasted)
        #expect(system.pasted == [secret])
        #expect(rig.test.text == "before")
    }
}
