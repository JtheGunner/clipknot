import AppKit
import ClipKnotCore
import Observation
import os

/// The state of the settings area. The controls from `SettingsServices` stay the source of truth;
/// the model mirrors them for the view and routes every change through them, so the palette and
/// the capture see a change at once.
@MainActor @Observable
public final class SettingsModel {
    nonisolated static let logger = Logger(subsystem: "li.wuermli.clipknot", category: "settings")

    public struct IgnoredApp: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
    }

    /// A retention period that would delete entries and waits for the user's confirmation.
    public struct RetentionPrompt: Equatable, Sendable {
        public let period: RetentionPeriod
        public let affected: Int
    }

    public enum BackfillState: Equatable, Sendable {
        case idle
        case running
        case finished(String)
    }

    /// The check for stored value remainders and their cleaning.
    public enum RemainderCleanupState: Equatable, Sendable {
        case idle
        case running
        case finished(String)
    }

    public static let minimumLengthPresets = [1, 2, 5, 10]
    public static let maximumLengthPresets = [10_000, 100_000, 1_000_000]
    public static let maximumImageMegabytePresets = [1, 5, 10, 50]
    public static let retentionTitles: [(period: RetentionPeriod, title: String)] = [
        (.forever, String(localized: "Forever")), (.days30, String(localized: "30 days")),
        (.days90, String(localized: "90 days")),
        (.days365, String(localized: "365 days")),
    ]
    static let maximumRules = CaptureControl.maximumPatterns

    let services: SettingsServices
    let bitwarden: BitwardenSettingsModel

    /// The language chosen for the next launch.
    public private(set) var language = AppLanguage.system
    /// Whether the chosen language differs from the one this launch runs in.
    public private(set) var needsRelaunch = false
    private let launchLanguage: AppLanguage
    public private(set) var isPaused = false
    public private(set) var launchesAtLogin = false
    public private(set) var launchMessage: String?
    public private(set) var restoresClipboard = false
    public private(set) var suggestsNextPaste = true
    public private(set) var recognisesImageText = false
    public private(set) var capturesSnippets = false
    public private(set) var notifiesOnCopy = true
    /// Nil until the system answered, or when it cannot be asked.
    public private(set) var notificationPermission: NotificationPermission?
    public private(set) var isScriptInterfaceOn = false
    /// Why the scriptable interface is switched on but not listening; nil when all is well.
    public private(set) var scriptInterfaceProblem: String?
    public private(set) var enabledModules = Set(AppModule.allCases)
    public private(set) var trimsWhitespace = true
    public private(set) var minimumLength = 2
    public private(set) var maximumLength = 1_000_000
    public private(set) var maximumImageBytes = 0
    public private(set) var retention = RetentionPeriod.forever
    public private(set) var ignoredApps: [IgnoredApp] = []
    public private(set) var patterns: [String] = []
    public private(set) var exceptions: [SecretException] = []
    public private(set) var expandsAbbreviations = false
    public private(set) var expansionExcludedApps: [IgnoredApp] = []
    public private(set) var inputMonitoringGranted = false
    public private(set) var expansionAccessibilityGranted = false
    public private(set) var isSafePasteEnabled = false
    public private(set) var isSafePasteKeyTapRunning = false
    public private(set) var safePasteShortcuts: [ShortcutAction: String] = [:]
    public private(set) var queueCount = 0
    public private(set) var isSequenceMode = false
    public private(set) var readsSafari = true
    public private(set) var pasteboardHint: String?
    public private(set) var accessibilityGranted = false
    public private(set) var automationTitle = ""
    public private(set) var appearance = AppearanceSettings.standard

    /// Shown at the top of the area until the next successful change.
    public private(set) var message: String?
    /// Why the last content rule was refused.
    public private(set) var ruleMessage: String?
    public private(set) var retentionPrompt: RetentionPrompt?
    public private(set) var backfill = BackfillState.idle

    public private(set) var remainderCleanup = RemainderCleanupState.idle
    /// How many snippets hold a remainder, while the cleaning waits for the user's confirmation.
    public private(set) var remainderPrompt: Int?
    /// The places that may be a remainder or ordinary text, while the user decides about them.
    public private(set) var remainderReview: RemainderReview?
    /// False once the area was left: what runs then ends without asking anything.
    private var asksAboutRemainders = true

    /// The running check or cleaning; tests wait for it.
    var remainderTask: Task<Void, Never>?
    private var hasAskedForAccessibility = false
    private var hasAskedForInputMonitoring = false
    private var hasAskedForExpansionAccessibility = false
    /// The running backfill; tests wait for it.
    var backfillTask: Task<Void, Never>?
    /// The running read of the notification permission; tests wait for it.
    var notificationPermissionTask: Task<Void, Never>?

    public init(services: SettingsServices) {
        self.services = services
        launchLanguage = AppLanguage.stored(in: services.defaults)
        bitwarden = BitwardenSettingsModel(services: services)
        refresh()
        refreshPermissions()
    }

    // MARK: - Reading

    /// Reads every preference from its control.
    public func refresh() {
        language = AppLanguage.stored(in: services.defaults)
        needsRelaunch = language != launchLanguage
        isPaused = services.capture.isPaused
        launchesAtLogin = services.launchAtLogin?.isEnabled ?? false
        launchMessage = services.launchAtLogin?.errorMessage
        restoresClipboard = services.paste.restoresClipboard
        suggestsNextPaste = services.paste.suggestsNextPaste
        recognisesImageText = services.imageText.isEnabled()
        capturesSnippets = services.snippetCapture.isChosen
        notifiesOnCopy = services.copyNotification.isOn
        isScriptInterfaceOn = services.scriptInterface.isOn()
        scriptInterfaceProblem = isScriptInterfaceOn ? services.scriptInterface.problem() : nil
        enabledModules = Set(AppModule.allCases.filter { services.modules.isEnabled($0) })
        trimsWhitespace = services.limits.trimsWhitespace
        minimumLength = services.limits.minimumLength
        maximumLength = services.limits.maximumLength
        maximumImageBytes = services.limits.maximumImageBytes
        retention = services.retention.period
        let rules = services.capture.rules
        let names = Self.appNames
        ignoredApps = rules.apps.sorted().map { IgnoredApp(id: $0, name: names.name(for: $0)) }
        patterns = rules.patterns
        expandsAbbreviations = services.expansion.isEnabled
        expansionExcludedApps = services.expansion.excludedApps
            .map { IgnoredApp(id: $0, name: names.name(for: $0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        exceptions = (try? services.secrets?.exceptions()) ?? []
        isSafePasteEnabled = services.safePaste.control.isEnabled
        isSafePasteKeyTapRunning = services.safePaste.isKeyTapRunning()
        // Read with the tap: a row must not combine its state with an older grant.
        readKeyboardGrants()
        safePasteShortcuts = ShortcutAction.ofSafePaste.reduce(into: [:]) {
            $0[$1] = services.safePaste.shortcut($1)
        }
        queueCount = services.queue.count
        isSequenceMode = services.queue.isSequenceMode
        readsSafari = services.defaults.object(forKey: services.readsSafariKey) as? Bool ?? true
        pasteboardHint = services.pasteboardAccess.current().hint
        appearance = services.appearance.current()
    }

    /// The permission checks ask the system, so they run on appearing and when the app comes back
    /// to the front, not on every refresh.
    public func refreshPermissions() {
        let status = services.systemContext.permissionStatus
        accessibilityGranted = status.accessibilityGranted
        automationTitle = Self.automationTitle(status.automation)
        readKeyboardGrants()
        readNotificationPermission()
    }

    /// The two permissions for reading keys. Asking is cheap, unlike for the others.
    private func readKeyboardGrants() {
        inputMonitoringGranted = services.expansionAccess.isInputMonitoringGranted()
        expansionAccessibilityGranted = services.expansionAccess.isAccessibilityGranted()
    }

    private func readNotificationPermission(
        after request: @escaping @Sendable () async -> Void = {}
    ) {
        let current = services.notificationPermission.current
        notificationPermissionTask?.cancel()
        notificationPermissionTask = Task { [weak self] in
            await request()
            let permission = await current()
            guard !Task.isCancelled else { return }
            self?.notificationPermission = permission
        }
    }

    static func notificationTitle(_ permission: NotificationPermission) -> String {
        switch permission {
        case .allowed: String(localized: "Allowed")
        case .denied: String(localized: "Not allowed: open System Settings …")
        case .notAsked: String(localized: "Not allowed yet: allow notifications …")
        }
    }

    static func automationTitle(_ states: [String: AutomationState]) -> String {
        if states.isEmpty { return String(localized: "Not allowed: allow automation …") }
        if states.values.contains(.denied) {
            return String(localized: "Not allowed: open System Settings …")
        }
        if states.values.contains(.notAsked) {
            return String(localized: "Not allowed yet: allow automation …")
        }
        return String(localized: "Allowed")
    }

    /// Names installed apps the way Finder shows them, without the `.app` suffix.
    private static let appNames = AppNameResolver { bundleID in
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            FileManager.default.displayName(atPath: $0.path)
                .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
        }
    }

    // MARK: - Writing

    private func perform(_ change: () throws -> Void) {
        do {
            try change()
            message = nil
        } catch {
            Self.logger.error(
                "Saving a setting failed: \(String(describing: error), privacy: .public)")
            message = String(localized: "The setting could not be saved.")
        }
        refresh()
    }

    /// Keeps the language for the next launch. The texts change only then, so the model says
    /// whether the app has to start anew.
    public func setLanguage(_ value: AppLanguage) {
        value.store(in: services.defaults)
        language = value
        needsRelaunch = value != launchLanguage
    }

    /// Starts the app anew in the chosen language.
    public func relaunch() {
        services.onRelaunch()
    }

    public func setPaused(_ value: Bool) {
        perform { try services.capture.setPaused(value) }
        services.onPauseChanged()
    }

    public func toggleLaunchAtLogin() {
        services.launchAtLogin?.toggle()
        refresh()
    }

    public func setRestoresClipboard(_ value: Bool) {
        perform { try services.paste.setRestoresClipboard(value) }
    }

    public func setSuggestsNextPaste(_ value: Bool) {
        perform { try services.paste.setSuggestsNextPaste(value) }
    }

    public func setRecognisesImageText(_ value: Bool) {
        perform {
            try services.imageText.setEnabled(value)
            if value { services.onImageTextEnabled() }
        }
    }

    /// Switches a module on or off. Its data stays; the module only disappears from the app.
    public func setModule(_ module: AppModule, enabled: Bool) {
        perform { try services.modules.setEnabled(enabled, for: module) }
    }

    /// Switches the scriptable interface on or off. The app starts or stops the socket server.
    public func setScriptInterface(_ on: Bool) {
        perform { try services.scriptInterface.setOn(on) }
    }

    public func setCapturesSnippets(_ value: Bool) {
        perform { try services.snippetCapture.setEnabled(value) }
    }

    public func setNotifiesOnCopy(_ value: Bool) {
        perform { try services.copyNotification.setOn(value) }
    }

    public func setTrimsWhitespace(_ value: Bool) {
        perform { try services.limits.setTrimsWhitespace(value) }
    }

    public func setMinimumLength(_ value: Int) {
        perform { try services.limits.setMinimumLength(value) }
    }

    public func setMaximumLength(_ value: Int) {
        perform { try services.limits.setMaximumLength(value) }
    }

    public func setMaximumImageBytes(_ value: Int) {
        perform { try services.limits.setMaximumImageBytes(value) }
    }

    public func setReadsSafari(_ value: Bool) {
        services.defaults.set(value, forKey: services.readsSafariKey)
        refresh()
    }

    /// The presets plus the saved value, when it is none of them.
    public static func choices(_ presets: [Int], including current: Int) -> [Int] {
        presets.contains(current) ? presets : (presets + [current]).sorted()
    }

    // MARK: - Retention

    /// Saves the period; one that would delete entries waits for `confirmRetention()`.
    public func chooseRetention(_ period: RetentionPeriod) {
        do {
            switch try services.retention.choose(period) {
            case .applied:
                message = nil
            case .needsConfirmation(let affected):
                retentionPrompt = RetentionPrompt(period: period, affected: affected)
            }
        } catch {
            Self.logger.error(
                "Choosing retention failed: \(String(describing: error), privacy: .public)")
            message = String(localized: "The setting could not be saved.")
        }
        refresh()
    }

    public func confirmRetention() {
        guard let prompt = retentionPrompt else { return }
        retentionPrompt = nil
        perform { try services.retention.confirm(prompt.period) }
    }

    public func cancelRetention() {
        retentionPrompt = nil
        refresh()
    }

    public static func title(of period: RetentionPeriod) -> String {
        retentionTitles.first { $0.period == period }?.title ?? period.rawValue
    }

    // MARK: - Ignoring

    /// Running apps that can be ignored: regular apps other than ClipKnot and the ones listed.
    public func ignorableApps() -> [IgnoredApp] {
        Self.runningApps(without: ignoredApps)
    }

    private static func runningApps(without list: [IgnoredApp]) -> [IgnoredApp] {
        let listed = Set(list.map(\.id))
        let own = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> IgnoredApp? in
                guard let id = app.bundleIdentifier, id != own, !listed.contains(id) else {
                    return nil
                }
                return IgnoredApp(id: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func ignoreApp(_ bundleID: String) {
        perform { try services.capture.addIgnoredApp(bundleID) }
    }

    public func stopIgnoringApp(_ bundleID: String) {
        perform { try services.capture.removeIgnoredApp(bundleID) }
    }

    /// Adds a content rule; returns whether it was taken, so the view can clear its field.
    @discardableResult
    public func addRule(_ pattern: String) -> Bool {
        do {
            try services.capture.addPattern(pattern)
            ruleMessage = nil
            refresh()
            return true
        } catch let error as CaptureControlError {
            ruleMessage = Self.describe(error)
        } catch {
            Self.logger.error(
                "Saving a rule failed: \(String(describing: error), privacy: .public)")
            ruleMessage = String(localized: "The rule could not be saved.")
        }
        return false
    }

    public func removeRule(_ pattern: String) {
        perform { try services.capture.removePattern(pattern) }
    }

    static func describe(_ error: CaptureControlError) -> String {
        switch error {
        case .invalidPattern: String(localized: "The regular expression is invalid.")
        case .patternTooLong: String(localized: "The expression is too long.")
        case .patternTooSlow: String(localized: "The expression is too slow on normal text.")
        case .tooManyPatterns: String(localized: "At most \(maximumRules) rules are possible.")
        default: String(localized: "The rule could not be saved.")
        }
    }

    // MARK: - Safe paste

    public var isSafePasteKeyTapSupported: Bool { services.safePaste.isKeyTapSupported }

    /// Switches safe paste on or off. Only switching it on asks for the permission.
    public func setSafePaste(_ value: Bool) {
        perform { try services.safePaste.control.setEnabled(value) }
        guard value, isSafePasteEnabled, isSafePasteKeyTapSupported else { return }
        switch safePasteReadiness {
        case .nothingReplaced: askForSafePasteAccessibility()
        case .needsInputMonitoring: askForInputMonitoring()
        case .held, .needsRestart: break
        }
    }

    public var safePasteReadiness: SafePasteReadiness {
        SafePasteReadiness(
            isKeyTapRunning: isSafePasteKeyTapRunning,
            isAccessibilityGranted: expansionAccessibilityGranted,
            isInputMonitoringGranted: inputMonitoringGranted)
    }

    /// Older systems hold the key back without Input Monitoring; there a missing grant is no news.
    public var showsSafePasteInputMonitoring: Bool {
        inputMonitoringGranted || !isSafePasteKeyTapRunning
    }

    public func askForSafePasteAccessibility() {
        services.safePaste.requestAccessibility()
    }

    // MARK: - Abbreviation expansion

    public var canExpandAbbreviations: Bool { services.expansionAccess.isSupported }

    /// Switches the expansion on or off. Only switching it on asks for the permissions.
    public func setExpandsAbbreviations(_ value: Bool) {
        guard services.expansion.isReadable else {
            message =
                String(
                    localized:
                        "The stored settings of the abbreviation expansion could not be read. It stays switched off."
                )
            return
        }
        perform { try services.expansion.setEnabled(value) }
        guard value, expandsAbbreviations, canExpandAbbreviations else { return }
        refreshPermissions()
        if !inputMonitoringGranted { askForInputMonitoring() }
        if !expansionAccessibilityGranted { askForExpansionAccessibility() }
    }

    /// The first request shows the system dialog; later ones open the settings pane as well.
    public func askForInputMonitoring() {
        services.expansionAccess.requestInputMonitoring()
        if hasAskedForInputMonitoring {
            services.expansionAccess.openPrivacyPane("Privacy_ListenEvent")
        }
        hasAskedForInputMonitoring = true
        refreshPermissions()
    }

    public func askForExpansionAccessibility() {
        services.expansionAccess.requestAccessibility()
        if hasAskedForExpansionAccessibility {
            services.expansionAccess.openPrivacyPane("Privacy_Accessibility")
        }
        hasAskedForExpansionAccessibility = true
        refreshPermissions()
    }

    public func excludableFromExpansion() -> [IgnoredApp] {
        Self.runningApps(without: expansionExcludedApps)
    }

    public func excludeFromExpansion(_ bundleID: String) {
        perform { try services.expansion.addExcludedApp(bundleID) }
    }

    public func includeInExpansion(_ bundleID: String) {
        perform { try services.expansion.removeExcludedApp(bundleID) }
    }

    // MARK: - Secrets

    /// Declares `text` "not a secret". Returns whether it was added; an empty or known text is
    /// reported in `message`.
    @discardableResult
    public func addException(text: String) -> Bool {
        guard let secrets = services.secrets else { return false }
        do {
            guard try secrets.addException(text: text) else {
                message = String(localized: "The text is empty or already an exception.")
                return false
            }
            message = nil
        } catch {
            Self.logger.error(
                "Adding an exception failed: \(String(describing: error), privacy: .public)")
            message = String(localized: "The exception could not be saved.")
            refresh()
            return false
        }
        refresh()
        return true
    }

    public func removeException(_ id: Int64) {
        perform { try services.secrets?.removeException(id: id) }
    }

    // MARK: - Queue

    public func setSequenceMode(_ value: Bool) {
        services.queue.setSequenceMode(value)
        refresh()
    }

    public func clearQueue() {
        services.queue.clear()
        refresh()
    }

    public func showQueue() {
        services.onShowQueue()
    }

    public func showPalette() {
        services.onShowPalette()
    }

    public func showShortcuts() {
        services.onShowShortcuts()
    }

    public func showFilterEditor() {
        services.onShowFilterEditor()
    }

    // MARK: - Appearance

    public func setAppearance(_ settings: AppearanceSettings) {
        perform { try services.appearance.update(settings) }
    }

    public func resetAppearance() {
        setAppearance(.standard)
    }

    // MARK: - Snippets from the clipboard history

    public var canBackfillSnippets: Bool { services.promoter != nil && backfill != .running }

    /// Reads the whole clipboard history off the main thread and reports counts only.
    public func startBackfill() {
        guard let promoter = services.promoter, backfill != .running else { return }
        backfill = .running
        backfillTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try promoter.backfill() }
            }.value
            self?.finishBackfill(result)
        }
    }

    private func finishBackfill(_ result: Result<BackfillReport, Error>) {
        switch result {
        case .success(let report):
            backfill = .finished(
                String(
                    localized:
                        "\(report.examined) entries checked, \(report.added) new snippets adopted.")
            )
        case .failure(let error):
            Self.logger.error(
                "Snippet backfill failed: \(String(describing: error), privacy: .public)")
            backfill = .finished(
                String(
                    localized:
                        "Adopting failed. Entries that were already adopted are kept; running it again continues."
                )
            )
        }
    }

    // MARK: - Stored value remainders

    public var canCleanRemainders: Bool {
        services.snippets != nil && remainderCleanup != .running
    }

    /// What a check found. Unclear places are only looked for when there is no clear remainder;
    /// otherwise that is done after the cleaning.
    private enum RemainderFinding: Sendable {
        case clear(Int)
        case unclear([UnclearRemainder])
    }

    private struct RemainderCleaning: Sendable {
        let report: SnippetRemainderReport
        let unclear: Result<[UnclearRemainder], Error>
    }

    /// Looks for remainders off the main thread. Nothing is changed: for clear ones
    /// `remainderPrompt` asks for confirmation, for unclear ones `remainderReview` for a decision.
    public func startRemainderCheck() {
        guard let snippets = services.snippets, remainderCleanup != .running else { return }
        remainderCleanup = .running
        remainderPrompt = nil
        remainderReview = nil
        asksAboutRemainders = true
        remainderTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws -> RemainderFinding in
                    let anonymizer = SnippetAnonymizer()
                    let affected = try snippets.countSnippetsWithRemainders(using: anonymizer)
                    guard affected == 0 else { return .clear(affected) }
                    return .unclear(try snippets.unclearRemainders(using: anonymizer))
                }
            }.value
            self?.finishRemainderCheck(result)
        }
    }

    /// Cleans the clear remainders and then asks about the unclear places, if there are any.
    public func confirmRemainderCleanup() {
        guard let snippets = services.snippets, remainderPrompt != nil,
            remainderCleanup != .running
        else { return }
        remainderPrompt = nil
        remainderCleanup = .running
        remainderTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws -> RemainderCleaning in
                    let anonymizer = SnippetAnonymizer()
                    let report = try snippets.removeRemainders(using: anonymizer)
                    return RemainderCleaning(
                        report: report,
                        unclear: Result { try snippets.unclearRemainders(using: anonymizer) })
                }
            }.value
            self?.finishRemainderCleanup(result)
        }
    }

    public func cancelRemainderCleanup() {
        remainderPrompt = nil
    }

    /// Cleans the places the user chose and reports the others as open.
    public func applyRemainderReview() {
        guard let snippets = services.snippets, let review = remainderReview else { return }
        let (places, chosen, earlier) = (review.places, review.cleanedIDs, review.earlierResult)
        remainderReview = nil
        remainderCleanup = .running
        remainderTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try snippets.resolveUnclearRemainders(places, cleaning: chosen) }
            }.value
            self?.finishRemainderReview(result, after: earlier)
        }
    }

    /// Changes nothing; every place stays open.
    public func cancelRemainderReview() {
        guard let review = remainderReview else { return }
        remainderReview = nil
        leaveOpen(review.places, after: review.earlierResult)
    }

    /// Ends the flow when the area is left. A cleaning that runs is finished.
    public func leaveRemainderCleanup() {
        asksAboutRemainders = false
        cancelRemainderCleanup()
        cancelRemainderReview()
    }

    static func describe(_ report: SnippetRemainderReport) -> String {
        let cleaned = String(localized: "Cleaned snippets: \(report.cleaned).")
        guard report.needingReview > 0 else { return cleaned }
        return cleaned
            + String(
                localized:
                    " To check manually: \(report.needingReview) (cleaned, the text would exist twice)."
            )
    }

    static func describe(_ report: UnclearRemainderReport) -> String {
        let result = String(
            localized: "Unclear places: \(report.cleaned) cleaned, \(report.open) open.")
        guard report.needingReview > 0 else { return result }
        return result
            + String(
                localized:
                    " To check manually: \(report.needingReview) (cleaned, the text would exist twice)."
            )
    }

    private func finishRemainderCheck(_ result: Result<RemainderFinding, Error>) {
        switch result {
        case .success(.clear(let affected)):
            remainderCleanup = .idle
            if asksAboutRemainders { remainderPrompt = affected }
        case .success(.unclear(let places)) where places.isEmpty:
            remainderCleanup = .finished(String(localized: "No remnants found."))
        case .success(.unclear(let places)):
            review(places, after: nil)
        case .failure(let error):
            Self.logger.error(
                "Checking snippets for remainders failed: \(String(describing: error), privacy: .public)"
            )
            remainderCleanup = .finished(String(localized: "The check failed."))
        }
    }

    private func finishRemainderCleanup(_ result: Result<RemainderCleaning, Error>) {
        switch result {
        case .success(let cleaning):
            let cleaned = Self.describe(cleaning.report)
            switch cleaning.unclear {
            case .success(let places) where places.isEmpty: remainderCleanup = .finished(cleaned)
            case .success(let places): review(places, after: cleaned)
            case .failure(let error):
                Self.logger.error(
                    "Checking for unclear remainders failed: \(String(describing: error), privacy: .public)"
                )
                remainderCleanup = .finished(
                    cleaned + " " + String(localized: "The check for unclear places failed."))
            }
        case .failure(let error):
            Self.logger.error(
                "Cleaning snippet remainders failed: \(String(describing: error), privacy: .public)"
            )
            remainderCleanup = .finished(
                String(localized: "The cleanup failed. Nothing was changed."))
        }
    }

    private func review(_ places: [UnclearRemainder], after earlier: String?) {
        guard asksAboutRemainders else { return leaveOpen(places, after: earlier) }
        remainderCleanup = .idle
        remainderReview = RemainderReview(places: places, earlierResult: earlier)
    }

    private func leaveOpen(_ places: [UnclearRemainder], after earlier: String?) {
        let report = UnclearRemainderReport(cleaned: 0, open: places.count, needingReview: 0)
        remainderCleanup = .finished(Self.joined(earlier, Self.describe(report)))
    }

    private func finishRemainderReview(
        _ result: Result<UnclearRemainderReport, Error>, after earlier: String?
    ) {
        switch result {
        case .success(let report):
            remainderCleanup = .finished(Self.joined(earlier, Self.describe(report)))
        case .failure(let error):
            Self.logger.error(
                "Cleaning unclear remainders failed: \(String(describing: error), privacy: .public)"
            )
            remainderCleanup = .finished(
                Self.joined(
                    earlier,
                    String(localized: "The unclear places could not be cleaned and are unchanged."))
            )
        }
    }

    private static func joined(_ earlier: String?, _ result: String) -> String {
        [earlier, result].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: - System permissions

    public func askForAccessibility() {
        // Asking lists the app under Accessibility, which a reset of the permission removes. The
        // system dialog comes first; clicks after it open the settings pane as well.
        _ = SystemContext.requestAccessibility()
        if hasAskedForAccessibility { Self.openPrivacyPane("Privacy_Accessibility") }
        hasAskedForAccessibility = true
    }

    public func askForAutomation() {
        Task.detached(priority: .userInitiated) {
            let states = SystemContext.requestAutomation()
            if states.isEmpty || states.values.contains(.denied) {
                await MainActor.run { Self.openPrivacyPane("Privacy_Automation") }
            }
            await MainActor.run { [weak self] in self?.refreshPermissions() }
        }
    }

    /// Asks the system once; after an answer only System Settings can change it.
    public func askForNotifications() {
        guard notificationPermission == .notAsked else {
            let id = Bundle.main.bundleIdentifier ?? AppInfo.bundleIdentifier
            let address =
                "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)"
            if let url = URL(string: address) { NSWorkspace.shared.open(url) }
            return
        }
        readNotificationPermission(after: services.notificationPermission.request)
    }

    public func openPasteboardSettings() {
        Self.openPrivacyPane("Privacy_Pasteboard")
    }

    private static func openPrivacyPane(_ pane: String) {
        let address = "x-apple.systempreferences:com.apple.preference.security?\(pane)"
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
