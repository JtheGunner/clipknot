import Foundation

/// Decides which version of the user's clip is on the pasteboard, and puts it there.
///
/// While a protected target is in front, the pasteboard holds the version with placeholders. The
/// original waits here and comes back for an unprotected target. An answer copied from an AI chat
/// gets its values back where the rule allows it. The original is never given up before the user
/// copied something else.
///
/// Not thread-safe: every call comes from one serial queue. It asks no clock and no app itself, so
/// that tests can run it without either.
public final class SafePasteClipboard {
    /// What the pasteboard holds in relation to the user's clip.
    public enum Form: Sendable, Equatable {
        /// The clip itself, as its app wrote it.
        case original
        /// Placeholders instead of secrets.
        case protected
        /// Nothing: the clip could not be made safe, or only consists of what must not leave.
        case nothing
        /// An answer with its values.
        case restored
        /// An answer with its values, also in links that would not get them by themselves.
        case restoredWithLinks
    }

    /// What an update did, in numbers only.
    public struct Status: Sendable, Equatable {
        public var form: Form = .original
        /// Tells clips apart.
        public var clipID = 0
        /// Secrets that are placeholders now.
        public var replaced = 0
        public var restored = 0
        public var unresolved = 0
        public var withheld = 0
        /// The clip could not be read, so nobody knows what is in it.
        public var isUnreadable = false
        /// The pasteboard still holds the safe version for this long, because the target of the
        /// last paste may not have read it yet.
        public var readyIn: TimeInterval?
        /// The pasteboard was written.
        public var isChanged = false
    }

    /// The user's clip, set aside while ClipKnot pastes something of its own.
    public struct SetAside: Sendable {
        fileprivate let clip: Clip
    }

    fileprivate struct Clip: Sendable {
        var id: Int
        /// Nil until it has to be read.
        var original: SafePasteClip?
        let isAnswer: Bool
        /// The app it came from marks no secrets, but only copies such (a password manager).
        let isFromPasswordManager: Bool
        let copiedAt: TimeInterval
        var protection: (stamp: Stamp, result: SafePasteForms.Protection)?
        /// With links to unknown hosts left alone, and with every value.
        var restoration:
            (
                stamp: Stamp, checked: SafePasteForms.Restoration,
                complete: SafePasteForms.Restoration
            )?
        /// Whether it was off the pasteboard, so that its app no longer clears it.
        var wasReplaced = false
        /// The user's clip that comes back after this one, which is a paste of ClipKnot's own. At
        /// most one; a list because a value cannot hold itself.
        var setAside: [SetAside] = []

        var isConcealed: Bool {
            isFromPasswordManager
                || original?.items.contains { item in
                    item.flavours.contains { SafePasteClipboard.concealedTypes.contains($0.type) }
                } == true
        }
    }

    /// Changes when the vault learns or forgets a secret; the clip is looked at again then.
    fileprivate struct Stamp: Equatable, Sendable {
        let count: Int
        let hosts: Int
        let last: String?
        init(_ vault: SafePasteVault) {
            count = vault.entries.count
            hosts = vault.hosts.count
            last = vault.entries.last?.placeholder.tag
        }
    }

    /// How long the target of a paste gets to read the pasteboard.
    public static let readingTime: TimeInterval = 1
    /// The same within one app, from its terminal to a file. It handles one input after the other,
    /// so a paste with the mouse has read the pasteboard before the keyboard moves on.
    static let readingTimeWithinApp: TimeInterval = 0.2
    /// How soon after a change the same text counts as its echo. Programs that share the clipboard
    /// with another machine write it back within about a second, as plain text.
    static let echoTime: TimeInterval = 3
    /// A password that its app would have cleared is not kept longer than this.
    public static let concealedLifetime: TimeInterval = 60
    static let concealedTypes: Set<String> = Set(
        CaptureConfiguration.markerTypes.filter { $0.value == .concealed }.keys)
    private static let concealedMarker = "org.nspasteboard.ConcealedType"

    private let board: any SafePasteBoard
    private let forms: SafePasteForms
    private let now: () -> TimeInterval
    private let vaultLifetime: TimeInterval
    /// Called before the pasteboard loses a clip for the first time, for the clipboard history to
    /// read it: its next look at the pasteboard would come too late.
    private let willReplace: () -> Void

