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
    /// What an answer got: real values in place of placeholders. It may also name placeholders that
    /// stand for nothing, and values kept out of links.
    case answer(restored: Int, unresolved: Int, withheld: Int)
}

/// Runs `SafePasteClipboard` on a queue of its own: follows the app in front and the pasteboard,
/// prepares pastes, and keeps the vault. Nothing here waits on the main thread.
public final class SafePasteRunner: @unchecked Sendable {
    public struct Hooks: Sendable {
        /// Lets the clipboard history read the clip before it is replaced.
        public var willReplace: @Sendable () -> Void
        public var onNotice: @Sendable (SafePasteNotice) -> Void
        public var onError: @Sendable (Error) -> Void

        public init(
            willReplace: @escaping @Sendable () -> Void = {},
            onNotice: @escaping @Sendable (SafePasteNotice) -> Void = { _ in },
            onError: @escaping @Sendable (Error) -> Void = { _ in }
        ) {
            self.willReplace = willReplace
            self.onNotice = onNotice
            self.onError = onError
        }
    }

    private static let interval: DispatchTimeInterval = .milliseconds(250)
    private static let saveDelay: DispatchTimeInterval = .milliseconds(300)
    /// How long the end of the app waits for work that is under way.
    private static let stopTimeout: TimeInterval = 2

    private let queue = DispatchQueue(label: "li.wuermli.clipknot.safe-paste", qos: .userInitiated)
    private let clipboard: SafePasteClipboard
    private let reader: SafePasteTargetReader
    private let store: any SafePasteVaultStore
    private let hooks: Hooks
    private let watches: Bool

    private let lock = NSLock()
    private var active = false

    // Only touched on `queue`.
    private var timer: DispatchSourceTimer?
    private var lastApp: SafePasteTargetReader.App?
    private var lastRule: SafePasteTargetRule?
    private var announcesSwaps = true
    /// What was said about which clip. Going back and forth between two apps is no news, and
    /// neither is a clip that comes back after a paste of ClipKnot's own.
    private var announced: [Int: Set<SafePasteClipboard.Form>] = [:]
    private static let rememberedClips = 8
    private var savedVault = SafePasteVault()
    private var isSaving = false
    private var isLookingAgain = false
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

    /// Returns the original. Waits for that, but not for ever.
    ///
    /// - Parameter forgets: also drops every secret behind a placeholder, for the switch. At the
    ///   end of the app they stay for the answers that come later.
    public func stop(forgets: Bool = false) {
        guard
            lock.withLock({ () -> Bool in
                defer { active = false }
                return active
            })
        else { return }
        PasteboardLane.wait(for: queue, timeout: Self.stopTimeout) { [self] in
            timer?.cancel()
            timer = nil
            clipboard.returnOriginal()
            if forgets { clipboard.forgetAll() }
            save(always: forgets)
        }
    }

    /// Another app came to the front.
    public func applicationDidChange() {
        queue.async { [self] in advance() }
    }

    /// Whether a replacement is announced when it happens. With the key tap running it is
    /// announced with the paste instead.
    public func setAnnouncesSwaps(_ value: Bool) {
        queue.async { [self] in announcesSwaps = value }
    }

