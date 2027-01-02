import Foundation

/// The app that was in front when the palette opened, and that should receive the paste.
public struct PasteTarget: Equatable, Sendable {
    public let processID: Int32
    public let bundleID: String?

    public init(processID: Int32, bundleID: String?) {
        self.processID = processID
        self.bundleID = bundleID
    }
}

/// Why an entry was only copied instead of pasted.
public enum PasteFallbackReason: Equatable, Sendable {
    /// The Accessibility permission, which posting Command+V needs, is not granted.
    case accessibilityMissing
    /// No other app was in front when the palette opened.
    case noTargetApp
    /// The previous app could not be brought back to the front.
    case focusNotReturned
    /// Safe paste could not make the pasteboard ready for the target.
    case notPrepared
}

public enum PasteOutcome: Equatable, Sendable {
    case pasted
    case copiedOnly(PasteFallbackReason)
    case copyFailed
}

/// What a paste puts on the pasteboard.
public enum PasteContent: Equatable, Sendable {
    case text(String)
    /// Text with the rich flavours (RTF, HTML) it was copied with.
    case richText(String, [String: Data])
    case image(PasteboardImage)
}

/// The parts of a paste that touch the system, replaceable in tests.
@MainActor
public protocol PasteSystem {
    var isAccessibilityGranted: Bool { get }
    /// Gives the target the focus and returns once it is in front, or false if it did not get there.
    func activate(_ target: PasteTarget) async -> Bool
    /// Posts Command+V to the app in front.
    func sendPaste()
}

/// Puts an entry on the pasteboard, returns the focus to the previous app and pastes it there.
/// Without the Accessibility permission, or without a target, the entry is only copied.
///
/// A paste that starts before an earlier one on the same pasteboard has restored takes over that
/// one's backup instead of backing up the earlier paste's content, also across instances.
@MainActor
public final class PasteCoordinator {
    /// How long to wait so that the run loop reports input which is still pending.
    private static let pendingInputDelay: Duration = .milliseconds(30)

    private let writer: OwnCopyWriter
    private let system: any PasteSystem
    private let restoreDelay: Duration
    private let sleep: @MainActor (Duration) async -> Void
    private let activity: PasteActivity
    /// Safe paste, which while it is switched on writes to the pasteboard for this coordinator.
    public weak var protection: (any PasteProtecting)?

    /// Whether a paste, of any coordinator on this pasteboard, is under way. A replacement of
    /// typed text does not count.
    var isPasting: Bool { activity.runningPastes > 0 }

    /// The restore delay is how long the target app gets to read the pasteboard before the
    /// previous content is put back.
    public init(
        writer: OwnCopyWriter, system: any PasteSystem,
        restoreDelay: Duration = .milliseconds(400),
        sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.writer = writer
        self.system = system
        self.restoreDelay = restoreDelay
        self.sleep = sleep
        activity = PasteActivity.shared(for: writer.pasteboardName)
    }

    @discardableResult
    public func paste(
        _ text: String, into target: PasteTarget?, restorePrevious: Bool
    ) async -> PasteOutcome {
        await paste(.text(text), into: target, restorePrevious: restorePrevious)
    }

    @discardableResult
    public func paste(
        _ content: PasteContent, into target: PasteTarget?, restorePrevious: Bool
    ) async -> PasteOutcome {
        activity.runningPastes += 1
        defer { activity.runningPastes -= 1 }
        if let protection, protection.isActive {
            return await paste(
                content, into: target, restorePrevious: restorePrevious, through: protection)
        }
        // While another paste has its copy on the pasteboard, the user's content is the one that
        // paste set aside.
        let backup =
            restorePrevious
            ? activity.backup(setAsideAt: writer.changeCount) ?? writer.backup() : nil
        let copied =
            switch content {
            case .text(let text): writer.copy(text)
            case .richText(let text, let flavours): writer.copy(text, flavours: flavours)
            case .image(let image): writer.copyImage(image)
            }
        guard copied else { return .copyFailed }
        let ownChangeCount = writer.changeCount
        if let backup { activity.setAside(backup, at: ownChangeCount) }
        defer { activity.release(at: ownChangeCount) }
        guard system.isAccessibilityGranted else { return .copiedOnly(.accessibilityMissing) }
        guard let target else { return .copiedOnly(.noTargetApp) }
        guard await system.activate(target) else { return .copiedOnly(.focusNotReturned) }
        system.sendPaste()
        if let backup {
            // A rich paste is bigger for the target to read, so it gets longer before the
            // previous clipboard returns.
            if case .richText(_, let flavours) = content, !flavours.isEmpty {
                await sleep(restoreDelay * 2)
            } else {
                await sleep(restoreDelay)
            }
            writer.restore(backup, ifChangeCountIs: ownChangeCount)
        }
        return .pasted
    }