    public private(set) var vault = SafePasteVault()

    private var clip: Clip?
    private var form = Form.original
    /// The change count of what this object last saw or wrote.
    private var knownCount: Int
    private var nextID = 1
    private var lastTarget: SafePasteTargetRule?
    /// Until then a reader of the safe version may still be at it.
    private var holdUntil: TimeInterval = -.infinity
    private var writtenAt: TimeInterval = -.infinity
    /// What the pasteboard held before the last change, as long as that may turn out to be an echo.
    private var before: (clip: Clip, form: Form, until: TimeInterval)?
    /// The versions of the clip written lately. An echo can come after the next version was written,
    /// such as that of the placeholders of a single paste after the original is back.
    private var written: [(text: String, form: Form, until: TimeInterval)] = []
    /// The password that was cleared last, while a program may still write it back.
    private var cleared: (text: String, until: TimeInterval)?
    /// The user asked for the values, or for the placeholders, once.
    private var exception: (form: Form, until: TimeInterval)?

    public init(
        board: any SafePasteBoard, forms: SafePasteForms, vault: SafePasteVault = SafePasteVault(),
        vaultLifetime: TimeInterval = SafePasteVault.defaultLifetime,
        now: @escaping () -> TimeInterval, willReplace: @escaping () -> Void = {}
    ) {
        self.board = board
        self.forms = forms
        self.vault = vault
        self.vaultLifetime = vaultLifetime
        self.now = now
        self.willReplace = willReplace
        knownCount = board.changeCount
        clip = makeClip(isAnswer: false, isFromPasswordManager: false)
    }

    // MARK: - Following the user

    /// Brings the pasteboard into the state the target needs.
    ///
    /// - Parameters:
    ///   - source: where a clip that is new was copied; by default the target of the last update.
    ///   - staysInApp: the target is another place in the app of the last update.
    ///   - isPaste: a paste into this target follows as soon as the status is not `readyIn`.
    @discardableResult
    public func update(
        for target: SafePasteTargetRule, source: SafePasteTargetRule? = nil,
        sourceIsPasswordManager: Bool = false, staysInApp: Bool = false, isPaste: Bool = false
    ) -> Status {
        noteCopy(
            source: source ?? lastTarget ?? .other, isFromPasswordManager: sourceIsPasswordManager)
        forgetOldPassword()
        if let previous = lastTarget, previous.protectsClips, !target.protectsClips,
            form == .protected || form == .nothing
        {
            // A paste with the mouse leaves no trace, so leaving counts as one.
            hold(for: staysInApp ? Self.readingTimeWithinApp : Self.readingTime)
        }
        // An exception is for one paste into one target.
        if isPaste || target != lastTarget || exception.map({ $0.until <= now() }) == true {
            exception = nil
        }
        lastTarget = target
        let status = bringAbout(for: target)
        if isPaste, status.readyIn == nil, target.protectsClips || target.protectsAnswers { hold() }
        return status
    }

    /// The next paste into this target gets the real values. Stands until it had time to arrive.
    public func makeException(
        for target: SafePasteTargetRule, lasting: TimeInterval = readingTime
    ) -> Status {
        noteCopy(source: lastTarget ?? .other, isFromPasswordManager: false)
        lastTarget = target
        let isAnswer = clip?.isAnswer == true
        if isAnswer && target.protectsAnswers { return bringAbout(for: target) }
        let form: Form = isAnswer ? .restoredWithLinks : .original
        exception = (form, .infinity)
        let status = bringAbout(for: target)
        exception = (form, now() + (status.readyIn ?? 0) + lasting)
        return status
    }

    /// The next paste into this target gets placeholders, also where it would get the values.
    public func makePlaceholders(
        for target: SafePasteTargetRule, lasting: TimeInterval = readingTime
    ) -> Status {
        noteCopy(source: lastTarget ?? .other, isFromPasswordManager: false)
        lastTarget = target
        exception = (.protected, .infinity)
        var status = bringAbout(for: target)
        exception = (.protected, now() + lasting)
        if protection() == nil { status.isUnreadable = true }
        // Whatever happens next, a slow reader must not get the values.
        if isShowingPlaceholders { hold() }
        return status
    }

