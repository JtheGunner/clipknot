import Foundation

/// The system calls behind the reading of a target, replaceable in tests.
public struct SafePasteTargetSource: Sendable {
    public struct App: Sendable, Equatable {
        public let bundleID: String?
        public let processID: Int32

        public init(bundleID: String?, processID: Int32) {
            self.bundleID = bundleID
            self.processID = processID
        }
    }

    /// Whether the system lets ClipKnot see where the keyboard is. Without that every place gets the
    /// original: placeholders in the wrong place would be a nuisance all day.
    public var isAllowed: @Sendable () -> Bool
    public var frontmostApp: @Sendable () -> App?
    /// The app that has the keyboard, which for a floating panel is not the frontmost one. Nil
    /// when unknown.
    public var focusedApp: @Sendable () -> App?
    public var windowTitle: @Sendable (Int32) -> String?
    /// The addresses of the page with the keyboard and of the pages around it, from the inside out,
    /// as Accessibility tells them. Empty when it does not.
    public var pageAddresses: @Sendable (Int32) -> [String]
    /// Address of the front tab; nil when the app is no browser or does not tell.
    public var browserAddress: @Sendable (_ bundleID: String) -> String?
    /// The programs in the foreground of the terminals of a process.
    public var processes: @Sendable (Int32) -> [String]
    /// Whether the keyboard is in the text window of an editor, see `SafePasteEditorFocus`.
    /// Nil when the app does not say.
    public var isInTextWindow: @Sendable (Int32) -> Bool?
    /// Whether the keyboard is in the address bar of a browser.
    public var isInAddressBar: @Sendable (Int32) -> Bool

    public init(
        isAllowed: @escaping @Sendable () -> Bool = { true },
        frontmostApp: @escaping @Sendable () -> App?,
        focusedApp: @escaping @Sendable () -> App? = { nil },
        windowTitle: @escaping @Sendable (Int32) -> String? = { _ in nil },
        pageAddresses: @escaping @Sendable (Int32) -> [String] = { _ in [] },
        browserAddress: @escaping @Sendable (String) -> String? = { _ in nil },
        processes: @escaping @Sendable (Int32) -> [String] = { _ in [] },
        isInTextWindow: @escaping @Sendable (Int32) -> Bool? = { _ in nil },
        isInAddressBar: @escaping @Sendable (Int32) -> Bool = { _ in false }
    ) {
        self.isAllowed = isAllowed
        self.frontmostApp = frontmostApp
        self.focusedApp = focusedApp
        self.windowTitle = windowTitle
        self.pageAddresses = pageAddresses
        self.browserAddress = browserAddress
        self.processes = processes
        self.isInTextWindow = isInTextWindow
        self.isInAddressBar = isInAddressBar
    }
}

/// Finds out what is in front and what that means. Answers are kept for a moment, because asking a
/// browser costs an Apple Event. Used from one serial queue.
public final class SafePasteTargetReader: @unchecked Sendable {
    public typealias App = SafePasteTargetSource.App
    /// Turns what is known about a target into its rule.
    public typealias Classifier = @Sendable (SafePasteFacts) -> SafePasteTargetRule

    /// How old an answer may be while nothing visible changed.
    static let watchAge: TimeInterval = 2
    /// Without the window title nothing tells that the tab changed.
    static let blindWatchAge: TimeInterval = 0.75
    static let pasteAge: TimeInterval = 0.2

    private struct Known {
        let app: App
        let title: String?
        let isInTextWindow: Bool
        let at: TimeInterval
        let rule: SafePasteTargetRule
    }

    /// With the pause between them a fifth of a second.
    static let triesAfterChange = 10

    private let source: SafePasteTargetSource
    private let classify: Classifier
    private let now: @Sendable () -> TimeInterval
    private let pause: @Sendable () -> Void
    private var known: Known?

    public init(
        source: SafePasteTargetSource, classify: @escaping Classifier,
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        pause: @escaping @Sendable () -> Void = { Thread.sleep(forTimeInterval: 0.02) }
    ) {
        self.source = source
        self.classify = classify
        self.now = now
        self.pause = pause
    }

