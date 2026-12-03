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

    /// Schedules an action and returns what cancels it.
    public typealias Scheduler =
        @MainActor (Duration, @escaping @MainActor () -> Void) -> @MainActor () -> Void

    /// A replacement under way, from the match until the backspaces are sent. `isDisturbed`
    /// becomes true when something is typed or clicked in the target app meanwhile, also while
    /// the template form is open.
    private struct Replacement {
        let abbreviation: String
        let target: PasteTarget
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
    private let onFailure: @MainActor () -> Void
    private let onError: @MainActor (Error) -> Void

    private var detector = AbbreviationDetector()
    /// The apps the buffered text was typed into.
    private var typingContext: [Int32?] = []
    private var cancelIdleReset: (@MainActor () -> Void)?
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
        runLater: @escaping @MainActor (@escaping @MainActor () -> Void) -> Void,
        scheduleIdleReset: @escaping Scheduler = TextExpander.sleepThenRun,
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
        self.onFailure = onFailure
        self.onError = onError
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
    }

    private func stop() {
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
            if let abbreviation = detector.type(text), let frontmost {
                detector.reset()
                expand(
                    abbreviation, into: frontmost,
                    isPanel: focused.map { $0.processID != frontmost.processID } ?? false)
            }
        }
        cancelIdleReset?()
        cancelIdleReset = scheduleIdleReset(Self.typingPause) { [weak self] in self?.clear() }
    }

    private func isExcluded(frontmost: PasteTarget?, focused: PasteTarget?) -> Bool {
        guard let frontmost, !control.isExcluded(frontmost.bundleID) else { return true }
        guard let focused else { return false }
        return control.isExcluded(focused.bundleID)
    }

    /// Typing or clicking in the target app moves the cursor away from the abbreviation.
    private func disturbReplacement() {
        guard let target = replacement?.target,
            system.frontmostApp?.processID == target.processID
        else { return }
        replacement?.isDisturbed = true
    }

    // MARK: - Replacing

    private func expand(_ abbreviation: String, into target: PasteTarget, isPanel: Bool) {
        guard !isReplacing, !system.isSecureFieldFocused else { return }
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
            begin(abbreviation, into: target)
            paste(text, into: target)
        case .template(let name, let body):
            let fields = TemplateParser.fields(of: body)
            if fields.isEmpty {
                begin(abbreviation, into: target)
                paste(TemplateParser.render(body, values: [:]), into: target)
                return
            }
            // Closing the form would paste into the app behind another app's panel.
            guard !isPanel else { return }
            begin(abbreviation, into: target)
            runLater { [weak self] in
                guard let self else { return }
                guard let values = self.askFields(name, fields) else { return self.finish() }
                self.paste(
                    TemplateParser.render(body, values: values), into: target,
                    onAbort: self.onFailure)
            }
        }
    }

    private func begin(_ abbreviation: String, into target: PasteTarget) {
        isReplacing = true
        replacement = Replacement(abbreviation: abbreviation, target: target)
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

    /// Checks everything once more right before deleting, then sends the backspaces.
    private func deleteAbbreviation() -> Bool {
        guard let replacement, !replacement.isDisturbed, control.isEnabled, hasPermissions,
            !system.isSecureInputEnabled, !system.isSecureFieldFocused,
            system.frontmostApp?.processID == replacement.target.processID,
            !isExcluded(frontmost: system.frontmostApp, focused: system.focusedApp)
        else { return false }
        system.sendBackspaces(replacement.abbreviation.count)
        // The backspaces are on their way: later input no longer matters.
        self.replacement = nil
        return true
    }
}