    /// A paste while safe paste is on. The content is never on the pasteboard in a version the
    /// target must not get.
    private func paste(
        _ content: PasteContent, into target: PasteTarget?, restorePrevious: Bool,
        through protection: any PasteProtecting
    ) async -> PasteOutcome {
        let destination = target ?? PasteTarget(processID: 0, bundleID: AppInfo.bundleIdentifier)
        let previous = restorePrevious ? await protection.setAside() : nil
        let id = await protection.place(
            content.safePasteClip, for: destination, setAside: previous)
        guard let id else { return .copyFailed }
        if let reason = await fallbackReason(for: target, protection: protection) {
            await protection.keepPlaced(id)
            return .copiedOnly(reason)
        }
        system.sendPaste()
        if let previous {
            await sleep(restoreDelay * 2)
            await protection.putBack(previous, after: id)
        }
        return .pasted
    }

    /// Brings the target to the front; the reason when it cannot be pasted into.
    private func fallbackReason(
        for target: PasteTarget?, protection: any PasteProtecting
    ) async -> PasteFallbackReason? {
        guard system.isAccessibilityGranted else { return .accessibilityMissing }
        guard let target else { return .noTargetApp }
        guard await system.activate(target) else { return .focusNotReturned }
        return await protection.confirmPaste() ? nil : .notPrepared
    }

    /// Brings the target back to the front without pasting. A target that does not get there is
    /// left as it is: nothing depends on it.
    func returnFocus(to target: PasteTarget) async {
        _ = await system.activate(target)
    }

    /// Returns once input that is still pending had a chance to be reported.
    func waitForPendingInput() async {
        await sleep(Self.pendingInputDelay)
    }

    /// Pastes `text` in place of something the user typed. `willPaste` runs once the target has
    /// the focus and pending input had a chance to be reported; it removes the typed text or
    /// refuses. The pasteboard is written only after that, so a replacement that is given up
    /// leaves it untouched: content that cannot be backed up, such as a secret, would be lost
    /// otherwise. With safe paste on it is written before, because safe paste may still refuse the
    /// paste and gets the whole clip back then. After the paste the previous clipboard is restored. When something else took
    /// the pasteboard meanwhile, nothing is replaced. Nothing starts while a paste is under way.
    /// Returns whether the text was pasted.
    public func replace(
        with text: String, into target: PasteTarget, willPaste: @MainActor () -> Bool
    ) async -> Bool {
        guard !isPasting, system.isAccessibilityGranted else { return false }
        let originalChangeCount = writer.changeCount
        let backup = writer.backup()
        guard await system.activate(target) else { return false }
        // Reading the pasteboard above can take long and does not let the run loop work.
        await waitForPendingInput()
        // The backup no longer is the user's content once something else took the pasteboard.
        guard writer.changeCount == originalChangeCount else { return false }
        if let protection, protection.isActive {
            guard let previous = await protection.setAside() else { return false }
            let content = PasteContent.text(text).safePasteClip
            guard
                let id = await protection.place(
                    content, for: target, setAside: previous)
            else { return false }
            // The typed text is removed only once the paste is certain. `willPaste` still sees
            // the input that arrived while safe paste looked.
            let isReady = await protection.confirmPaste()
            if isReady { await waitForPendingInput() }
            guard isReady, willPaste() else {
                await protection.putBack(previous, after: id)
                return false
            }
            system.sendPaste()
            await sleep(restoreDelay)
            await protection.putBack(previous, after: id)
            return true
        }
        guard willPaste() else { return false }
        let copied = writer.copy(text)
        let ownChangeCount = writer.changeCount
        activity.setAside(backup, at: ownChangeCount)
        defer { activity.release(at: ownChangeCount) }
        guard copied else {
            writer.restore(backup, ifChangeCountIs: ownChangeCount)
            return false
        }
        system.sendPaste()
        await sleep(restoreDelay)
        writer.restore(backup, ifChangeCountIs: ownChangeCount)
        return true
    }
}