    /// Whether every target gets the same, so that nothing has to be known about it.
    public var isIndifferent: Bool {
        guard board.changeCount == knownCount, form == .original, let clip, !clip.isAnswer,
            isSettled, let protection = clip.protection, protection.stamp == Stamp(vault)
        else { return false }
        return protection.result == .clean
    }

    /// Whether something stands in for the user's clip because it holds a secret.
    public var isShowingPlaceholders: Bool { form == .protected || form == .nothing }

    /// Puts the original back, for the end of the app or of the feature. A password that was
    /// replaced once is cleared instead: its app can no longer clear it, and nobody will later.
    public func returnOriginal() {
        exception = nil
        holdUntil = -.infinity
        guard board.changeCount == knownCount else { return }
        if let clip, clip.wasReplaced, clip.isConcealed { return clearClip() }
        guard form != .original else { return }
        write(.original)
    }

    // MARK: - ClipKnot's own pastes

    /// The clip to put back after a paste of ClipKnot's own; nil when it cannot be read.
    public func setAside() -> SetAside? {
        noteCopy(source: lastTarget ?? .other, isFromPasswordManager: false)
        // While another paste of ClipKnot's own is under way, the clip it set aside is the user's.
        if let earlier = clip?.setAside.first { return earlier }
        guard readOriginal(), let clip else { return nil }
        return SetAside(clip: clip)
    }

    /// The content of `place` stays: nothing comes back after it.
    public func keepPlaced(_ id: Int) {
        if clip?.id == id { clip?.setAside = [] }
    }

    /// Puts content of ClipKnot's own on the pasteboard, at once in the version for the target.
    /// Nothing is written while the status is `readyIn`; call again then.
    ///
    /// - Parameter setAside: the clip that `putBack` will bring back.
    public func place(
        _ content: SafePasteClip, for target: SafePasteTargetRule, setAside: SetAside? = nil
    ) -> Status {
        noteCopy(source: lastTarget ?? .other, isFromPasswordManager: false)
        lastTarget = target
        exception = nil
        if !target.protectsClips, let wait = remainingHold {
            return Status(form: form, readyIn: wait)
        }
        if clip?.wasReplaced == false { willReplace() }
        replaceClip(with: content, of: nil, for: target)
        clip?.setAside = setAside.map { [$0] } ?? []
        return bringAbout(for: target)
    }

    /// Puts the user's clip back, unless something was copied since `place`.
    @discardableResult
    public func putBack(_ setAside: SetAside, after id: Int, for target: SafePasteTargetRule)
        -> Bool
    {
        guard board.changeCount == knownCount, clip?.id == id else { return false }
        exception = nil
        guard let original = setAside.clip.original else { return false }
        replaceClip(with: original, of: setAside.clip, for: target)
        _ = bringAbout(for: target)
        return true
    }

    /// Makes `content` the clip and writes the version for the target.
    private func replaceClip(
        with content: SafePasteClip, of known: Clip?, for target: SafePasteTargetRule
    ) {
        // A clip that comes back keeps its number: what was said about it still holds.
        var new = known ?? makeClip(isAnswer: false, isFromPasswordManager: false)
        new.original = content
        new.wasReplaced = true
        clip = new
        written = []
        // The pasteboard holds the content of somebody else now, which no form stands for.
        let needed = neededForm(for: target)
        write(remainingHold == nil ? needed : safeForm(orElse: needed))
    }

    /// The version that may be read by the target of the last paste.
    private func safeForm(orElse needed: Form) -> Form {
        guard case .original = needed else { return needed == .restored ? .original : needed }
        return neededForm(for: .aiChat)
    }

    // MARK: - After a crash

    /// Takes over what an earlier run left on the pasteboard: placeholders without their original.
    /// The text comes back from the vault; formatting is gone.
    public func recover() {
        guard board.changeCount == knownCount,
            case .content(let content) = board.read(at: knownCount),
            content.items.contains(where: { $0.has(SafePasteFlavours.standInMarker) })
        else { return }
        let back = forms.restore(content, vault: vault, checksLinks: false)
        guard let restored = back.clip else { return }
        let isPassword = content.items.contains { item in
            item.flavours.contains { Self.concealedTypes.contains($0.type) }
        }
        var recovered = makeClip(isAnswer: false, isFromPasswordManager: isPassword)
        recovered.original = SafePasteClip(
            items: restored.items.map { item in
                SafePasteClip.Item(
                    flavours: item.flavours.filter { $0.type != SafePasteFlavours.standInMarker })
            })
        recovered.wasReplaced = true
        clip = recovered
        form = .protected
    }

