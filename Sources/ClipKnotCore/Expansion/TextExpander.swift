import Foundation

public enum TextExpanderError: Error, Equatable {
    /// The system refused to create the event tap.
    case tapUnavailable
}

/// Runs the event tap while there is something to expand and replaces a typed abbreviation.
/// What is typed stays in memory; it is never stored, logged or put into an error.
@MainActor
public final class TextExpander {
    /// The typed text is forgotten after this long without a key.
    public static let typingPause: Duration = .seconds(5)
    /// How often secure input is looked up while typed text is buffered.
    public static let secureInputCheckInterval: Duration = .milliseconds(100)

    /// Schedules an action and returns what cancels it.
    public typealias Scheduler =
        @MainActor (Duration, @escaping @MainActor () -> Void) -> @MainActor () -> Void

    /// A replacement under way, from the match until the backspaces are sent. `isDisturbed`
    /// becomes true when something is typed or clicked in the target app meanwhile, also while
    /// the template form is open. `inputCount` is the system's input count of the match, or of
    /// the closed form: it catches input the tap has not reported yet. `focusedProcessID` is the
    /// app the abbreviation was typed in, which for a panel is not the target.
    private struct Replacement {
        let abbreviation: String
        let target: PasteTarget
        let focusedProcessID: Int32
        var inputCount: UInt32
        var isDisturbed = false
    }

    private let system: any ExpansionSystem
    private let tap: any KeyTap
    private let control: ExpansionControl
    private let store: TextExpansionStore
    private let modules: ModuleSwitches
    private let coordinator: PasteCoordinator
    /// False in a sandbox run: the tap is never created there.
    private let isSupported: Bool
    private let askFields: @MainActor (String, [TemplateField]) -> [String: String]?
    private let runLater: @MainActor (@escaping @MainActor () -> Void) -> Void
    private let scheduleIdleReset: Scheduler
    private let scheduleSecureInputCheck: Scheduler
    private let onFailure: @MainActor () -> Void
    private let onError: @MainActor (Error) -> Void

    private var detector = AbbreviationDetector()
    /// The apps the buffered text was typed into.
    private var typingContext: [Int32?] = []
    private var cancelIdleReset: (@MainActor () -> Void)?
    private var cancelSecureInputCheck: (@MainActor () -> Void)?
    private var replacement: Replacement?
    /// True from a match until the clipboard is restored: one replacement at a time.
    private var isReplacing = false
    /// The running paste; tests wait for it.
    private(set) var pendingReplacement: Task<Void, Never>?

    var bufferedCount: Int { detector.buffer.count }

