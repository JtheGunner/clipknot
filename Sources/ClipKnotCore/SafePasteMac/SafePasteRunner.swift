import Foundation

/// What the user is told. Counts only, never content.
public enum SafePasteNotice: Sendable, Equatable {
    case replaced(Int)
    /// The clip, or all of it that holds a secret and no text, stays out.
    case keptOut
    /// The clip could not be read, so nothing was pasted.
    case unreadable
    /// Another app came to the front while the paste was being prepared, or it took too long.
    case notPasted
    /// The organisation does not let the original into a protected place.
    case originalForbidden
    /// An answer names placeholders that stand for nothing, and values kept out of links.
    case answer(unresolved: Int, withheld: Int)
}

/// One paste, for the log. Counts only, never content.
public struct SafePasteEvent: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case paste
        /// The user asked for the real values.
        case original
    }

    public let action: Action
    public let target: SafePasteTargetRule
    public let status: SafePasteClipboard.Status
    /// How many secrets of each kind.
    public let labels: [String: Int]
    public let reason: SafePasteAudit.Reason?
}

/// What became of the wish to paste the original.
public enum SafePasteOriginalOutcome: Sendable, Equatable {
    /// The paste may follow.
    case ready
    /// The user was told why not.
    case refused
    /// The organisation wants to know a reason first.
    case needsReason
}

/// What the menu bar shows.
public struct SafePasteState: Sendable, Equatable {
    public var isActive = false
    /// Placeholders stand in for the user's clip at the moment.
    public var isProtecting = false
    /// Secrets that wait for their placeholders to come back.
    public var secrets = 0
    /// The vault could not be read from or written to the Keychain; it lasts until the app quits.
    public var isVaultVolatile = false

    public init() {}
}

/// Runs `SafePasteClipboard` on a queue of its own: follows the app in front and the pasteboard,
/// prepares pastes, and keeps the vault. Nothing here waits on the main thread.
public final class SafePasteRunner: @unchecked Sendable {
    public struct Hooks: Sendable {
        /// Lets the clipboard history read the clip before it is replaced.
        public var willReplace: @Sendable () -> Void
        public var onNotice: @Sendable (SafePasteNotice) -> Void
        public var onEvent: @Sendable (SafePasteEvent) -> Void
        public var onState: @Sendable (SafePasteState) -> Void
        public var onError: @Sendable (Error) -> Void

        public init(
            willReplace: @escaping @Sendable () -> Void = {},
            onNotice: @escaping @Sendable (SafePasteNotice) -> Void = { _ in },
            onEvent: @escaping @Sendable (SafePasteEvent) -> Void = { _ in },
            onState: @escaping @Sendable (SafePasteState) -> Void = { _ in },
            onError: @escaping @Sendable (Error) -> Void = { _ in }
        ) {
            self.willReplace = willReplace
            self.onNotice = onNotice
            self.onEvent = onEvent
            self.onState = onState
            self.onError = onError
        }
    }

    private static let interval: DispatchTimeInterval = .milliseconds(250)
    private static let saveDelay: DispatchTimeInterval = .milliseconds(300)
    /// How long the end of the app waits for work that is under way.
    private static let stopTimeout: DispatchTimeInterval = .seconds(2)

    private let queue = DispatchQueue(label: "li.wuermli.clipknot.safe-paste", qos: .userInitiated)
    private let clipboard: SafePasteClipboard
    private let reader: SafePasteTargetReader
    private let store: any SafePasteVaultStore
    private let hooks: Hooks
    private let watches: Bool

    private let lock = NSLock()
    private var active = false
    private var published = SafePasteState()

    // Only touched on `queue`.
    private var timer: DispatchSourceTimer?
    private var lastApp: SafePasteTargetReader.App?
    private var lastRule: SafePasteTargetRule?
    private var announcesSwaps = true
    private var lastAnnounced: (clip: Int, form: SafePasteClipboard.Form)?
    private var savedVault = SafePasteVault()
    private var isSaving = false
    private var isVaultVolatile = false

    /// - Parameter watches: false leaves the timer out, for tests.
    public init(
        board: any SafePasteBoard, forms: SafePasteForms, reader: SafePasteTargetReader,
        store: any SafePasteVaultStore,
        vaultLifetime: TimeInterval = SafePasteVault.defaultLifetime, hooks: Hooks = Hooks(),
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        watches: Bool = true
    ) {
        clipboard = SafePasteClipboard(
            board: board, forms: forms, vaultLifetime: vaultLifetime, now: now,
            willReplace: hooks.willReplace)
        self.reader = reader
        self.store = store
        self.hooks = hooks
        self.watches = watches
    }

    // MARK: - Switch

    public var isActive: Bool { lock.withLock { active } }

