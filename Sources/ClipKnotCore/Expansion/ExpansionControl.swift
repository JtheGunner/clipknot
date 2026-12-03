import Foundation

/// Whether abbreviations are expanded, and in which apps they are not. Off until the user
/// switches it on. The choices are kept in the settings table. Safe to use from any thread.
public final class ExpansionControl: @unchecked Sendable {
    private static let enabledKey = "expansion.enabled"
    private static let excludedKey = "expansion.excludedApps"
    private static let bundleIDCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")

    /// Terminals and password managers: nothing typed there is read unless the user removes
    /// them from the list.
    public static let presetExcludedApps: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty",
        "com.github.wez.wezterm", "co.zeit.hyper",
        "com.apple.Passwords", "com.apple.keychainaccess", "com.bitwarden.desktop",
        "com.1password.1password", "com.agilebits.onepassword7", "org.keepassxc.keepassxc",
        "com.lastpass.lastpassmacdesktop", "in.sinew.Enpass-Desktop",
        "me.proton.pass.electron",
    ]

    private let settings: SettingsStore?
    /// Why the saved choices could not be read; while set, nothing can be changed.
    private let loadError: (any Error)?
    private let lock = NSLock()
    private var enabled: Bool
    private var excluded: Set<String>
    private var observers: [@Sendable () -> Void] = []

    /// Loads the saved choices. A value that cannot be read throws.
    public init(settings: SettingsStore) throws {
        self.settings = settings
        loadError = nil
        switch try settings.string(Self.enabledKey) {
        case nil, "0": enabled = false
        case "1": enabled = true
        case .some: throw CaptureControlError.corruptSetting(Self.enabledKey)
        }
        if let text = try settings.string(Self.excludedKey) {
            guard let apps = try? JSONDecoder().decode([String].self, from: Data(text.utf8)) else {
                throw CaptureControlError.corruptSetting(Self.excludedKey)
            }
            excluded = Set(apps)
        } else {
            excluded = Self.presetExcludedApps
        }
    }

    /// In-memory control without persistence, for tests and previews.
    public init(
        isEnabled: Bool = false, excludedApps: Set<String> = ExpansionControl.presetExcludedApps
    ) {
        settings = nil
        loadError = nil
        enabled = isEnabled
        excluded = excludedApps
    }

    private init(unreadable error: any Error) {
        settings = nil
        loadError = error
        enabled = false
        excluded = Self.presetExcludedApps
    }

    /// Loads the saved choices; when they cannot be read nothing is expanded and nothing can be
    /// switched on, because the list of excluded apps is unknown.
    public static func loadOrDisabled(
        settings: SettingsStore, onError: (Error) -> Void
    ) -> ExpansionControl {
        do {
            return try ExpansionControl(settings: settings)
        } catch {
            onError(error)
            return ExpansionControl(unreadable: error)
        }
    }

    /// False when the saved choices could not be read.
    public var isReadable: Bool { loadError == nil }

    public var isEnabled: Bool { lock.withLock { enabled } }

    /// The apps the user excluded; ClipKnot itself is excluded on top of these.
    public var excludedApps: Set<String> { lock.withLock { excluded } }

    /// Whether nothing may be read in this app. An app without a bundle identifier cannot be
    /// listed, so it counts as excluded.
    public func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID, bundleID != AppInfo.bundleIdentifier else { return true }
        return excludedApps.contains(bundleID)
    }

    /// Saves the choice first; if saving fails the current state stays and the error is thrown.
    public func setEnabled(_ value: Bool) throws {
        if let loadError { throw loadError }
        try settings?.set(value, for: Self.enabledKey)
        publish { enabled = value }
    }

    public func addExcludedApp(_ bundleID: String) throws {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 255,
            trimmed.unicodeScalars.allSatisfy(Self.bundleIDCharacters.contains)
        else { throw CaptureControlError.invalidBundleID }
        try saveExcluded(excludedApps.union([trimmed]))
    }

    public func removeExcludedApp(_ bundleID: String) throws {
        try saveExcluded(excludedApps.subtracting([bundleID]))
    }

    /// Runs `observer` after every change, on the calling thread.
    public func observe(_ observer: @escaping @Sendable () -> Void) {
        lock.withLock { observers.append(observer) }
    }

    private func saveExcluded(_ apps: Set<String>) throws {
        if let loadError { throw loadError }
        let data = try JSONEncoder().encode(apps.sorted())
        try settings?.set(String(decoding: data, as: UTF8.self), for: Self.excludedKey)
        publish { excluded = apps }
    }

    private func publish(_ change: () -> Void) {
        let toNotify: [@Sendable () -> Void] = lock.withLock {
            change()
            return observers
        }
        for observer in toNotify { observer() }
    }
}
