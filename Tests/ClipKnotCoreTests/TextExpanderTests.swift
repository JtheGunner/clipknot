import AppKit
import Testing

@testable import ClipKnotCore

/// The system and the pasting side of an expansion, without any real event or permission.
@MainActor
private final class FakeSystem: ExpansionSystem, PasteSystem {
    static let editor = PasteTarget(processID: 42, bundleID: "com.example.editor")

    var isInputMonitoringGranted = true
    var isAccessibilityGranted = true
    var isSecureInputEnabled = false
    var isSecureFieldFocused: Bool? = false
    var inputEventCount: UInt32 = 0
    var isOwnWindowKey = false
    var isOwnDialogOpen = false
    /// The only point at which a window of ClipKnot is hit.
    static let ownButton = CGPoint(x: 10, y: 10)
    static let elsewhere = CGPoint(x: 500, y: 500)
    var frontmostApp: PasteTarget? = editor
    var focusedApp: PasteTarget? = editor
    var activationSucceeds = true
    var onActivate: (() -> Void)?
    /// Runs while the activation is awaited.
    var whileActivating: (() async -> Void)?
    private(set) var events: [String] = []
    /// The clipboard text at the moment of the paste.
    private(set) var pastedTexts: [String] = []
    var pasteboard: NSPasteboard?

    func isOwnWindow(at point: CGPoint) -> Bool { point == Self.ownButton }

    func sendBackspaces(_ count: Int) { events.append("backspaces:\(count)") }

    func activate(_ target: PasteTarget) async -> Bool {
        events.append("activate:\(target.processID)")
        onActivate?()
        await whileActivating?()
        return activationSucceeds
    }

    func sendPaste() {
        events.append("paste")
        pastedTexts.append(pasteboard?.string(forType: .string) ?? "")
    }
}

@MainActor
private final class FakeTap: KeyTap {
    private let system: FakeSystem
    private(set) var isRunning = false
    private(set) var starts = 0
    private var handler: (@MainActor (TapEvent) -> Void)?

    init(system: FakeSystem) { self.system = system }

    func start(_ handler: @escaping @MainActor (TapEvent) -> Void) -> Bool {
        isRunning = true
        starts += 1
        self.handler = handler
        return true
    }

    func stop() {
        isRunning = false
        handler = nil
    }

    /// The system counts an input when it happens and the tap reports it at once.
    func send(_ event: TapEvent) {
        if event != .interrupted { system.inputEventCount &+= 1 }
        deliver(event)
    }

    /// Reports an event the system has counted before.
    func deliver(_ event: TapEvent) { handler?(event) }
}

@MainActor
private final class Harness {
    let temp: TemporaryDatabase
    let pasteboard: NSPasteboard
    let system: FakeSystem
    let tap: FakeTap
    let control = ExpansionControl(isEnabled: true, excludedApps: ["com.apple.Terminal"])
    let modules = ModuleSwitches()
    let store: TextExpansionStore
    let snippets: SnippetStore
    let templates: TemplateStore
    /// What the template form returns; nil cancels.
    var formValues: [String: String]?
    private(set) var formRequests: [String] = []
    /// Whether the form gets the keyboard once it is shown.
    var formTakesKeyboard = true
    /// Runs while the form is shown but does not have the keyboard yet.
    var whileFormIsOpening: (() -> Void)?
    /// Runs while the form is open.
    var whileFormIsOpen: (() -> Void)?
    /// Runs between a match and the form.
    var beforeTheForm: (() -> Void)?
    /// Runs while the replacement waits for the run loop to report pending events.
    var whileWaiting: (() -> Void)?
    /// The same, for work that has to be awaited.
    var whileSuspended: (() async -> Void)?
    private(set) var failures = 0
    private var idleReset: (@MainActor () -> Void)?
    private var secureInputCheck: (@MainActor () -> Void)?
    private(set) var expander: TextExpander!

