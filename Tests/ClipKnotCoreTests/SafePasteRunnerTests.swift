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
    private var gathered: (notices: [SafePasteNotice], events: [SafePasteEvent], errors: Int) =
        ([], [], 0)
    private var history: [String?] = []

    init(
        store: any SafePasteVaultStore = InMemorySafePasteVaultStore(),
        rules: SafePasteRules = SafePasteRules(isSwitchedOn: true)
    ) {
        self.store = store
        runner = SafePasteRunner(
            board: test.board, forms: TestBoard.forms,
            reader: SafePasteTargetReader(source: front.source, classify: { rules.rule(for: $0) }),
            store: store,
            hooks: .init(
                willReplace: { [unowned self] in
                    let text = test.text
                    lock.withLock { history.append(text) }
                },
                onNotice: { [unowned self] notice in
                    lock.withLock { gathered.notices.append(notice) }
                },
                onEvent: { [unowned self] event in
                    lock.withLock { gathered.events.append(event) }
                },
                onError: { [unowned self] _ in lock.withLock { gathered.errors += 1 } }),
            watches: false)
        runner.setAnnouncesSwaps(false)
    }

    deinit { runner.waitUntilIdle() }

    var notices: [SafePasteNotice] { lock.withLock { gathered.notices } }
    var events: [SafePasteEvent] { lock.withLock { gathered.events } }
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
    func original(
        _ permission: SafePastePolicy.Original = .allowed, reason: SafePasteAudit.Reason? = nil
    ) async -> SafePasteOriginalOutcome {
        await withCheckedContinuation { continuation in
            runner.prepareOriginal(permission: permission, reason: reason) {
                continuation.resume(returning: $0)
            }
        }
    }
}

@Suite struct SafePasteRunnerTests {
    private struct BrokenStore: SafePasteVaultStore {
        struct Failure: Error {}
        func load() throws -> SafePasteVault? { throw Failure() }
        func save(_ vault: SafePasteVault) throws { throw Failure() }
    }

    @Test func aPasteIntoAChatIsSafeAnnouncedAndCounted() async {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy("token: " + Fixture.token)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(Fixture.token))
        #expect(rig.notices == [.replaced(1)])
        #expect(rig.seenByHistory == ["token: " + Fixture.token])
        let event = rig.events.first
        #expect(event?.labels == ["GITHUB_TOKEN": 1])
        #expect(event?.target.kind == "ai-chat")
        #expect(event?.auditEvents.map(\.kind) == ["protected"])
        #expect(event?.auditEvents.first?.app == "com.openai.chat")
    }

    @Test func aHarmlessPasteTellsNothing() async {
        let rig = RunnerRig()
        rig.start()
        rig.front.showChat()
        rig.test.copy("hello")
        #expect(await rig.paste() == .ready)
        #expect(await rig.paste() == .ready)
        #expect(rig.notices.isEmpty && rig.events.isEmpty)
    }

    /// With the real time: the second paste waits until the chat had time to read.
    @Test func aPasteElsewhereWaitsForTheSlowReader() async {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy(Fixture.config)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        rig.front.showOther()
        let start = ProcessInfo.processInfo.systemUptime
        #expect(await rig.paste() == .ready)
        #expect(ProcessInfo.processInfo.systemUptime - start > 0.8)
        #expect(rig.test.text == Fixture.config)
    }

    @Test func switchingOffAndQuittingReturnTheOriginal() {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy(Fixture.config)
        rig.front.showChat()
        rig.look()
        #expect(rig.runner.state.isProtecting)
        #expect(!rig.test.holds(Fixture.password))
        rig.runner.stop()
        #expect(rig.test.text == Fixture.config)
        #expect(!rig.runner.isActive)
        #expect(!rig.runner.state.isActive)
    }

    @Test func whileItIsOffNothingHappens() async {
        let rig = RunnerRig()
        rig.test.copy(Fixture.config)
        rig.front.showChat()
        rig.look()
        #expect(await rig.paste() == .ready)
        #expect(await rig.runner.setAside() == nil)
        #expect(rig.test.text == Fixture.config)
    }

    @Test func theVaultOutlivesTheAppUntilItIsForgotten() async throws {
        let store = InMemorySafePasteVaultStore()
        let first = RunnerRig(store: store)
        first.start()
        first.test.copy("token: " + Fixture.token)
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
        #expect(second.test.text == "Here: token: " + Fixture.token)
        #expect(second.runner.state.secrets == 1)
        second.runner.forgetAll()
        second.runner.waitUntilIdle()
        #expect(second.runner.state.secrets == 0)
        #expect(try store.load() == nil)
    }

    @Test func aBrokenKeychainIsReportedAndTheVaultStaysInMemory() async {
        let rig = RunnerRig(store: BrokenStore())
        rig.start()
        rig.test.copy(Fixture.config)
        rig.front.showChat()
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(Fixture.password))
        #expect(rig.errors == 1)
        #expect(rig.runner.state.isVaultVolatile)
    }

    @Test func theOriginalComesWhenAskedAndIsCounted() async {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy(Fixture.config)
        rig.front.showTerminal()
        rig.look()
        #expect(await rig.original() == .ready)
        #expect(rig.test.text == Fixture.config)
        #expect(rig.events.map(\.action) == [.original])
        #expect(rig.events.first?.auditEvents.map(\.kind) == ["original-pasted"])
    }

    /// Also right after the copy, before anything looked at it.
    @Test func thePolicyDecidesAboutTheOriginal() async {
        let rig = RunnerRig()
        rig.start()
        rig.front.showTerminal()
        rig.look()
        rig.test.copy(Fixture.config)
        #expect(await rig.original(.forbidden) == .refused)
        #expect(!rig.test.holds(Fixture.password))
        #expect(rig.notices == [.originalForbidden])
        #expect(await rig.original(.reason) == .needsReason)
        #expect(!rig.test.holds(Fixture.password))
        #expect(await rig.original(.reason, reason: .testValue) == .ready)
        #expect(rig.test.text == Fixture.config)
        #expect(rig.events.last?.auditEvents.first?.reason == "test-value")
    }

    @Test func anAnswerFromAnEditorWithAChatGetsItsValuesBack() async throws {
        let rig = RunnerRig()
        rig.start()
        rig.test.copy("token: " + Fixture.token)
        rig.front.show("com.todesktop.230313mzl4w4u92", processID: 5)
        #expect(await rig.paste() == .ready)
        let answer = "Done: " + (try #require(rig.test.text))
        rig.test.copy(answer)
        rig.look()
        #expect(rig.test.text == answer)
        rig.front.showTerminal()
        #expect(await rig.paste() == .ready)
        #expect(rig.test.text == "Done: token: " + Fixture.token)
        #expect(rig.events.last?.auditEvents.map(\.kind) == ["restored"])

        // What is no answer stays a clip.
        rig.front.show("com.todesktop.230313mzl4w4u92", processID: 5)
        rig.look()
        rig.test.copy("aws " + Fixture.key)
        rig.look()
        rig.front.showTerminal()
        #expect(await rig.paste() == .ready)
        #expect(!rig.test.holds(Fixture.key))
    }
}