    public func start() {
        lock.withLock { active = true }
        queue.async { [self] in
            do {
                if let vault = try store.load() {
                    clipboard.use(vault)
                    savedVault = clipboard.vault
                }
            } catch {
                isVaultVolatile = true
                hooks.onError(error)
            }
            clipboard.recover()
            advance()
            guard watches, timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(
                deadline: .now() + Self.interval, repeating: Self.interval,
                leeway: .milliseconds(50))
            timer.setEventHandler { [weak self] in self?.advance() }
            timer.resume()
            self.timer = timer
        }
    }

    /// Returns the original and keeps the vault. Waits for that, but not for ever.
    public func stop() {
        guard
            lock.withLock({ () -> Bool in
                defer { active = false }
                return active
            })
        else { return }
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            clipboard.returnOriginal()
            save()
            publish()
            done.signal()
        }
        _ = done.wait(timeout: .now() + Self.stopTimeout)
    }

    /// Another app came to the front.
    public func applicationDidChange() {
        queue.async { [self] in advance() }
    }

    /// The rules changed.
    public func rulesDidChange() {
        queue.async { [self] in
            reader.reset()
            advance()
        }
    }

    /// Whether a replacement is announced when it happens. With the key tap running it is
    /// announced with the paste instead.
    public func setAnnouncesSwaps(_ value: Bool) {
        queue.async { [self] in announcesSwaps = value }
    }

    /// Takes over the patterns and the lifetime of another policy.
    public func configure(forms: SafePasteForms, vaultLifetime: TimeInterval) {
        queue.async { [self] in
            clipboard.configure(forms: forms, vaultLifetime: vaultLifetime)
            reader.reset()
            advance()
        }
    }

    /// Forgets every secret behind a placeholder.
    public func forgetAll() {
        queue.async { [self] in
            clipboard.forgetAll()
            save()
            publish()
        }
    }

    /// Returns once everything asked for so far is done.
    func waitUntilIdle() { queue.sync {} }

    // MARK: - Following

    /// Brings the pasteboard in line with what is in front now.
    @discardableResult
    private func advance(isPaste: Bool = false) -> (SafePasteClipboard.Status, SafePasteTargetRule)?
    {
        guard isActive else { return nil }
        let app = reader.frontmostApp
        let rule = reader.current(forPaste: isPaste)
        // A clip that is new was copied in the app that was in front before the change, or in
        // another tab of the same browser.
        let source: SafePasteTargetRule? =
            app == lastApp && lastRule?.isAIChat != true ? rule : lastRule
        let isPasswordManager =
            (lastApp ?? app)?.bundleID.map(
                CaptureConfiguration.defaultBlockedBundleIDs.contains) ?? false
        let status = clipboard.update(
            for: rule, source: source, sourceIsPasswordManager: isPasswordManager,
            isPaste: isPaste)
        lastApp = app
        lastRule = rule
        if !isPaste, announcesSwaps { announceSwap(status, rule) }
        if clipboard.vault.entries.count != savedVault.entries.count || status.isChanged {
            saveSoon()
        }
        publish()
        return (status, rule)
    }

    private func announceSwap(_ status: SafePasteClipboard.Status, _ rule: SafePasteTargetRule) {
        guard status.isChanged || status.withheld + status.unresolved > 0 else { return }
        if let last = lastAnnounced, last == (status.clipID, status.form) { return }
        lastAnnounced = (status.clipID, status.form)
        announce(status, rule, action: .paste)
    }

    private func announce(
        _ status: SafePasteClipboard.Status, _ rule: SafePasteTargetRule,
        action: SafePasteEvent.Action, reason: SafePasteAudit.Reason? = nil
    ) {
        let touched = status.replaced + status.restored + status.unresolved + status.withheld
        guard action == .original || touched > 0 || status.form != .original else { return }
        hooks.onEvent(
            SafePasteEvent(
                action: action, target: rule, status: status, labels: clipboard.labels,
                reason: reason))
        guard action == .paste else { return }
        switch status.form {
        case .protected where status.replaced > 0: hooks.onNotice(.replaced(status.replaced))
        case .nothing: hooks.onNotice(.keptOut)
        default:
            guard status.unresolved + status.withheld > 0 else { return }
            hooks.onNotice(.answer(unresolved: status.unresolved, withheld: status.withheld))
        }
    }

    private func publish() {
        var state = SafePasteState()
        state.isActive = isActive
        state.isProtecting = clipboard.isShowingPlaceholders
        state.secrets = clipboard.vault.entries.count
        state.isVaultVolatile = isVaultVolatile
        let isNew = lock.withLock { () -> Bool in
            defer { published = state }
            return published != state
        }
        if isNew { hooks.onState(state) }
    }

    public var state: SafePasteState { lock.withLock { published } }

    // MARK: - Pastes

    /// Makes the pasteboard ready for a paste into the app in front and then calls back, once, on
    /// the queue. `refused` means that the paste must not happen.
    public func preparePaste(
        _ done: @escaping @Sendable (SafePasteVerdict) -> Void
    ) {
        queue.async { [self] in
            guard isActive, !clipboard.isIndifferent else { return done(.ready) }
            whenReady({ self.advance(isPaste: true) }) { [self] result in
                guard let (status, rule) = result else {
                    hooks.onNotice(.notPasted)
                    return done(.refused)
                }
                if status.isUnreadable {
                    hooks.onNotice(.unreadable)
                    return done(.refused)
                }
                announce(status, rule, action: .paste)
                done(.ready)
            }
        }
    }

    /// Puts the real values on the pasteboard for one paste into the app in front.
    ///
    /// - Parameters:
    ///   - permission: what the policy says about originals in a protected place.
    ///   - lasting: how long the values stay, for a paste the user has to make on their own.
    public func prepareOriginal(
        permission: SafePastePolicy.Original = .allowed, reason: SafePasteAudit.Reason? = nil,
        lasting: TimeInterval = SafePasteClipboard.readingTime,
        _ done: @escaping @Sendable (SafePasteOriginalOutcome) -> Void
    ) {
        queue.async { [self] in
            guard isActive else { return done(.ready) }
            advance()
            let isProtected = clipboard.isShowingPlaceholders
            if isProtected, permission == .forbidden {
                hooks.onNotice(.originalForbidden)
                return done(.refused)
            }
            if isProtected, permission == .reason, reason == nil { return done(.needsReason) }
            whenReady({ [self] in
                let rule = reader.current(forPaste: true)
                return (clipboard.makeException(for: rule, lasting: lasting), rule)
            }) { [self] result in
                guard let (status, rule) = result else {
                    hooks.onNotice(.notPasted)
                    return done(.refused)
                }
                publish()
                if isProtected || status.form == .restoredWithLinks {
                    announce(status, rule, action: .original, reason: reason)
                }
                done(.ready)
            }
        }
    }

    /// Repeats `step` until its status is not `readyIn`, as long as the same app is in front.
    private func whenReady(
        _ step: @escaping @Sendable () -> (SafePasteClipboard.Status, SafePasteTargetRule)?,
        since front: SafePasteTargetReader.App?? = nil,
        _ done: @escaping @Sendable ((SafePasteClipboard.Status, SafePasteTargetRule)?) -> Void
    ) {
        let start = front ?? reader.frontmostApp
        guard let result = step(), reader.frontmostApp?.processID == start?.processID else {
            return done(nil)
        }
        guard let wait = result.0.readyIn else { return done(result) }
        queue.asyncAfter(deadline: .now() + wait + 0.01) { [weak self] in
            guard let self else { return done(nil) }
            self.whenReady(step, since: .some(start), done)
        }
    }

    // MARK: - Vault

    private func saveSoon() {
        guard !isSaving else { return }
        isSaving = true
        queue.asyncAfter(deadline: .now() + Self.saveDelay) { [weak self] in
            self?.isSaving = false
            self?.save()
            self?.publish()
        }
    }

    private func save() {
        let vault = clipboard.vault
        guard vault != savedVault else { return }
        do {
            try store.save(vault)
            savedVault = vault
            isVaultVolatile = false
        } catch {
            if !isVaultVolatile { hooks.onError(error) }
            isVaultVolatile = true
        }
    }
}