    init(isSupported: Bool = true) throws {
        let system = FakeSystem()
        self.system = system
        tap = FakeTap(system: system)
        temp = try TemporaryDatabase()
        let database = try temp.open()
        store = TextExpansionStore(database: database)
        snippets = SnippetStore(database: database)
        templates = TemplateStore(database: database)
        pasteboard = NSPasteboard(
            name: NSPasteboard.Name("li.wuermli.clipknot.test.\(UUID().uuidString)"))
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("before", forType: .string)
        system.pasteboard = pasteboard
        expander = TextExpander(
            system: system, tap: tap, control: control, store: store, modules: modules,
            coordinator: PasteCoordinator(
                writer: OwnCopyWriter(pasteboard: pasteboard), system: system,
                sleep: { [unowned self] _ in
                    whileWaiting?()
                    await whileSuspended?()
                }),
            isSupported: isSupported,
            askFields: { [unowned self] name, _, onKeyboardTaken in
                formRequests.append(name)
                whileFormIsOpening?()
                if formTakesKeyboard { onKeyboardTaken() }
                whileFormIsOpen?()
                return formValues
            },
            runLater: { [unowned self] action in
                beforeTheForm?()
                action()
            },
            scheduleIdleReset: { [unowned self] _, action in
                idleReset = action
                return { [unowned self] in idleReset = nil }
            },
            scheduleSecureInputCheck: { [unowned self] _, action in
                secureInputCheck = action
                return { [unowned self] in secureInputCheck = nil }
            },
            onFailure: { [unowned self] in failures += 1 })
    }

    func cleanUp() {
        pasteboard.releaseGlobally()
        temp.remove()
    }

    func addSnippet(_ text: String, abbreviation: String) throws {
        guard
            case .inserted(let id) = try snippets.add(
                text: text, language: .shell, origin: .manual, appName: nil)
        else { return }
        _ = try store.set(abbreviation, for: .snippet(id))
    }

    func addTemplate(_ body: String, abbreviation: String) throws {
        let id = try templates.add(name: "Template", body: body).id
        _ = try store.set(abbreviation, for: .template(id))
    }

    func type(_ text: String) {
        for character in text {
            tap.send(.key(KeyStroke(keyCode: 0, characters: String(character))))
        }
    }

    func press(_ keyCode: Int) {
        tap.send(.key(KeyStroke(keyCode: keyCode, characters: "")))
    }

    func letTheTypingPause() { idleReset?() }

    var isSecureInputCheckPending: Bool { secureInputCheck != nil }

    /// Lets the interval of a pending secure input check pass.
    func runTheSecureInputCheck() {
        let check = secureInputCheck
        secureInputCheck = nil
        check?()
    }

    /// Waits for a replacement that is under way, also for the paste that follows the form.
    func settle() async {
        var settled: Task<Void, Never>?
        while let task = expander.pendingReplacement, task != settled {
            await task.value
            settled = task
        }
    }

    var clipboard: String? { pasteboard.string(forType: .string) }

    /// Another paste of ClipKnot on the same pasteboard, as from the palette.
    func otherPaste(_ system: FakeSystem) -> PasteCoordinator {
        system.pasteboard = pasteboard
        return PasteCoordinator(
            writer: OwnCopyWriter(pasteboard: pasteboard), system: system, sleep: { _ in })
    }

    /// Lets the refresh that a change schedules on the main actor happen.
    func letTheMainQueueRun() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

@MainActor
private final class Flag {
    var isSet = false
}

@MainActor
@Suite struct TextExpanderTests {
    private func harness(_ abbreviation: String = ";gk", text: String = "git commit") throws
        -> Harness
    {
        let harness = try Harness()
        try harness.addSnippet(text, abbreviation: abbreviation)
        harness.expander.refresh()
        return harness
    }

    // MARK: - Tap lifecycle

    @Test func theTapRunsOnlyWithAnAbbreviation() throws {
        let harness = try Harness()
        defer { harness.cleanUp() }

        harness.expander.refresh()
        #expect(!harness.tap.isRunning)

        try harness.addSnippet("git commit", abbreviation: ";gk")
        harness.expander.refresh()
        harness.expander.refresh()

        #expect(harness.tap.isRunning)
        #expect(harness.tap.starts == 1)
    }

    @Test func theTapStopsWhenSwitchedOff() throws {
        let harness = try harness()
        defer { harness.cleanUp() }

        try harness.control.setEnabled(false)
        harness.expander.refresh()

        #expect(!harness.tap.isRunning)
    }