    public init(
        system: any ExpansionSystem, tap: any KeyTap, control: ExpansionControl,
        store: TextExpansionStore, modules: ModuleSwitches, coordinator: PasteCoordinator,
        isSupported: Bool,
        askFields: @escaping @MainActor (String, [TemplateField]) -> [String: String]?,
        runLater: @escaping @MainActor (@escaping @MainActor () -> Void) -> Void =
            TextExpander.onNextRunLoopTurn,
        scheduleIdleReset: @escaping Scheduler = TextExpander.sleepThenRun,
        scheduleSecureInputCheck: @escaping Scheduler = TextExpander.sleepThenRun,
        onFailure: @escaping @MainActor () -> Void = {},
        onError: @escaping @MainActor (Error) -> Void = { _ in }
    ) {
        self.system = system
        self.tap = tap
        self.control = control
        self.store = store
        self.modules = modules
        self.coordinator = coordinator
        self.isSupported = isSupported
        self.askFields = askFields
        self.runLater = runLater
        self.scheduleIdleReset = scheduleIdleReset
        self.scheduleSecureInputCheck = scheduleSecureInputCheck
        self.onFailure = onFailure
        self.onError = onError
        // A removed or a first abbreviation stops or starts the tap right away.
        store.observe { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Runs the action from the run loop, not from the main queue. The template form blocks in a
    /// nested run loop, which drains the main queue (typing pause, app switch, sleep, lock) only
    /// when the form was not opened from that queue.
    public static let onNextRunLoopTurn: @MainActor (@escaping @MainActor () -> Void) -> Void = {
        action in
        RunLoop.main.perform { MainActor.assumeIsolated { action() } }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    public static let sleepThenRun: Scheduler = { delay, action in
        let task = Task { @MainActor in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { action() }
        }
        return { task.cancel() }
    }

    /// Starts or stops the tap: it runs only while the feature is on, an abbreviation is active
    /// and both permissions are granted. Call after any change of these.
    public func refresh() {
        guard isSupported, control.isEnabled, hasPermissions else { return stop() }
        let abbreviations = activeAbbreviations()
        guard !abbreviations.isEmpty else { return stop() }
        detector.setAbbreviations(abbreviations)
        guard !tap.isRunning else { return }
        clear()
        if !tap.start({ [weak self] event in self?.handle(event) }) {
            onError(TextExpanderError.tapUnavailable)
        }
    }

    /// Another app came to the front: forget what was typed and look again at what applies.
    public func applicationDidChange() {
        clear()
        refresh()
    }

    /// Forgets what was typed, for example when the Mac sleeps or the screen locks.
    public func clear() {
        detector.reset()
        typingContext = []
        cancelIdleReset?()
        cancelIdleReset = nil
        cancelSecureInputCheck?()
        cancelSecureInputCheck = nil
    }

    private func stop() {
        // Without the tap, input into the target would go unnoticed.
        replacement?.isDisturbed = true
        if tap.isRunning { tap.stop() }
        clear()
        detector.setAbbreviations([])
    }

    private var hasPermissions: Bool {
        system.isInputMonitoringGranted && system.isAccessibilityGranted
    }

    private func activeAbbreviations() -> [String] {
        do {
            return try store.all().filter { expansion in
                switch expansion.owner {
                case .snippet: modules.isEnabled(.snippets)
                case .template: modules.isEnabled(.templates)
                }
            }.map(\.abbreviation)
        } catch {
            onError(error)
            return []
        }
    }

    // MARK: - Typing

    private func handle(_ event: TapEvent) {
        // ClipKnot's own windows, the palette included, are never read.
        if system.isOwnWindowKey { return clear() }
        // Read before the slower checks: whatever is pressed from now on counts as later input.
        let inputCount = system.inputEventCount
        disturbReplacement()
        guard case .key(let stroke) = event else { return clear() }
        guard !system.isSecureInputEnabled, hasPermissions else { return clear() }
        let frontmost = system.frontmostApp
        let focused = system.focusedApp
        guard !isExcluded(frontmost: frontmost, focused: focused) else { return clear() }
        let context = [frontmost?.processID, focused?.processID]
        if context != typingContext {
            clear()
            typingContext = context
        }

        switch KeyInput.classify(stroke) {
        case .reset: detector.reset()
        case .deleteBackward: detector.deleteBackward()
        case .unknown: detector.interrupt()
        case .text(let text):
            if let abbreviation = detector.type(text), let frontmost, let focused {
                detector.reset()
                expand(
                    abbreviation, into: frontmost, focusedProcessID: focused.processID,
                    inputCount: inputCount)
            }
        }
        cancelIdleReset?()
        cancelIdleReset = scheduleIdleReset(Self.typingPause) { [weak self] in self?.clear() }
        watchSecureInput()
    }

    /// Secure input keeps key presses from the tap, so it can come and go without any event.
    /// While text is buffered it has to be looked up.
    private func watchSecureInput() {
        guard cancelSecureInputCheck == nil, !detector.buffer.isEmpty else { return }
        cancelSecureInputCheck = scheduleSecureInputCheck(Self.secureInputCheckInterval) {
            [weak self] in
            guard let self else { return }
            cancelSecureInputCheck = nil
            if system.isSecureInputEnabled { clear() } else { watchSecureInput() }
        }
    }

    /// An unknown frontmost or focused app counts as excluded: it could be an excluded one.
    private func isExcluded(frontmost: PasteTarget?, focused: PasteTarget?) -> Bool {
        guard let frontmost, let focused else { return true }
        return control.isExcluded(frontmost.bundleID) || control.isExcluded(focused.bundleID)
    }

    /// Typing or clicking in the target app moves the cursor away from the abbreviation.
    private func disturbReplacement() {
        guard let target = replacement?.target,
            system.frontmostApp?.processID == target.processID
        else { return }
        replacement?.isDisturbed = true
    }

    // MARK: - Replacing

    private func expand(
        _ abbreviation: String, into target: PasteTarget, focusedProcessID: Int32,
        inputCount: UInt32
    ) {
        // Replace only where the focused element is known not to be a secure field.
        guard !isReplacing, system.isSecureFieldFocused == false else { return }
        let content: ExpansionContent?
        do {
            content = try store.content(for: abbreviation)
        } catch {
            onError(error)
            return
        }
        switch content {
        case nil:
            return
        case .snippet(let text):
            begin(
                abbreviation, into: target, focusedProcessID: focusedProcessID,
                inputCount: inputCount)
            paste(text, into: target)
        case .template(let name, let body):
            let fields = TemplateParser.fields(of: body)
            if fields.isEmpty {
                begin(
                    abbreviation, into: target, focusedProcessID: focusedProcessID,
                    inputCount: inputCount)
                paste(TemplateParser.render(body, values: [:]), into: target)
                return
            }
            // Closing the form would paste into the app behind another app's panel.
            guard focusedProcessID == target.processID else { return }
            begin(
                abbreviation, into: target, focusedProcessID: focusedProcessID,
                inputCount: inputCount)
            runLater { [weak self] in
                self?.askThenPaste(name: name, body: body, fields: fields, into: target)
            }
        }
    }

    private func askThenPaste(
        name: String, body: String, fields: [TemplateField], into target: PasteTarget
    ) {
        // Typed on before the form could open: it would only abort after being filled in.
        guard let replacement, !replacement.isDisturbed,
            system.inputEventCount == replacement.inputCount
        else {
            finish()
            onFailure()
            return
        }
        guard let values = askFields(name, fields) else { return finish() }
        // What was typed into the form is not input into the target.
        self.replacement?.inputCount = system.inputEventCount
        paste(TemplateParser.render(body, values: values), into: target, onAbort: onFailure)
    }

    private func begin(
        _ abbreviation: String, into target: PasteTarget, focusedProcessID: Int32,
        inputCount: UInt32
    ) {
        isReplacing = true
        replacement = Replacement(
            abbreviation: abbreviation, target: target, focusedProcessID: focusedProcessID,
            inputCount: inputCount)
    }

    private func finish() {
        replacement = nil
        isReplacing = false
    }

    private func paste(
        _ text: String, into target: PasteTarget, onAbort: @escaping @MainActor () -> Void = {}
    ) {
        pendingReplacement = Task { [weak self, coordinator] in
            let replaced = await coordinator.replace(with: text, into: target) {
                self?.deleteAbbreviation() ?? false
            }
            self?.finish()
            if !replaced { onAbort() }
        }
    }

    /// Checks everything once more right before deleting, then sends the backspaces. The input
    /// count is compared last, so that input during the other checks counts as well.
    private func deleteAbbreviation() -> Bool {
        guard let replacement, !replacement.isDisturbed, control.isEnabled, hasPermissions,
            !system.isSecureInputEnabled, system.isSecureFieldFocused == false,
            system.frontmostApp?.processID == replacement.target.processID,
            system.focusedApp?.processID == replacement.focusedProcessID,
            !isExcluded(frontmost: system.frontmostApp, focused: system.focusedApp),
            system.inputEventCount == replacement.inputCount
        else { return false }
        system.sendBackspaces(replacement.abbreviation.count)
        // The backspaces are on their way: later input no longer matters.
        self.replacement = nil
        return true
    }
}