    // MARK: - Vault

    /// Replaces the vault, for a start with the one of the last run.
    public func use(_ vault: SafePasteVault) {
        self.vault = vault
        self.vault.expire(lifetime: vaultLifetime)
    }

    public func forgetAll() {
        vault.removeAll()
    }

    // MARK: - Deciding

    private func makeClip(isAnswer: Bool, isFromPasswordManager: Bool) -> Clip {
        defer { nextID += 1 }
        return Clip(
            id: nextID, isAnswer: isAnswer, isFromPasswordManager: isFromPasswordManager,
            copiedAt: now())
    }

    private func noteCopy(source: SafePasteTargetRule, isFromPasswordManager: Bool) {
        let count = board.changeCount
        guard count != knownCount else {
            // The echo may have been filled in after it was first looked at, still empty.
            if form == .original, clip?.wasReplaced == false, isEchoOfClearedPassword() {
                return clearClip()
            }
            recogniseEcho()
            return
        }
        knownCount = count
        if isEchoOfClearedPassword() { return clearClip() }
        // Of several changes in a row, the first tells what the user copied.
        if before == nil || before!.until <= now() {
            before = clip.map { ($0, form, max($0.copiedAt, writtenAt) + Self.echoTime) }
        }
        form = .original
        let wish = exception
        exception = nil
        clip = makeClip(
            isAnswer: source.isAIChat || source.protectsAnswers && holdsKnownPlaceholders,
            isFromPasswordManager: isFromPasswordManager)
        // What the user asked for still stands then.
        if recogniseEcho() { exception = wish }
    }

    private func isEchoOfClearedPassword() -> Bool {
        guard let cleared, cleared.until > now(),
            case .content(let content) = board.read(at: knownCount),
            Self.isOnlyPlainText(content)
        else { return false }
        return Self.plainText(of: content) == cleared.text
    }

    /// Another program wrote back what was on the pasteboard. That is no new clip: taken for one, it
    /// would make placeholders the original, and the values would never come back.
    @discardableResult
    private func recogniseEcho() -> Bool {
        guard let before else { return false }
        guard before.until > now(), form == .original, clip?.wasReplaced == false else {
            self.before = nil
            written = []
            return false
        }
        guard case .content(let content) = board.read(at: knownCount) else { return false }
        // Emptied first and filled a little later, both with the same change count.
        guard let text = Self.plainText(of: content), !text.isEmpty else { return false }
        self.before = nil
        // The same text with formatting may carry a secret in that, so it is looked at anew.
        guard Self.isOnlyPlainText(content),
            let echoed = text == Self.plainText(of: Self.content(of: before.clip, as: before.form))
                ? before.form : written.last(where: { $0.text == text && $0.until > now() })?.form,
            // Whether it is an answer decides who gets the values.
            echoed != .original || clip?.isAnswer == before.clip.isAnswer
        else {
            written = []
            return false
        }
        clip = before.clip
        form = echoed
        return true
    }

    private static func content(of clip: Clip, as form: Form) -> SafePasteClip? {
        switch form {
        case .original: return clip.original
        case .protected:
            guard case .changed(let safe, _, _) = clip.protection?.result else { return nil }
            return safe
        case .nothing: return nil
        case .restored: return clip.restoration?.checked.clip
        case .restoredWithLinks: return clip.restoration?.complete.clip
        }
    }

    private static func isOnlyPlainText(_ content: SafePasteClip) -> Bool {
        content.items.allSatisfy { item in
            item.flavours.allSatisfy { SafePasteFlavours.isPlainText($0.type) }
        }
    }

    private static func plainText(of content: SafePasteClip?) -> String? {
        guard let content, content.items.count == 1, let item = content.items.first else {
            return nil
        }
        return SafePasteFlavours.plainText.lazy
            .compactMap { type in item.flavours.first { $0.type == type } }
            .first.flatMap(SafePasteFlavours.text)
    }