    @Test func theTapNeverStartsWhereUnsupported() throws {
        let harness = try Harness(isSupported: false)
        defer { harness.cleanUp() }
        try harness.addSnippet("git commit", abbreviation: ";gk")

        harness.expander.refresh()

        #expect(harness.tap.starts == 0)
    }

    @Test(arguments: [true, false])
    func theTapDoesNotRunWithAMissingPermission(missingInputMonitoring: Bool) throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addSnippet("git commit", abbreviation: ";gk")
        if missingInputMonitoring {
            harness.system.isInputMonitoringGranted = false
        } else {
            harness.system.isAccessibilityGranted = false
        }

        harness.expander.refresh()

        #expect(!harness.tap.isRunning)
    }

    @Test func aSwitchedOffModuleMakesItsAbbreviationsInactive() throws {
        let harness = try harness()
        defer { harness.cleanUp() }

        try harness.modules.setEnabled(false, for: .snippets)
        harness.expander.refresh()

        #expect(!harness.tap.isRunning)
        #expect(try harness.store.all().count == 1)
    }

    // MARK: - Replacing

    @Test func replacesTheAbbreviationAndRestoresTheClipboard() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42", "backspaces:3", "paste"])
        #expect(harness.system.pastedTexts == ["git commit"])
        #expect(harness.clipboard == "before")
    }

    @Test func aTemplateWithoutFieldsIsReplacedDirectly() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Freundliche Grüsse", abbreviation: ";fg")
        harness.expander.refresh()

        harness.type(";fg")
        await harness.settle()

        #expect(harness.formRequests.isEmpty)
        #expect(harness.system.pastedTexts == ["Freundliche Grüsse"])
    }

    @Test func aTemplateWithFieldsAsksFirst() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        harness.formValues = ["name": "Welt"]
        // Typing in the form happens in ClipKnot's own window.
        harness.whileFormIsOpen = { [unowned harness] in
            harness.system.isOwnWindowKey = true
            harness.type("Welt")
            harness.system.isOwnWindowKey = false
        }

        harness.type(";hi")
        await harness.settle()

        #expect(harness.formRequests == ["Template"])
        #expect(harness.system.events == ["activate:42", "backspaces:3", "paste"])
        #expect(harness.system.pastedTexts == ["Hallo Welt"])
    }

    /// Showing the form brings ClipKnot to the front. Cancelling gives the focus back, unless
    /// the user has switched to another app meanwhile.
    @Test(arguments: [true, false])
    func cancellingTheFormLeavesTheTypedText(isClipKnotStillInFront: Bool) async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        let changeCount = harness.pasteboard.changeCount
        harness.whileFormIsOpen = { [unowned harness] in
            harness.system.frontmostApp =
                isClipKnotStillInFront
                ? PasteTarget(processID: 1, bundleID: AppInfo.bundleIdentifier)
                : PasteTarget(processID: 9, bundleID: "com.example.other")
        }

        harness.type(";hi")
        await harness.settle()

        #expect(harness.system.events == (isClipKnotStillInFront ? ["activate:42"] : []))
        #expect(harness.pasteboard.changeCount == changeCount)
        #expect(harness.clipboard == "before")
        #expect(harness.failures == 0)
    }

    @Test(arguments: [true, false])
    func typingOrClickingInTheTargetWhileTheFormIsOpenKeepsTheText(isClick: Bool) async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        harness.formValues = ["name": "Welt"]
        harness.whileFormIsOpen = { [unowned harness] in
            if isClick {
                harness.tap.send(.mouseDown(at: FakeSystem.elsewhere))
            } else {
                harness.type("x")
            }
        }

        harness.type(";hi")
        await harness.settle()

        #expect(!harness.system.events.contains("backspaces:3"))
        #expect(!harness.system.events.contains("paste"))
        #expect(harness.clipboard == "before")
        #expect(harness.failures == 1)
    }

    /// The click moves the cursor while the form still has the keyboard and the target is not
    /// yet reported in front.
    @Test func aClickOutsideTheFormBeforeTheTargetIsInFrontKeepsTheText() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        harness.formValues = ["name": "Welt"]
        harness.whileFormIsOpen = { [unowned harness] in
            harness.system.frontmostApp = PasteTarget(
                processID: 1, bundleID: AppInfo.bundleIdentifier)
            harness.system.isOwnWindowKey = true
            harness.tap.send(.mouseDown(at: FakeSystem.elsewhere))
            harness.system.isOwnWindowKey = false
            harness.system.frontmostApp = FakeSystem.editor
        }

        harness.type(";hi")
        await harness.settle()

        #expect(!harness.system.events.contains("backspaces:3"))
        #expect(!harness.system.events.contains("paste"))
        #expect(harness.clipboard == "before")
        #expect(harness.failures == 1)
    }

    @Test func clickingTheFormsButtonConfirmsAndReplaces() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        harness.formValues = ["name": "Welt"]
        harness.whileFormIsOpen = { [unowned harness] in
            harness.system.isOwnWindowKey = true
            harness.tap.send(.mouseDown(at: FakeSystem.ownButton))
            harness.system.isOwnWindowKey = false
        }

        harness.type(";hi")
        await harness.settle()

        #expect(harness.system.events == ["activate:42", "backspaces:3", "paste"])
        #expect(harness.failures == 0)
    }

    @Test func noFormWhileAPanelOfAnotherAppHoldsTheKeyboard() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        harness.system.focusedApp = PasteTarget(processID: 7, bundleID: "com.example.launcher")

        harness.type(";hi")
        await harness.settle()

        #expect(harness.formRequests.isEmpty)
        #expect(harness.system.events.isEmpty)
    }

    @Test func nothingHappensWhenAPermissionIsRevoked() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        let changeCount = harness.pasteboard.changeCount
        harness.system.isAccessibilityGranted = false

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events.isEmpty)
        #expect(harness.pasteboard.changeCount == changeCount)
        #expect(harness.expander.bufferedCount == 0)
    }

    @Test func aTargetThatLeftTheFrontKeepsItsTextAndTheClipboard() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.onActivate = { [unowned harness] in
            harness.system.frontmostApp = PasteTarget(processID: 9, bundleID: "com.example.other")
        }

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42"])
        #expect(harness.clipboard == "before")
    }

    @Test func anAbbreviationTypedInAPanelThatStaysIsReplaced() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.focusedApp = PasteTarget(processID: 7, bundleID: "com.example.launcher")

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42", "backspaces:3", "paste"])
    }

    /// A panel that closes or appears without input leaves the frontmost app unchanged.
    @Test(arguments: [true, false])
    func aKeyboardFocusMovingToAnotherAppKeepsTheText(panelCloses: Bool) async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        let launcher = PasteTarget(processID: 7, bundleID: "com.example.launcher")
        harness.system.focusedApp = panelCloses ? launcher : FakeSystem.editor
        harness.system.onActivate = { [unowned harness] in
            harness.system.focusedApp = panelCloses ? FakeSystem.editor : launcher
        }

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42"])
        #expect(harness.clipboard == "before")
    }

    @Test func aFailedActivationDeletesNothing() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.activationSucceeds = false

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42"])
        #expect(harness.clipboard == "before")
    }

    @Test func typingOnBeforeTheReplacementAbortsIt() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }

        harness.type(";gkx")
        await harness.settle()

        #expect(!harness.system.events.contains("paste"))
        #expect(!harness.system.events.contains("backspaces:3"))
        #expect(harness.clipboard == "before")
    }

    @Test func anAbortedReplacementKeepsACopiedPassword() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.pasteboard.declareTypes(
            [.string, .init("org.nspasteboard.ConcealedType")], owner: nil)
        harness.pasteboard.setString("hunter2", forType: .string)

        harness.type(";gkx")
        await harness.settle()

        #expect(!harness.system.events.contains("paste"))
        #expect(harness.clipboard == "hunter2")
    }

    // MARK: - Input the tap has not reported yet

    @Test(arguments: [true, false])
    func inputArrivingDuringTheBackupAndReportedLateKeepsTheText(isClick: Bool) async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        // Counted by the system while the main thread is busy; the tap has not run yet.
        harness.system.onActivate = { [unowned harness] in harness.system.inputEventCount &+= 1 }

        harness.type(";gk")
        await harness.settle()
        harness.tap.deliver(
            isClick
                ? .mouseDown(at: FakeSystem.elsewhere)
                : .key(KeyStroke(keyCode: 0, characters: "x")))

        #expect(harness.system.events == ["activate:42"])
        #expect(harness.clipboard == "before")
    }

    @Test func inputCountedBeforeTheMatchWasReadButReportedLaterKeepsTheText() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        // The key was pressed before the match was handled, so the count already includes it.
        harness.whileWaiting = { [unowned harness] in
            harness.whileWaiting = nil
            harness.tap.deliver(.key(KeyStroke(keyCode: 0, characters: "x")))
        }

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42"])
        #expect(harness.clipboard == "before")
    }

    @Test func unreportedInputBeforeTheFormOpensKeepsTheText() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        harness.formValues = ["name": "Welt"]
        harness.beforeTheForm = { [unowned harness] in harness.system.inputEventCount &+= 1 }

        harness.type(";hi")
        await harness.settle()

        #expect(harness.formRequests.isEmpty)
        #expect(harness.system.events.isEmpty)
        #expect(harness.failures == 1)
    }

    @Test func inputCountedBeforeTheMatchOfATemplateButReportedLaterKeepsTheText() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        harness.formValues = ["name": "Welt"]
        // The system counted the key before the match was handled. The tap reports it at the
        // first chance the run loop gets: while waiting, or else with the form already open.
        var isPending = true
        let deliverPending = { [unowned harness] in
            guard isPending else { return }
            isPending = false
            harness.tap.deliver(.key(KeyStroke(keyCode: 0, characters: "x")))
        }
        harness.whileWaiting = deliverPending
        harness.whileFormIsOpen = { [unowned harness] in
            harness.system.isOwnWindowKey = true
            deliverPending()
            harness.system.isOwnWindowKey = false
        }

        harness.type(";hi")
        await harness.settle()

        #expect(harness.formRequests.isEmpty)
        #expect(harness.system.events.isEmpty)
        #expect(harness.failures == 1)
    }

    // MARK: - Input around the template form

    private func formHarness() throws -> Harness {
        let harness = try Harness()
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        harness.formValues = ["name": "Welt"]
        return harness
    }

    private func expectTheTextToBeKept(_ harness: Harness) {
        #expect(!harness.system.events.contains("backspaces:3"))
        #expect(!harness.system.events.contains("paste"))
        #expect(harness.clipboard == "before")
        #expect(harness.failures == 1)
    }

    /// The key reached the target; its report arrives when ClipKnot's window is already key.
    @Test func aKeyReportedWhileTheFormIsOpeningKeepsTheText() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.whileFormIsOpening = { [unowned harness] in
            harness.system.isOwnWindowKey = true
            harness.tap.deliver(.key(KeyStroke(keyCode: 0, characters: "x")))
            harness.system.isOwnWindowKey = false
        }

        harness.type(";hi")
        await harness.settle()

        expectTheTextToBeKept(harness)
    }

    @Test func inputCountedBeforeTheFormHasTheKeyboardKeepsTheText() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.whileFormIsOpening = { [unowned harness] in harness.system.inputEventCount &+= 1 }

        harness.type(";hi")
        await harness.settle()

        expectTheTextToBeKept(harness)
    }

    @Test func aFormThatNeverHasTheKeyboardKeepsTheText() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.formTakesKeyboard = false

        harness.type(";hi")
        await harness.settle()

        expectTheTextToBeKept(harness)
    }

    @Test(arguments: [true, false])
    func noFormWhenTheFocusMovedBeforeItCouldOpen(frontmost: Bool) async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.whileWaiting = { [unowned harness] in
            let other = PasteTarget(processID: 9, bundleID: "com.example.other")
            if frontmost {
                harness.system.frontmostApp = other
            } else {
                harness.system.focusedApp = other
            }
        }

        harness.type(";hi")
        await harness.settle()

        #expect(harness.formRequests.isEmpty)
        #expect(harness.system.events.isEmpty)
        #expect(harness.failures == 1)
    }

    /// The target is not yet reported in front when its key arrives.
    @Test func aKeyOutsideTheFormBeforeTheTargetIsInFrontKeepsTheText() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.whileFormIsOpen = { [unowned harness] in
            harness.system.frontmostApp = PasteTarget(
                processID: 1, bundleID: AppInfo.bundleIdentifier)
            harness.type("x")
            harness.system.frontmostApp = FakeSystem.editor
        }

        harness.type(";hi")
        await harness.settle()

        expectTheTextToBeKept(harness)
    }

    @Test func aTapInterruptedWhileTheFormIsOpenKeepsTheText() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.whileFormIsOpen = { [unowned harness] in
            harness.system.isOwnWindowKey = true
            harness.tap.send(.interrupted)
            harness.system.isOwnWindowKey = false
        }

        harness.type(";hi")
        await harness.settle()

        expectTheTextToBeKept(harness)
    }

    // MARK: - The template form

    @Test func theMainQueueKeepsRunningWhileTheFormBlocks() async {
        let drained = await withCheckedContinuation { continuation in
            TextExpander.onNextRunLoopTurn {
                // Like a modal form: a nested run loop that waits for work on the main queue.
                let flag = Flag()
                DispatchQueue.main.async { MainActor.assumeIsolated { flag.isSet = true } }
                // Only ends a test whose main queue is stuck.
                let deadline = Date(timeIntervalSinceNow: 600)
                while !flag.isSet, Date() < deadline {
                    _ = RunLoop.current.run(
                        mode: .default, before: Date(timeIntervalSinceNow: 0.01))
                }
                continuation.resume(returning: flag.isSet)
            }
        }

        #expect(drained)
    }

    // MARK: - Changed abbreviations

    @Test func theTapStopsWhenTheLastAbbreviationIsRemoved() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        let owner = try #require(try harness.store.all().first).owner

        try harness.store.set("", for: owner)
        await harness.letTheMainQueueRun()

        #expect(!harness.tap.isRunning)
    }

    @Test func theTapStartsWhenTheFirstAbbreviationIsSet() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        harness.expander.refresh()

        try harness.addSnippet("git commit", abbreviation: ";gk")
        await harness.letTheMainQueueRun()

        #expect(harness.tap.isRunning)
    }

    // MARK: - Unknown focus

    @Test func nothingIsBufferedWhileTheFocusedAppIsUnknown() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.focusedApp = nil

        harness.type(";gk")
        await harness.settle()

        #expect(harness.expander.bufferedCount == 0)
        #expect(harness.system.events.isEmpty)
    }

    @Test func anUnknownFocusedElementIsNotReplaced() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        let changeCount = harness.pasteboard.changeCount
        harness.system.isSecureFieldFocused = nil

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events.isEmpty)
        #expect(harness.pasteboard.changeCount == changeCount)
    }

    @Test(arguments: [true, false])
    func focusBecomingUnknownBeforeTheBackspacesAbortsTheReplacement(app: Bool) async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.onActivate = { [unowned harness] in
            if app {
                harness.system.focusedApp = nil
            } else {
                harness.system.isSecureFieldFocused = nil
            }
        }

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42"])
        #expect(harness.clipboard == "before")
    }

    // MARK: - Sensitive input

    /// Covers events that arrive all the same, such as mouse clicks or keys queued before.
    @Test func secureInputDropsEveryEventAndClearsTheBuffer() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.system.isSecureInputEnabled = true
        harness.type("k")
        await harness.settle()

        #expect(harness.expander.bufferedCount == 0)
        #expect(harness.system.events.isEmpty)
        harness.system.isSecureInputEnabled = false
        harness.type("k")
        await harness.settle()
        #expect(harness.system.events.isEmpty)
    }

    /// Real secure input keeps the key presses from the tap: no event reports it.
    @Test func secureInputThatNoEventReportsClearsTheBuffer() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.system.isSecureInputEnabled = true
        harness.runTheSecureInputCheck()
        harness.system.isSecureInputEnabled = false

        #expect(harness.expander.bufferedCount == 0)
        harness.type("k")
        await harness.settle()
        #expect(harness.system.events.isEmpty)
    }

    @Test func secureInputIsCheckedAgainAsLongAsTextIsBuffered() throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.runTheSecureInputCheck()
        harness.runTheSecureInputCheck()

        #expect(harness.isSecureInputCheckPending)
        #expect(harness.expander.bufferedCount == 2)
        harness.system.isSecureInputEnabled = true
        harness.runTheSecureInputCheck()
        #expect(harness.expander.bufferedCount == 0)
        #expect(!harness.isSecureInputCheckPending)
    }

    @Test func secureInputIsNotCheckedWithoutBufferedText() throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        #expect(!harness.isSecureInputCheckPending)

        harness.type(";g")
        harness.press(36)
        harness.runTheSecureInputCheck()

        #expect(!harness.isSecureInputCheckPending)
    }

    @Test func clearingTheBufferCancelsTheSecureInputCheck() throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.expander.clear()

        #expect(!harness.isSecureInputCheckPending)
    }

    @Test func aFocusedSecureFieldAbortsTheReplacement() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        let changeCount = harness.pasteboard.changeCount
        harness.system.isSecureFieldFocused = true

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events.isEmpty)
        #expect(harness.pasteboard.changeCount == changeCount)
    }

    @Test func secureInputStartingBeforeTheBackspacesAbortsTheReplacement() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.onActivate = { [unowned harness] in
            harness.system.isSecureInputEnabled = true
        }

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42"])
        #expect(harness.clipboard == "before")
    }

    // MARK: - Exclusions

    @Test(arguments: ["com.apple.Terminal", AppInfo.bundleIdentifier])
    func nothingIsBufferedInAnExcludedFrontmostApp(bundleID: String) async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.frontmostApp = PasteTarget(processID: 5, bundleID: bundleID)
        harness.system.focusedApp = harness.system.frontmostApp

        harness.type(";gk")
        await harness.settle()

        #expect(harness.expander.bufferedCount == 0)
        #expect(harness.system.events.isEmpty)
    }

    @Test func nothingIsBufferedWhenAnExcludedPanelHoldsTheKeyboard() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.focusedApp = PasteTarget(processID: 5, bundleID: "com.apple.Terminal")

        harness.type(";gk")

        #expect(harness.expander.bufferedCount == 0)
    }

    @Test func nothingIsBufferedWhileAnOwnWindowIsKey() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.isOwnWindowKey = true

        harness.type(";gk")

        #expect(harness.expander.bufferedCount == 0)
    }

    // MARK: - Buffer resets

    @Test func aMouseClickClearsTheBuffer() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.tap.send(.mouseDown(at: FakeSystem.elsewhere))

        #expect(harness.expander.bufferedCount == 0)
    }

    @Test func anInterruptedTapClearsTheBuffer() throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.tap.send(.interrupted)

        #expect(harness.expander.bufferedCount == 0)
    }

    @Test func theReturnKeyClearsTheBuffer() throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.press(36)

        #expect(harness.expander.bufferedCount == 0)
    }

    @Test func switchingTheAppClearsTheBuffer() throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.expander.applicationDidChange()

        #expect(harness.expander.bufferedCount == 0)
        #expect(harness.tap.isRunning)
    }

    @Test func anUnnoticedAppSwitchStartsANewBuffer() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")
        harness.system.frontmostApp = PasteTarget(processID: 9, bundleID: "com.example.other")
        harness.system.focusedApp = harness.system.frontmostApp

        harness.type("k")
        await harness.settle()

        #expect(harness.expander.bufferedCount == 1)
        #expect(harness.system.events.isEmpty)
    }

    @Test func aTypingPauseClearsTheBuffer() throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.letTheTypingPause()

        #expect(harness.expander.bufferedCount == 0)
    }

    @Test func clearingForSleepOrLockEmptiesTheBuffer() throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.expander.clear()

        #expect(harness.expander.bufferedCount == 0)
    }

    // MARK: - Other dialogs and pastes of ClipKnot

    /// The user types in another app while a dialog of ClipKnot is open.
    @Test func nothingIsReadWhileAnOwnDialogIsOpen() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")

        harness.system.isOwnDialogOpen = true
        harness.type("k")
        await harness.settle()

        #expect(harness.expander.bufferedCount == 0)
        harness.type(";gk")
        await harness.settle()
        #expect(harness.expander.bufferedCount == 0)
        #expect(harness.system.events.isEmpty)
        #expect(harness.clipboard == "before")
        harness.system.isOwnDialogOpen = false
        harness.type("k")
        await harness.settle()
        #expect(harness.system.events.isEmpty)
    }

    @Test func aDialogOpeningBeforeTheBackspacesKeepsTheText() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.onActivate = { [unowned harness] in harness.system.isOwnDialogOpen = true }

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42"])
        #expect(harness.clipboard == "before")
    }

    @Test func noFormWhileAnotherDialogIsOpen() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.whileWaiting = { [unowned harness] in harness.system.isOwnDialogOpen = true }

        harness.type(";hi")
        await harness.settle()

        #expect(harness.formRequests.isEmpty)
        #expect(harness.system.events.isEmpty)
        #expect(harness.failures == 1)
    }

    /// The expansion's own form is a dialog too; it must not stop its own replacement.
    @Test func theOwnTemplateFormAsDialogStillReplaces() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.whileFormIsOpen = { [unowned harness] in
            harness.system.isOwnDialogOpen = true
            harness.system.isOwnWindowKey = true
            harness.type("Welt")
            harness.system.isOwnWindowKey = false
            harness.system.isOwnDialogOpen = false
        }

        harness.type(";hi")
        await harness.settle()

        #expect(harness.system.events == ["activate:42", "backspaces:3", "paste"])
        #expect(harness.failures == 0)
    }

    @Test func nothingIsReadWhileClipKnotPastes() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.type(";g")
        let palette = FakeSystem()
        palette.whileActivating = { [unowned harness] in
            harness.type("k;gk")
            await harness.settle()
            #expect(harness.expander.bufferedCount == 0)
        }

        await harness.otherPaste(palette)
            .paste("palette text", into: FakeSystem.editor, restorePrevious: true)

        #expect(harness.system.events.isEmpty)
        #expect(palette.pastedTexts == ["palette text"])
        #expect(harness.clipboard == "before")
    }

    @Test func aPasteStartingDuringAReplacementKeepsTheTextAndTheClipboard() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        let palette = FakeSystem()
        let coordinator = harness.otherPaste(palette)
        harness.system.whileActivating = {
            await coordinator.paste(
                "palette text", into: FakeSystem.editor, restorePrevious: true)
        }

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42"])
        #expect(palette.pastedTexts == ["palette text"])
        #expect(harness.clipboard == "before")
    }

    /// The other paste starts after the match and is still under way when the form would open.
    @Test func noFormWhileClipKnotPastes() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        let palette = FakeSystem()
        let coordinator = harness.otherPaste(palette)
        var release: CheckedContinuation<Void, Never>?
        palette.whileActivating = { await withCheckedContinuation { release = $0 } }
        var paste: Task<Void, Never>?
        harness.whileSuspended = { [unowned harness] in
            harness.whileSuspended = nil
            paste = Task {
                _ = await coordinator.paste(
                    "palette text", into: FakeSystem.editor, restorePrevious: true)
            }
            while release == nil { await Task.yield() }
        }

        harness.type(";hi")
        await harness.settle()
        release?.resume()
        await paste?.value

        #expect(harness.formRequests.isEmpty)
        #expect(harness.system.events.isEmpty)
        #expect(harness.failures == 1)
        #expect(harness.clipboard == "before")
    }

    // MARK: - Sleep and lock during a replacement

    @Test func sleepOrLockBeforeTheBackspacesKeepsTheText() async throws {
        let harness = try harness()
        defer { harness.cleanUp() }
        harness.system.onActivate = { [unowned harness] in harness.expander.clear() }

        harness.type(";gk")
        await harness.settle()

        #expect(harness.system.events == ["activate:42"])
        #expect(harness.clipboard == "before")
    }

    @Test func sleepOrLockWhileTheFormIsOpenKeepsTheText() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.whileFormIsOpen = { [unowned harness] in harness.expander.clear() }

        harness.type(";hi")
        await harness.settle()

        expectTheTextToBeKept(harness)
    }

    /// Opening the form activates ClipKnot, which is an app switch.
    @Test func anAppSwitchWhileTheFormIsOpenStillReplaces() async throws {
        let harness = try formHarness()
        defer { harness.cleanUp() }
        harness.whileFormIsOpen = { [unowned harness] in harness.expander.applicationDidChange() }

        harness.type(";hi")
        await harness.settle()

        #expect(harness.system.events == ["activate:42", "backspaces:3", "paste"])
    }
}
