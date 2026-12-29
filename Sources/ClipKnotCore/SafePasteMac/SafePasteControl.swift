import Foundation

/// What the user chose for safe paste: whether it runs and which targets it protects. Off until
/// the user switches it on. Kept in the settings table. Safe to use from any thread.
public final class SafePasteControl: @unchecked Sendable {
    /// When an ordinary terminal counts as protected. One in which an AI tool runs always does.
    public enum Terminals: String, CaseIterable, Sendable {
        case always
        case withAITool
    }

    public struct Choices: Sendable, Equatable {
        public var terminals = Terminals.always
        public var protectsEditors = true

        public init(terminals: Terminals = .always, protectsEditors: Bool = true) {
            self.terminals = terminals
            self.protectsEditors = protectsEditors
        }

        /// The rule with the user's choices applied. An AI chat stays protected in any case.
        public func applied(to rule: SafePasteTargetRule) -> SafePasteTargetRule {
            guard !rule.isAIChat else { return rule }
            var result = rule
            if rule.kind == "terminal", terminals == .withAITool { result.protectsClips = false }
            if rule.kind == "editor", !protectsEditors { result.protectsClips = false }
            return result
        }
    }

    private static let enabledKey = "safePaste.enabled"
    private static let terminalsKey = "safePaste.terminals"
    private static let editorsKey = "safePaste.editors"

    private let settings: SettingsStore?
    private let lock = NSLock()
    private var enabled: Bool
    private var chosen: Choices
    private var observers: [@Sendable () -> Void] = []

    /// Loads the saved choices. A value that cannot be read throws.
    public init(settings: SettingsStore) throws {
        self.settings = settings
        enabled = try Self.flag(Self.enabledKey, in: settings) ?? false
        chosen = Choices(protectsEditors: try Self.flag(Self.editorsKey, in: settings) ?? true)
        if let saved = try settings.string(Self.terminalsKey) {
            guard let terminals = Terminals(rawValue: saved) else {
                throw CaptureControlError.corruptSetting(Self.terminalsKey)
            }
            chosen.terminals = terminals
        }
    }

    /// In-memory control without persistence, for tests and previews.
    public init(isEnabled: Bool = false, choices: Choices = Choices()) {
        settings = nil
        enabled = isEnabled
        chosen = choices
    }

    /// Loads the saved choices. When they cannot be read, the switch is taken as it is, if that can
    /// be read, and everything is protected.
    public static func loadOrDefault(
        settings: SettingsStore, onError: (Error) -> Void
    ) -> SafePasteControl {
        do {
            return try SafePasteControl(settings: settings)
        } catch {
            onError(error)
            return SafePasteControl(fallbackFor: settings)
        }
    }

    private init(fallbackFor settings: SettingsStore) {
        self.settings = settings
        // A switch in an unknown state counts as on: the user may rely on it.
        enabled = (try? Self.flag(Self.enabledKey, in: settings) ?? false) ?? true
        chosen = Choices()
    }

    private static func flag(_ key: String, in settings: SettingsStore) throws -> Bool? {
        switch try settings.string(key) {
        case nil: nil
        case "0": false
        case "1": true
        case .some: throw CaptureControlError.corruptSetting(key)
        }
    }

    public var isEnabled: Bool { lock.withLock { enabled } }
    public var choices: Choices { lock.withLock { chosen } }

    /// Saves the choice first; if saving fails the current state stays and the error is thrown.
    public func setEnabled(_ value: Bool) throws {
        try settings?.set(value, for: Self.enabledKey)
        publish { enabled = value }
    }

    public func setTerminals(_ value: Terminals) throws {
        try settings?.set(value.rawValue, for: Self.terminalsKey)
        publish { chosen.terminals = value }
    }

    public func setProtectsEditors(_ value: Bool) throws {
        try settings?.set(value, for: Self.editorsKey)
        publish { chosen.protectsEditors = value }
    }

    /// Runs `observer` after every change, on the calling thread.
    public func observe(_ observer: @escaping @Sendable () -> Void) {
        lock.withLock { observers.append(observer) }
    }

    private func publish(_ change: () -> Void) {
        let toNotify: [@Sendable () -> Void] = lock.withLock {
            change()
            return observers
        }
        for observer in toNotify { observer() }
    }
}
