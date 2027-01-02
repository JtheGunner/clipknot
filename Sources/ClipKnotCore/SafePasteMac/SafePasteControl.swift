import Foundation

/// Whether safe paste is on. Off until the user switches it on. Kept in the settings table. It can
/// be read from any thread and is switched on the main one, where the change takes effect at once.
public final class SafePasteControl: @unchecked Sendable {
    private static let key = "safePaste.enabled"

    private let settings: SettingsStore?
    private let lock = NSLock()
    private var enabled: Bool
    private var observers: [@MainActor () -> Void] = []

    /// Loads the saved choice. A value that cannot be read throws.
    public init(settings: SettingsStore) throws {
        self.settings = settings
        switch try settings.string(Self.key) {
        case nil, "0": enabled = false
        case "1": enabled = true
        case .some: throw CaptureControlError.corruptSetting(Self.key)
        }
    }

    /// In-memory control without persistence, for tests and previews.
    public init(isEnabled: Bool = false) {
        settings = nil
        enabled = isEnabled
    }

    private init(savingTo settings: SettingsStore) {
        self.settings = settings
        enabled = false
    }

    /// Loads the saved choice, or off (reported to `onError`) when it cannot be read.
    public static func loadOrDisabled(
        settings: SettingsStore, onError: (Error) -> Void
    ) -> SafePasteControl {
        do {
            return try SafePasteControl(settings: settings)
        } catch {
            onError(error)
            return SafePasteControl(savingTo: settings)
        }
    }

    public var isEnabled: Bool { lock.withLock { enabled } }

    /// Saves the choice first; if saving fails the current state stays and the error is thrown.
    @MainActor
    public func setEnabled(_ value: Bool) throws {
        try settings?.set(value, for: Self.key)
        lock.withLock { enabled = value }
        for observer in lock.withLock({ observers }) { observer() }
    }

    /// Runs `observer` after every change, before `setEnabled` returns.
    public func observe(_ observer: @escaping @MainActor () -> Void) {
        lock.withLock { observers.append(observer) }
    }
}