    private var holdsKnownPlaceholders: Bool {
        guard !vault.isEmpty, case .content(let content) = board.read(at: knownCount) else {
            return false
        }
        return forms.restore(content, vault: vault, checksLinks: false).restored > 0
    }

    private func forgetOldPassword() {
        guard let clip, clip.wasReplaced, clip.isConcealed,
            now() - clip.copiedAt >= Self.concealedLifetime
        else { return }
        clearClip()
    }

    /// Empties the pasteboard and forgets the clip.
    private func clearClip() {
        guard let clip else { return }
        if let text = Self.plainText(of: clip.original), !text.isEmpty {
            cleared = (text, now() + Self.echoTime)
        } else if let cleared {
            self.cleared = (cleared.text, now() + Self.echoTime)
        }
        self.clip = Clip(
            id: clip.id, original: SafePasteClip(), isAnswer: false, isFromPasswordManager: false,
            copiedAt: now())
        // Nothing is to be read back: an empty clip of another app would still be written to.
        self.clip?.wasReplaced = true
        form = .protected
        write(.original)
        // No earlier version of the password may be taken for an echo any more.
        written = []
    }

    /// Never shortens a hold that stands: a paste that is known gets its full time.
    private func hold(for time: TimeInterval = readingTime) {
        holdUntil = max(holdUntil, now() + time)
    }

    private var remainingHold: TimeInterval? {
        let rest = holdUntil - now()
        return rest > 0 ? rest : nil
    }

    private func neededForm(for target: SafePasteTargetRule) -> Form {
        if clip?.isAnswer == true { _ = readOriginal() }
        guard let clip else { return .original }
        if let exception {
            if exception.form == .original { return .original }
            if exception.form == .protected { return safeForm() }
            return restoration()?.complete.clip == nil ? .original : .restoredWithLinks
        }
        if clip.isAnswer && !clip.isConcealed ? target.protectsAnswers : target.protectsClips {
            return safeForm()
        }
        guard clip.isAnswer else { return .original }
        let isRestorable = restoration()?.checked.clip != nil
        // A secret that stands in the answer as itself was never a placeholder: a terminal gets it
        // no more than from any other clip.
        if target.protectsClips, !isRestorable || holdsSecretOfItsOwn { return safeForm() }
        return isRestorable ? .restored : .original
    }

    private var holdsSecretOfItsOwn: Bool {
        switch protection() {
        case nil, .clean: false
        case .blocked: true
        case .changed(_, let replaced, let leftOut): replaced > 0 || leftOut > 0
        }
    }

    /// The clip without its secrets; the clip itself when it has none or cannot be read.
    private func safeForm() -> Form {
        switch protection() {
        case nil, .clean: .original
        case .blocked: .nothing
        case .changed(let content, _, _): content.isEmpty ? .nothing : .protected
        }
    }

    private func bringAbout(for target: SafePasteTargetRule) -> Status {
        // Something can be copied while the clip is being looked at; then the new one counts.
        for _ in 0..<4 {
            let needed = neededForm(for: target)
            guard board.changeCount == knownCount else {
                noteCopy(source: target, isFromPasswordManager: false)
                continue
            }
            guard needed != form else { return status(for: target) }
            if Self.isRevealing(from: form, to: needed), let wait = remainingHold {
                var status = status(for: target)
                status.readyIn = wait
                return status
            }
            guard write(needed) else { continue }
            var status = status(for: target)
            status.isChanged = true
            return status
        }
        var status = status(for: target)
        status.isUnreadable = true
        return status
    }

    private static func isRevealing(from old: Form, to new: Form) -> Bool {
        switch (old, new) {
        case (_, .protected), (_, .nothing): false
        case (.protected, _), (.nothing, _): true
        // The original of an answer holds the placeholders.
        case (_, .restored), (_, .restoredWithLinks): true
        case (_, .original): false
        }
    }