    /// Returns once everything asked for so far is done, for tests. False when that takes too long.
    @discardableResult
    func waitUntilIdle() -> Bool { PasteboardLane.wait(for: queue, timeout: 20) }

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
            staysInApp: app != nil && app == lastApp, isPaste: isPaste)
        lastApp = app
        lastRule = rule
        if !isPaste, announcesSwaps { announceSwap(status) }
        if !isPaste, let wait = status.readyIn { lookAgain(in: wait) }
        if clipboard.vault.entries.count != savedVault.entries.count || status.isChanged {
            saveSoon()
        }
        return (status, rule)
    }

    /// The original comes back as soon as it may, not at the next beat of the timer.
    private func lookAgain(in wait: TimeInterval) {
        guard watches, !isLookingAgain else { return }
        isLookingAgain = true
        queue.asyncAfter(deadline: .now() + wait + 0.01) { [weak self] in
            self?.isLookingAgain = false
            self?.advance()
        }
    }

    private func announceSwap(_ status: SafePasteClipboard.Status) {
        guard status.isChanged || status.withheld + status.unresolved > 0 else { return }
        announce(status, isPaste: false)
    }

    private func announce(_ status: SafePasteClipboard.Status, isPaste: Bool) {
        let isNews = announced[status.clipID, default: []].insert(status.form).inserted
        // The user's clip is older than the pastes of ClipKnot in between, so the newest stay too.
        while announced.count > Self.rememberedClips, let oldest = announced.keys.min() {
            announced[oldest] = nil
        }
        // A paste that pastes nothing is explained every time.
        guard isNews || isPaste && status.form == .nothing else { return }
        switch status.form {
        case .protected where status.replaced > 0: hooks.onNotice(.replaced(status.replaced))
        case .nothing: hooks.onNotice(.keptOut)
        default:
            // Only what is on the pasteboard now counts as put back.
            let restored = status.form == .restored ? status.restored : 0
            guard restored + status.unresolved + status.withheld > 0 else { return }
            hooks.onNotice(
                .answer(
                    restored: restored, unresolved: status.unresolved, withheld: status.withheld))
        }
    }

    // MARK: - Pastes

    /// Makes the pasteboard ready for a paste into the app in front and then calls back, once, on
    /// the queue. `refused` means that the paste must not happen.
    public func preparePaste(
        _ done: @escaping @Sendable (SafePasteVerdict) -> Void
    ) {
        queue.async { [self] in
            guard isActive, !clipboard.isIndifferent else { return done(.ready) }
            whenReady({ self.advance(isPaste: true) }) { [self] result in
                guard let (status, _) = result else {
                    hooks.onNotice(.notPasted)
                    return done(.refused)
                }
                if status.isUnreadable {
                    hooks.onNotice(.unreadable)
                    return done(.refused)
                }
                announce(status, isPaste: true)
                done(.ready)
            }
        }
    }

    /// Puts the real values on the pasteboard for one paste into the app in front. Calls back with
    /// whether the paste may follow.
    ///
    /// - Parameter lasting: how long the values stay, for a paste the user makes on their own.
    public func prepareOriginal(
        lasting: TimeInterval = SafePasteClipboard.readingTime,
        _ done: @escaping @Sendable (Bool) -> Void
    ) {
        queue.async { [self] in
            guard isActive else { return done(false) }
            advance()
            whenReady({ [self] in
                let rule = reader.current(forPaste: true)
                return (clipboard.makeException(for: rule, lasting: lasting), rule)
            }) { [self] result in
                if result == nil { hooks.onNotice(.notPasted) }
                done(result != nil)
            }
        }
    }

    /// Puts the version with placeholders on the pasteboard for one paste into the app in front,
    /// also where the values would arrive. Calls back with whether the paste may follow.
    public func preparePlaceholders(
        lasting: TimeInterval = SafePasteClipboard.readingTime,
        _ done: @escaping @Sendable (Bool) -> Void
    ) {
        queue.async { [self] in
            guard isActive else { return done(false) }
            advance()
            whenReady({ [self] in
                let rule = reader.current(forPaste: true)
                return (clipboard.makePlaceholders(for: rule, lasting: lasting), rule)
            }) { [self] result in
                guard let (status, _) = result else {
                    hooks.onNotice(.notPasted)
                    return done(false)
                }
                saveSoon()
                if status.isUnreadable {
                    hooks.onNotice(.unreadable)
                    return done(false)
                }
                announce(status, isPaste: true)
                done(true)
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
        }
    }

    /// - Parameter always: also when nothing is known to be stored: the Keychain can hold a vault
    ///   that could not be read.
    private func save(always: Bool = false) {
        let vault = clipboard.vault
        guard always || vault != savedVault else { return }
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
            // The end has passed already, so what it does to a password is done now.
            if !runner.isActive { runner.clipboard.returnOriginal() }
        }
    }

    private func onQueue<T: Sendable>(_ body: @escaping @Sendable (SafePasteRunner) -> T) async -> T
    {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body(self)) }
        }
    }
}