    public var frontmostApp: App? { source.frontmostApp() }

    /// The rule for the app in front. For a paste also the app with the keyboard counts, and the
    /// stricter of the two rules applies.
    public func current(forPaste: Bool) -> SafePasteTargetRule {
        guard source.isAllowed() else { return .other }
        guard let front = source.frontmostApp() else {
            // Between two apps; the next look knows more. A paste is not let through blindly.
            return forPaste ? .aiChat : known?.rule ?? .aiChat
        }
        let rule = self.rule(for: front, forPaste: forPaste)
        guard forPaste, let focused = source.focusedApp(), focused.processID != front.processID,
            focused.bundleID != nil
        else { return rule }
        return rule.stricter(
            with: read(
                focused, title: source.windowTitle(focused.processID),
                isInTextWindow: isInTextWindow(focused)))
    }

    public func rule(for app: App, forPaste: Bool) -> SafePasteTargetRule {
        guard source.isAllowed() else { return .other }
        let rule = ruleOfPlace(for: app, forPaste: forPaste)
        // Asked only where it changes something, so that a browser is left alone otherwise.
        if rule.protectsClips || rule.protectsAnswers,
            SafePasteTarget.hasPlainAddressBar(app: app.bundleID),
            source.isInAddressBar(app.processID)
        {
            return .other
        }
        return rule
    }

    private func ruleOfPlace(for app: App, forPaste: Bool) -> SafePasteTargetRule {
        let title = source.windowTitle(app.processID)
        // Asked every time: nothing else tells that the keyboard went from a file to the terminal.
        let isInTextWindow = isInTextWindow(app)
        if let known, known.app == app, known.title == title,
            known.isInTextWindow == isInTextWindow
        {
            let limit =
                forPaste ? Self.pasteAge : title == nil ? Self.blindWatchAge : Self.watchAge
            if now() - known.at < limit { return known.rule }
        }
        let rule = read(app, title: title, isInTextWindow: isInTextWindow)
        known = Known(
            app: app, title: title, isInTextWindow: isInTextWindow, at: now(), rule: rule)
        return rule
    }

    /// Forgets what was read, after a change of the settings.
    public func reset() { known = nil }

    private func isInTextWindow(_ app: App) -> Bool {
        guard SafePasteTarget.hasTextWindow(app: app.bundleID) else { return false }
        return answer(of: app) { source.isInTextWindow(app.processID) } ?? false
    }

    /// Asks an app that has just come to the front again while it does not answer: many need a
    /// moment. Placeholders put on the pasteboard for that moment would stay for `readingTime`.
    private func answer<T>(of app: App, _ ask: () -> T?) -> T? {
        var answer = ask()
        var tries = known?.app == app ? 0 : Self.triesAfterChange
        while answer == nil, tries > 0 {
            pause()
            answer = ask()
            tries -= 1
        }
        return answer
    }

    private func read(_ app: App, title: String?, isInTextWindow: Bool) -> SafePasteTargetRule {
        var facts = SafePasteFacts(
            bundleID: app.bundleID, title: title, isInTextWindow: isInTextWindow)
        guard SafePasteTarget.showsPages(app: app.bundleID) else {
            facts.processes = source.processes(app.processID)
            return classify(facts)
        }
        // A chat may be a page inside another one, or the side panel next to it.
        let rules = addresses(of: app).map { address in
            facts.url = address
            return classify(facts)
        }
        return rules.first(where: \.protectsClips) ?? rules.last ?? classify(facts)
    }

    private func addresses(of app: App) -> [String] {
        answer(of: app) {
            let pages = source.pageAddresses(app.processID)
            if !pages.isEmpty { return pages }
            guard let bundleID = app.bundleID, BrowserCatalog.isBrowser(bundleID) else {
                return nil
            }
            return source.browserAddress(bundleID).map { [$0] }
        } ?? []
    }
}