    private func status(for target: SafePasteTargetRule) -> Status {
        var status = Status(form: form, clipID: clip?.id ?? 0)
        switch form {
        case .protected, .nothing:
            if case .changed(_, let replaced, _) = clip?.protection?.result {
                status.replaced = replaced
            }
        case .original, .restored, .restoredWithLinks:
            if clip?.isAnswer == true, !target.protectsAnswers, let known = restoration() {
                let back = form == .restoredWithLinks ? known.complete : known.checked
                status.restored = back.restored
                status.unresolved = back.unresolved
                status.withheld = back.withheld
            } else if clip?.original == nil, target.protectsClips || target.protectsAnswers {
                status.isUnreadable = true
            }
        }
        return status
    }

    /// The version with placeholders, made once per clip and state of the vault; nil when the
    /// clip cannot be read.
    private func protection() -> SafePasteForms.Protection? {
        if isSettled, let known = clip?.protection, known.stamp == Stamp(vault) {
            return known.result
        }
        guard readOriginal(), let clip, let original = clip.original else { return nil }
        vault.expire(lifetime: vaultLifetime)
        let result = forms.protect(
            original, isSecret: clip.isConcealed, isAnswer: clip.isAnswer, vault: &vault,
            now: Date())
        self.clip?.protection = (Stamp(vault), result)
        return result
    }

    /// The versions of an answer with its values; nil when the clip cannot be read.
    private func restoration() -> (
        checked: SafePasteForms.Restoration, complete: SafePasteForms.Restoration
    )? {
        if isSettled, let known = clip?.restoration, known.stamp == Stamp(vault) {
            return (known.checked, known.complete)
        }
        guard readOriginal(), let original = clip?.original else { return nil }
        let checked = forms.restore(original, vault: vault, checksLinks: true)
        let complete =
            checked.withheld == 0
            ? checked : forms.restore(original, vault: vault, checksLinks: false)
        clip?.restoration = (Stamp(vault), checked, complete)
        return (checked, complete)
    }

    /// False while the clip was empty when it was read: an app empties the pasteboard first and
    /// fills it then, both with the same change count.
    private var isSettled: Bool {
        guard form == .original, let clip, !clip.wasReplaced else { return true }
        return clip.original?.isEmpty != true
    }

    private func readOriginal() -> Bool {
        if isSettled, clip?.original != nil { return true }
        guard form == .original, clip != nil,
            case .content(let content) = board.read(at: knownCount)
        else { return false }
        clip?.original = content
        return true
    }

    // MARK: - Writing

    /// Puts a version on the pasteboard, only while that still holds what this object knows.
    @discardableResult
    private func write(_ new: Form) -> Bool {
        guard readOriginal(), let clip, let original = clip.original,
            board.changeCount == knownCount
        else { return false }
        if !clip.wasReplaced { willReplace() }
        let ownCopy = OwnCopyWriter.markerType
        let concealed = clip.isConcealed ? [Self.concealedMarker] : []
        let content: SafePasteClip
        switch new {
        case .original:
            // The history skips a clip that its app marked, and that app may look for the exact
            // clip. A password without a mark of its own would be recorded as a new copy.
            let isMarkedByItsApp = original.items.contains { item in
                item.flavours.contains { Self.concealedTypes.contains($0.type) }
            }
            content = isMarkedByItsApp ? original : original.marked(with: [ownCopy] + concealed)
        case .protected:
            guard case .changed(let safe, _, _) = clip.protection?.result else { return false }
            content = safe.marked(with: [ownCopy, SafePasteFlavours.standInMarker] + concealed)
        case .nothing:
            content = SafePasteClip(items: [.init(flavours: [])]).marked(with: [ownCopy])
        case .restored, .restoredWithLinks:
            let back = new == .restored ? restoration()?.checked : restoration()?.complete
            guard let back = back?.clip else { return false }
            // Concealed, so that other clipboard managers do not keep the values.
            content = back.marked(with: [ownCopy, Self.concealedMarker])
        }
        // Again, right before the write: reading and restoring took time.
        guard board.changeCount == knownCount else { return false }
        knownCount = board.write(content)
        writtenAt = now()
        before = nil
        written.removeAll { $0.until <= writtenAt }
        if let text = Self.plainText(of: content), !text.isEmpty {
            written.append((text, new, writtenAt + Self.echoTime))
        }
        self.clip?.wasReplaced = true
        form = new
        return true
    }
}
