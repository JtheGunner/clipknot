import ClipKnotCore
import Foundation

/// The system's answer to ClipKnot showing notifications.
public enum NotificationPermission: Equatable, Sendable {
    case allowed
    case denied
    case notAsked
}

/// The collaborators of the settings area:the controls that hold each preference, plus the few
/// things only the app shell can do. Every default is an in-memory stand-in, so previews and
/// tests build without a database.
public struct SettingsServices {
    /// The look of the palette and the other floating windows; the shell applies it.
    public struct AppearanceAccess: Sendable {
        let current: @MainActor @Sendable () -> AppearanceSettings
        let update: @MainActor @Sendable (AppearanceSettings) throws -> Void

        public init(
            current: @escaping @MainActor @Sendable () -> AppearanceSettings = { .standard },
            update: @escaping @MainActor @Sendable (AppearanceSettings) throws -> Void = { _ in }
        ) {
            self.current = current
            self.update = update
        }
    }

    /// Whether the image text recognition runs. Switching it on also starts the backfill.
    public struct ImageTextAccess: Sendable {
        let isEnabled: @Sendable () -> Bool
        let setEnabled: @Sendable (Bool) throws -> Void

        public init(
            isEnabled: @escaping @Sendable () -> Bool = { false },
            setEnabled: @escaping @Sendable (Bool) throws -> Void = { _ in }
        ) {
            self.isEnabled = isEnabled
            self.setEnabled = setEnabled
        }
    }

    /// Whether the scriptable interface is on, and why it could not start when the switch is on.
    public struct ScriptInterfaceAccess: Sendable {
        let isOn: @Sendable () -> Bool
        let setOn: @Sendable (Bool) throws -> Void
        let problem: @Sendable () -> String?

        public init(
            isOn: @escaping @Sendable () -> Bool = { false },
            setOn: @escaping @Sendable (Bool) throws -> Void = { _ in },
            problem: @escaping @Sendable () -> String? = { nil }
        ) {
            self.isOn = isOn
            self.setOn = setOn
            self.problem = problem
        }
    }

    /// What the abbreviation expansion needs from the system. The shell is the only place that
    /// asks for real permissions.
    public struct ExpansionAccess: Sendable {
        /// False in a sandbox run, where no key is ever read.
        let isSupported: Bool
        let isInputMonitoringGranted: @MainActor @Sendable () -> Bool
        let isAccessibilityGranted: @MainActor @Sendable () -> Bool
        let requestInputMonitoring: @MainActor @Sendable () -> Void
        let requestAccessibility: @MainActor @Sendable () -> Void
        /// Opens a pane of the privacy settings, given its anchor.
        let openPrivacyPane: @MainActor @Sendable (String) -> Void

        public init(
            isSupported: Bool = false,
            isInputMonitoringGranted: @escaping @MainActor @Sendable () -> Bool = { false },
            isAccessibilityGranted: @escaping @MainActor @Sendable () -> Bool = { false },
            requestInputMonitoring: @escaping @MainActor @Sendable () -> Void = {},
            requestAccessibility: @escaping @MainActor @Sendable () -> Void = {},
            openPrivacyPane: @escaping @MainActor @Sendable (String) -> Void = { _ in }
        ) {
            self.isSupported = isSupported
            self.isInputMonitoringGranted = isInputMonitoringGranted
            self.isAccessibilityGranted = isAccessibilityGranted
            self.requestInputMonitoring = requestInputMonitoring
            self.requestAccessibility = requestAccessibility
            self.openPrivacyPane = openPrivacyPane
        }
    }

    /// Safe paste: what holds, what is going on, and what it needs from the system.
    public struct SafePasteAccess: Sendable {
        let control: SafePasteControl
        let rules: @MainActor @Sendable () -> SafePasteRules
        let state: @MainActor @Sendable () -> SafePasteState
        /// False in a sandbox run, where no key is ever read.
        let isKeyTapSupported: Bool
        /// Whether the paste keys are held back until the clipboard is ready.
        let isKeyTapRunning: @MainActor @Sendable () -> Bool
        let originalShortcut: @MainActor @Sendable () -> String
        let requestAccessibility: @MainActor @Sendable () -> Void
        let forgetAll: @MainActor @Sendable () -> Void

        public init(
            control: SafePasteControl = SafePasteControl(),
            rules: @escaping @MainActor @Sendable () -> SafePasteRules = { SafePasteRules() },
            state: @escaping @MainActor @Sendable () -> SafePasteState = { SafePasteState() },
            isKeyTapSupported: Bool = false,
            isKeyTapRunning: @escaping @MainActor @Sendable () -> Bool = { false },
            originalShortcut: @escaping @MainActor @Sendable () -> String = {
                ShortcutAction.pasteOriginal.defaultShortcut.display
            },
            requestAccessibility: @escaping @MainActor @Sendable () -> Void = {},
            forgetAll: @escaping @MainActor @Sendable () -> Void = {}
        ) {
            self.control = control
            self.rules = rules
            self.state = state
            self.isKeyTapSupported = isKeyTapSupported
            self.isKeyTapRunning = isKeyTapRunning
            self.originalShortcut = originalShortcut
            self.requestAccessibility = requestAccessibility
            self.forgetAll = forgetAll
        }
    }

