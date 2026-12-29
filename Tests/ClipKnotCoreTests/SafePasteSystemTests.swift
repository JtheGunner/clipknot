import AppKit
import Foundation
import Testing

@testable import ClipKnotCore

/// Safe paste together with the real pasteboard, the clipboard history, the Keychain and the
/// settings. Pasteboard, Keychain item and database are of the test's own.
@Suite struct SafePasteSystemTests {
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

    @Test func appKitReadsThePlaceholders() {
        let test = TestBoard()
        test.pasteboard.clearContents()
        test.pasteboard.setString("token: " + Fixture.token, forType: .string)
        let clipboard = SafePasteClipboard(board: test.board, forms: TestBoard.forms, now: { 0 })
        clipboard.update(for: .aiChat, isPaste: true)
        let text = test.pasteboard.string(forType: .string)
        #expect(text?.hasPrefix("token: CK_GITHUB_TOKEN_1_") == true)
        clipboard.returnOriginal()
        #expect(test.pasteboard.string(forType: .string) == "token: " + Fixture.token)
    }

    /// The checks of the history for HTML and RTF, as the app uses them.
    @Test func formattedTextFromAppKitIsChecked() throws {
        let test = TestBoard()
        let rich = NSMutableAttributedString(string: "see " + Fixture.token)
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
        test.copy("token: " + Fixture.token)
        // Replaced before the history looked, which is what a fast paste does.
        clipboard.update(for: .aiChat, source: .other, isPaste: true)
        #expect(parked.texts == ["token: " + Fixture.token])
        _ = poller.poll()
        let sent = try #require(test.text)

        // An answer goes into the history with its placeholders, and only once.
        test.copy("Sure: " + sent)
        clipboard.update(for: .aiChat)
        _ = poller.poll()
        clock.advance(2)
        clipboard.update(for: .other)
        clock.advance(2)
        clipboard.update(for: .other)
        #expect(test.text == "Sure: token: " + Fixture.token)
        _ = poller.poll()
        clipboard.update(for: .aiChat, isPaste: true)
        _ = poller.poll()
        #expect(parked.texts.count == 1)
        #expect(try count("copy_events", database) == 1)
        let texts = try database.read { try $0.query("SELECT text FROM contents") { $0.text(0) } }
        #expect(texts == ["Sure: " + sent])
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
        _ = SafePasteEngine().protect(Fixture.config, vault: &vault)
        try store.save(vault)
        #expect(try KeychainSafePasteVaultStore(service: service).load() == vault)
        _ = SafePasteEngine().protect("token: " + Fixture.token, vault: &vault)
        try store.save(vault)
        #expect(try store.load()?.entries.count == 2)
        try store.save(SafePasteVault())
        #expect(try store.load() == nil)
    }

    @Test func theChoicesAreSaved() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let settings = SettingsStore(database: try temp.open())
        let control = try SafePasteControl(settings: settings)
        #expect(control.isSwitchedOn == nil)
        #expect(control.choices == .init())
        try control.setEnabled(true)
        try control.setTerminals(.withAITool)
        try control.setProtectsEditors(false)
        let again = try SafePasteControl(settings: settings)
        #expect(again.isSwitchedOn == true)
        #expect(again.choices == .init(terminals: .withAITool, protectsEditors: false))
        try settings.set("maybe", for: "safePaste.enabled")
        var reported = 0
        let fallback = SafePasteControl.loadOrDefault(settings: settings) { _ in reported += 1 }
        #expect(reported == 1)
        #expect(fallback.isSwitchedOn == true, "in doubt it stays on")
        #expect(fallback.choices == .init())
    }

    @Test func theNewShortcutGivesWayToASavedOne() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let settings = SettingsStore(database: try temp.open())
        let store = ShortcutStore(settings: settings)
        #expect(try store.load().shortcut(for: .pasteOriginal).display == "⌃⌥O")
        // Saved before there was a shortcut for the original.
        let json = #"{"newNote":{"keyCode":31,"modifiers":6144}}"#
        try settings.set(json, for: ShortcutStore.key)
        let loaded = try store.load()
        #expect(loaded.shortcut(for: .newNote).display == "⌃⌥O")
        #expect(loaded.shortcut(for: .pasteOriginal).display == "⌃⌥⇧O")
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

/// ClipKnot's own pastes with safe paste switched on.
@MainActor
@Suite struct SafePasteCoordinatorTests {
    private let rig = RunnerRig()
    private let system: PastingSystem
    private let coordinator: PasteCoordinator
    private let chat = PasteTarget(processID: 2, bundleID: "com.openai.chat")
    private let finder = PasteTarget(processID: 3, bundleID: "com.apple.finder")
    private let secret = "token: " + Fixture.token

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
        rig.test.copy(Fixture.config)
        let outcome = await coordinator.paste(secret, into: chat, restorePrevious: true)
        #expect(outcome == .pasted)
        #expect(system.pasted.count == 1)
        #expect(system.pasted.first??.hasPrefix("token: CK_GITHUB_TOKEN_1_") == true)
        #expect(!rig.test.holds(Fixture.password))
        rig.front.showOther()
        #expect(await rig.paste() == .ready)
        #expect(rig.test.text == Fixture.config)
    }

    @Test func aPasteElsewhereGivesTheContentAndTheClipComesBack() async {
        rig.front.showOther()
        rig.test.copy(Fixture.config)
        #expect(await coordinator.paste(secret, into: finder, restorePrevious: true) == .pasted)
        #expect(system.pasted == [secret])
        #expect(rig.test.text == Fixture.config)
    }

    @Test func anotherTargetInFrontIsNoticedRightBeforeThePaste() async {
        rig.front.showOther()
        system.onActivate = { [rig] in rig.front.showChat() }
        #expect(await coordinator.paste(secret, into: finder, restorePrevious: false) == .pasted)
        #expect(system.pasted.first??.contains(Fixture.token) == false)
    }

    @Test func withoutTheFocusTheContentIsOnlyCopied() async {
        rig.front.showOther()
        rig.test.copy(Fixture.config)
        system.activationSucceeds = false
        let outcome = await coordinator.paste(secret, into: finder, restorePrevious: true)
        #expect(outcome == .copiedOnly(.focusNotReturned))
        #expect(system.pasted.isEmpty)
        #expect(rig.test.text == secret)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(Fixture.token))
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