// MARK: - ClipKnot's own pastes

extension SafePasteRunner: PasteProtecting {
    public func setAside() async -> SafePasteClipboard.SetAside? {
        await onQueue { $0.isActive ? $0.clipboard.setAside() : nil }
    }

    public func keepPlaced(_ id: Int) async {
        await onQueue { $0.clipboard.keepPlaced(id) }
    }

    public func place(
        _ content: SafePasteClip, for target: PasteTarget,
        setAside: SafePasteClipboard.SetAside?
    ) async -> Int? {
        let app = SafePasteTargetReader.App(
            bundleID: target.bundleID, processID: target.processID)
        while true {
            let status = await onQueue { runner -> SafePasteClipboard.Status? in
                guard runner.isActive else { return nil }
                let rule = runner.reader.rule(for: app, forPaste: true)
                let status = runner.clipboard.place(content, for: rule, setAside: setAside)
                runner.lastRule = rule
                runner.publish()
                if status.isChanged || status.form == .protected { runner.saveSoon() }
                return status
            }
            guard let status, !status.isUnreadable else { return nil }
            guard let wait = status.readyIn else { return status.clipID }
            try? await Task.sleep(for: .seconds(wait + 0.01))
        }
    }

    public func confirmPaste() async -> Bool {
        await withCheckedContinuation { continuation in
            preparePaste { continuation.resume(returning: $0 == .ready) }
        }
    }

    public func putBack(_ setAside: SafePasteClipboard.SetAside, after id: Int) async {
        await onQueue { runner in
            // Switched off meanwhile: the clip itself comes back.
            let rule = runner.isActive ? runner.reader.current(forPaste: false) : .other
            runner.clipboard.putBack(setAside, after: id, for: rule)
            runner.publish()
        }
    }

    private func onQueue<T: Sendable>(_ body: @escaping @Sendable (SafePasteRunner) -> T) async -> T
    {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body(self)) }
        }
    }
}
