import Foundation
import Testing

@testable import ClipKnotCore

/// A runner with everything it told, and nothing that happens by itself.
final class RunnerRig: @unchecked Sendable {
    let test = TestBoard()
    let front = FakeFront()
    let store: any SafePasteVaultStore
    private(set) var runner: SafePasteRunner!
    private let lock = NSLock()
    private var gathered: (notices: [SafePasteNotice], errors: Int) = ([], 0)
    private var history: [String?] = []

    init(store: any SafePasteVaultStore = InMemorySafePasteVaultStore(), watches: Bool = false) {
        self.store = store
        runner = SafePasteRunner(
            board: test.board, forms: TestBoard.forms,
            reader: SafePasteTargetReader(source: front.source, classify: SafePasteTargetRule.init),
            store: store,
            hooks: .init(
                willReplace: { [weak self] in
                    guard let self else { return }
                    let text = test.text
                    lock.withLock { self.history.append(text) }
                },
                onNotice: { [weak self] notice in
                    guard let self else { return }
                    lock.withLock { self.gathered.notices.append(notice) }
                },
                onError: { [weak self] _ in
                    guard let self else { return }
                    lock.withLock { self.gathered.errors += 1 }
                }),
            watches: watches)
        runner.setAnnouncesSwaps(false)
    }

    var notices: [SafePasteNotice] { lock.withLock { gathered.notices } }
    var errors: Int { lock.withLock { gathered.errors } }
    var seenByHistory: [String?] { lock.withLock { history } }

    func start() {
        runner.start()
        runner.waitUntilIdle()
    }
    /// What the notification of an activation does.
    func look() {
        runner.applicationDidChange()
        runner.waitUntilIdle()
    }
    func paste() async -> SafePasteVerdict {
        await withCheckedContinuation { continuation in
            runner.preparePaste { continuation.resume(returning: $0) }
        }
    }
    func original() async -> Bool {
        await withCheckedContinuation { continuation in
            runner.prepareOriginal { continuation.resume(returning: $0) }
        }
    }
    func placeholders() async -> Bool {
        await withCheckedContinuation { continuation in
            runner.preparePlaceholders { continuation.resume(returning: $0) }
        }
    }
}

