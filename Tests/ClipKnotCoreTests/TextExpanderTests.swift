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
    var isSecureFieldFocused = false
    var isOwnWindowKey = false
    var frontmostApp: PasteTarget? = editor
    var focusedApp: PasteTarget? = editor
    var activationSucceeds = true
    var onActivate: (() -> Void)?
    private(set) var events: [String] = []
    /// The clipboard text at the moment of the paste.
    private(set) var pastedTexts: [String] = []
    var pasteboard: NSPasteboard?

    func sendBackspaces(_ count: Int) { events.append("backspaces:\(count)") }

    func activate(_ target: PasteTarget) async -> Bool {
        events.append("activate:\(target.processID)")
        onActivate?()
        return activationSucceeds
    }

    func sendPaste() {
        events.append("paste")
        pastedTexts.append(pasteboard?.string(forType: .string) ?? "")
    }
}

@MainActor
private final class FakeTap: KeyTap {
    private(set) var isRunning = false
    private(set) var starts = 0
    private var handler: (@MainActor (TapEvent) -> Void)?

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

    func send(_ event: TapEvent) { handler?(event) }
}

@MainActor
private final class Harness {
    let temp: TemporaryDatabase
    let pasteboard: NSPasteboard
    let system = FakeSystem()
    let tap = FakeTap()
    let control = ExpansionControl(isEnabled: true, excludedApps: ["com.apple.Terminal"])
    let modules = ModuleSwitches()
    let store: TextExpansionStore
    let snippets: SnippetStore
    let templates: TemplateStore
    /// What the template form returns; nil cancels.
    var formValues: [String: String]?
    private(set) var formRequests: [String] = []
    /// Runs while the form is open.
    var whileFormIsOpen: (() -> Void)?
    private(set) var failures = 0
    private var idleReset: (@MainActor () -> Void)?
    private(set) var expander: TextExpander!

    init(isSupported: Bool = true) throws {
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
                writer: OwnCopyWriter(pasteboard: pasteboard), system: system, sleep: { _ in }),
            isSupported: isSupported,
            askFields: { [unowned self] name, _ in
                formRequests.append(name)
                whileFormIsOpen?()
                return formValues
            },
            runLater: { $0() },
            scheduleIdleReset: { [unowned self] _, action in
                idleReset = action
                return { [unowned self] in idleReset = nil }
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

    /// Waits for a replacement that is under way.
    func settle() async { await expander.pendingReplacement?.value }

    var clipboard: String? { pasteboard.string(forType: .string) }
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

    @Test func cancellingTheFormLeavesTheTypedText() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()

        harness.type(";hi")
        await harness.settle()

        #expect(harness.system.events.isEmpty)
        #expect(harness.clipboard == "before")
    }

    @Test(arguments: [true, false])
    func typingOrClickingInTheTargetWhileTheFormIsOpenKeepsTheText(isClick: Bool) async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addTemplate("Hallo {{name}}", abbreviation: ";hi")
        harness.expander.refresh()
        harness.formValues = ["name": "Welt"]
        harness.whileFormIsOpen = { [unowned harness] in
            if isClick { harness.tap.send(.mouseDown) } else { harness.type("x") }
        }

        harness.type(";hi")
        await harness.settle()

        #expect(!harness.system.events.contains("backspaces:3"))
        #expect(!harness.system.events.contains("paste"))
        #expect(harness.clipboard == "before")
        #expect(harness.failures == 1)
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

    // MARK: - Sensitive input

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

        harness.tap.send(.mouseDown)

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
}