    /// Whether the system lets ClipKnot show notifications, and the way to ask for it. The
    /// permission is nil when it cannot be read, as for a build without an app bundle.
    public struct NotificationPermissionAccess: Sendable {
        let current: @Sendable () async -> NotificationPermission?
        let request: @Sendable () async -> Void

        public init(
            current: @escaping @Sendable () async -> NotificationPermission? = { nil },
            request: @escaping @Sendable () async -> Void = {}
        ) {
            self.current = current
            self.request = request
        }
    }

    let copyNotification: CopyNotificationControl
    let notificationPermission: NotificationPermissionAccess
    let capture: CaptureControl
    let limits: CaptureLimits
    let retention: ClipboardRetention
    let paste: PasteControl
    let snippetCapture: SnippetCaptureControl
    let modules: ModuleSwitches
    let expansion: ExpansionControl
    let expansionAccess: ExpansionAccess
    let safePaste: SafePasteAccess
    let queue: PasteQueue
    let imageText: ImageTextAccess
    let scriptInterface: ScriptInterfaceAccess
    let appearance: AppearanceAccess
    let launchAtLogin: LaunchAtLoginController?
    let promoter: SnippetPromoter?
    /// For cleaning stored value remainders.
    let snippets: SnippetStore?
    let secrets: SecretParker?
    let bitwarden: BitwardenSync?
    let installer: any BitwardenInstalling
    let pasteboardAccess: any PasteboardAccessProvider
    let systemContext: SystemContext
    let readsSafariKey: String
    let defaults: UserDefaults
    let onPauseChanged: @MainActor @Sendable () -> Void
    /// Starts the app anew so a changed language applies; the app keeps running if it cannot.
    let onRelaunch: @MainActor @Sendable () -> Void
    let onShowQueue: @MainActor @Sendable () -> Void
    let onShowPalette: @MainActor @Sendable () -> Void
    let onShowShortcuts: @MainActor @Sendable () -> Void
    let onShowFilterEditor: @MainActor @Sendable () -> Void
    let onImageTextEnabled: @MainActor @Sendable () -> Void

    public init(
        capture: CaptureControl = CaptureControl(),
        limits: CaptureLimits = CaptureLimits(),
        retention: ClipboardRetention = ClipboardRetention(),
        paste: PasteControl = PasteControl(),
        snippetCapture: SnippetCaptureControl = SnippetCaptureControl(),
        modules: ModuleSwitches = ModuleSwitches(),
        expansion: ExpansionControl = ExpansionControl(),
        expansionAccess: ExpansionAccess = ExpansionAccess(),
        safePaste: SafePasteAccess = SafePasteAccess(),
        queue: PasteQueue = PasteQueue(),
        imageText: ImageTextAccess = ImageTextAccess(),
        scriptInterface: ScriptInterfaceAccess = ScriptInterfaceAccess(),
        copyNotification: CopyNotificationControl = CopyNotificationControl(),
        notificationPermission: NotificationPermissionAccess = NotificationPermissionAccess(),
        appearance: AppearanceAccess = AppearanceAccess(),
        launchAtLogin: LaunchAtLoginController? = nil,
        promoter: SnippetPromoter? = nil,
        snippets: SnippetStore? = nil,
        secrets: SecretParker? = nil,
        bitwarden: BitwardenSync? = nil,
        installer: any BitwardenInstalling = HomebrewBitwardenInstaller(),
        pasteboardAccess: any PasteboardAccessProvider = SystemPasteboardAccessProvider(),
        systemContext: SystemContext = SystemContext(),
        readsSafariKey: String = "readsSafariContext",
        defaults: UserDefaults = .standard,
        onPauseChanged: @escaping @MainActor @Sendable () -> Void = {},
        onRelaunch: @escaping @MainActor @Sendable () -> Void = {},
        onShowQueue: @escaping @MainActor @Sendable () -> Void = {},
        onShowPalette: @escaping @MainActor @Sendable () -> Void = {},
        onShowShortcuts: @escaping @MainActor @Sendable () -> Void = {},
        onShowFilterEditor: @escaping @MainActor @Sendable () -> Void = {},
        onImageTextEnabled: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        self.copyNotification = copyNotification
        self.notificationPermission = notificationPermission
        self.capture = capture
        self.limits = limits
        self.retention = retention
        self.paste = paste
        self.snippetCapture = snippetCapture
        self.modules = modules
        self.expansion = expansion
        self.expansionAccess = expansionAccess
        self.safePaste = safePaste
        self.queue = queue
        self.imageText = imageText
        self.scriptInterface = scriptInterface
        self.appearance = appearance
        self.launchAtLogin = launchAtLogin
        self.promoter = promoter
        self.snippets = snippets
        self.secrets = secrets
        self.bitwarden = bitwarden
        self.installer = installer
        self.pasteboardAccess = pasteboardAccess
        self.systemContext = systemContext
        self.readsSafariKey = readsSafariKey
        self.defaults = defaults
        self.onPauseChanged = onPauseChanged
        self.onRelaunch = onRelaunch
        self.onShowQueue = onShowQueue
        self.onShowPalette = onShowPalette
        self.onShowShortcuts = onShowShortcuts
        self.onShowFilterEditor = onShowFilterEditor
        self.onImageTextEnabled = onImageTextEnabled
    }
}