@Suite(.timeLimit(SafePasteTests.timeLimit)) struct SafePasteRunnerTests {
    private struct BrokenStore: SafePasteVaultStore {
        struct Failure: Error {}
        func load() throws -> SafePasteVault? { throw Failure() }
        func save(_ vault: SafePasteVault) throws { throw Failure() }
    }

    /// Between placing and putting back, ClipKnot quits or the switch moves.
    @Test func aPasswordPutBackAfterTheEndIsCleared() async {
        let rig = RunnerRig()
        rig.start()
        rig.front.showOther()
        rig.test.copy(
            .rich([("public.utf8-plain-text", "rosebud"), ("org.nspasteboard.ConcealedType", "")]))
        let target = PasteTarget(processID: 3, bundleID: "com.apple.finder")
        let previous = await rig.runner.setAside()
        let id = await rig.runner.place(
            SafePasteClip(text: "pasted"), for: target, setAside: previous)
        rig.runner.stop()
        guard let previous, let id else {
            Issue.record("nothing was placed")
            return
        }
        await rig.runner.putBack(previous, after: id)
        #expect(!rig.test.holds("rosebud"))
    }

    @Test func aClipThatCameBackAfterAPasteOfClipKnotIsNoNews() async {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy("token: " + SafePasteFixture.token)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        let count = rig.notices.count
        let target = PasteTarget(processID: 2, bundleID: "com.openai.chat")
        let previous = await rig.runner.setAside()
        let id = await rig.runner.place(
            SafePasteClip(text: "harmless"), for: target, setAside: previous)
        guard let previous, let id else {
            Issue.record("nothing was placed")
            return
        }
        await rig.runner.putBack(previous, after: id)
        #expect(await rig.paste() == .ready)
        #expect(rig.notices.count == count)
        rig.runner.stop()
    }

    @Test func aPasteIntoAChatIsSafeAndAnnounced() async {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy("token: " + SafePasteFixture.token)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(SafePasteFixture.token))
        #expect(rig.notices == [.replaced(1)])
        #expect(rig.seenByHistory == ["token: " + SafePasteFixture.token])
    }

    /// Nobody should wonder why a terminal got the real password: an answer gives it, other text
    /// does not.
    @Test func aRealValueInAnAnswerIsAnnounced() async throws {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy("token: " + SafePasteFixture.token)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        rig.test.copy("Run this: " + (try #require(rig.test.text)))
        rig.look()
        rig.front.showTerminal()
        #expect(await rig.paste() == .ready)
        #expect(rig.test.holds(SafePasteFixture.token))
        #expect(
            rig.notices == [.replaced(1), .answer(restored: 1, unresolved: 0, withheld: 0)])
    }

    /// Without the key tap the clipboard changes with the app in front. That is told once per
    /// answer, not with every change of the app.
    @Test func withoutTheKeyTapARealValueIsAnnouncedOnce() async throws {
        let rig = RunnerRig()
        rig.runner.setAnnouncesSwaps(true)
        rig.start()
        rig.test.copy("token: " + SafePasteFixture.token)
        rig.front.showChat()
        rig.look()
        rig.test.copy("Run this: " + (try #require(rig.test.text)))
        rig.look()
        for _ in 0..<3 {
            rig.front.showTerminal()
            rig.look()
            rig.front.showChat()
            rig.look()
        }
        #expect(
            rig.notices == [.replaced(1), .answer(restored: 1, unresolved: 0, withheld: 0)])
    }

    /// Changing the window back and forth is no news, and neither is a second paste.
    @Test func aClipIsAnnouncedOnce() async {
        for hasKeyTap in [true, false] {
            let rig = RunnerRig()
            rig.runner.setAnnouncesSwaps(!hasKeyTap)
            rig.start()
            for copies in 1...2 {
                rig.test.copy("token: " + SafePasteFixture.token)
                for _ in 0..<3 {
                    rig.front.showChat()
                    rig.look()
                    if hasKeyTap { #expect(await rig.paste() == .ready) }
                    rig.front.showOther()
                    rig.look()
                }
                #expect(rig.notices.count == copies)
            }
        }
    }

    @Test func aHarmlessPasteTellsNothing() async {
        let rig = RunnerRig()
        rig.start()
        rig.front.showChat()
        rig.test.copy("hello")
        #expect(await rig.paste() == .ready)
        #expect(await rig.paste() == .ready)
        #expect(rig.notices.isEmpty)
    }

    /// With the real time: the second paste waits until the chat had time to read.
    @Test func aPasteElsewhereWaitsForTheSlowReader() async {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        rig.front.showOther()
        let start = ProcessInfo.processInfo.systemUptime
        #expect(await rig.paste() == .ready)
        #expect(ProcessInfo.processInfo.systemUptime - start > 0.8)
        #expect(rig.test.text == SafePasteFixture.config)
    }

    /// On the main thread, as in the app: there `stop` serves the pasteboard while it waits, so
    /// other tests that keep the main thread busy cannot use up its time.
    @MainActor
    @Test func switchingOffAndQuittingReturnTheOriginal() {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        rig.look()
        #expect(!rig.test.holds(SafePasteFixture.password))
        rig.runner.stop()
        #expect(rig.test.text == SafePasteFixture.config)
        #expect(!rig.runner.isActive)
    }

    @Test func whileItIsOffNothingHappens() async {
        let rig = RunnerRig()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        rig.look()
        #expect(await rig.paste() == .ready)
        #expect(await rig.runner.setAside() == nil)
        #expect(rig.test.text == SafePasteFixture.config)
    }

    @MainActor
    @Test func theVaultOutlivesTheAppButNotTheSwitch() async throws {
        let store = InMemorySafePasteVaultStore()
        let first = RunnerRig(store: store)
        first.start()
        first.test.copy("token: " + SafePasteFixture.token)
        first.front.showChat()
        #expect(await first.paste() == .ready)
        let sent = try #require(first.test.text)
        first.runner.stop()

        let second = RunnerRig(store: store)
        second.front.showChat()
        second.start()
        second.test.copy("Here: " + sent)
        second.look()
        second.front.showOther()
        #expect(await second.paste() == .ready)
        #expect(second.test.text == "Here: token: " + SafePasteFixture.token)
        #expect(try store.load() != nil)
        second.runner.stop(forgets: true)
        #expect(second.test.text == "Here: " + sent)
        #expect(try store.load() == nil)
    }

    @Test func aBrokenKeychainIsReportedAndTheVaultStaysInMemory() async {
        let rig = RunnerRig(store: BrokenStore())
        rig.start()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(SafePasteFixture.password))
        #expect(rig.errors == 1)
    }

    @Test func theOriginalComesWhenAsked() async {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showTerminal()
        rig.look()
        #expect(!rig.test.holds(SafePasteFixture.password))
        #expect(await rig.original())
        #expect(rig.test.text == SafePasteFixture.config)
        // The next paste is an ordinary one again.
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(SafePasteFixture.password))
    }

    @Test func placeholdersComeWhenAsked() async {
        for isAllowed in [true, false] {
            let rig = RunnerRig()
            rig.front.set { $0.isAllowed = isAllowed }
            rig.start()
            rig.test.copy(SafePasteFixture.config)
            rig.front.showOther()
            rig.look()
            #expect(rig.test.text == SafePasteFixture.config)
            #expect(await rig.placeholders())
            #expect(!rig.test.holds(SafePasteFixture.password))
            #expect(rig.notices == [.replaced(1)])
            #expect(await rig.paste() == .ready)
            #expect(rig.test.text == SafePasteFixture.config)
        }
    }

    @Test func whileItIsOffNoPlaceholdersCome() async {
        let rig = RunnerRig()
        #expect(await !rig.placeholders())
    }

    @Test func withoutThePermissionAChatGetsTheOriginal() async {
        let rig = RunnerRig()
        rig.front.set { $0.isAllowed = false }
        rig.start()
        rig.test.copy(SafePasteFixture.config)
        rig.front.showChat()
        rig.look()
        #expect(await rig.paste() == .ready)
        #expect(rig.test.text == SafePasteFixture.config)
        #expect(rig.notices.isEmpty)
    }

    @Test func anAnswerFromAnEditorWithAChatGetsItsValuesBack() async throws {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy("token: " + SafePasteFixture.token)
        rig.front.show("com.todesktop.230313mzl4w4u92", processID: 5)
        #expect(await rig.paste() == .ready)
        let answer = "Done: " + (try #require(rig.test.text))
        rig.test.copy(answer)
        rig.look()
        #expect(rig.test.text == answer)
        rig.front.showTerminal()
        #expect(await rig.paste() == .ready)
        #expect(rig.test.text == "Done: token: " + SafePasteFixture.token)

        // What is no answer stays a clip.
        rig.front.show("com.todesktop.230313mzl4w4u92", processID: 5)
        rig.look()
        rig.test.copy("aws " + SafePasteFixture.key)
        rig.look()
        rig.front.showTerminal()
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(SafePasteFixture.key))
    }
}
