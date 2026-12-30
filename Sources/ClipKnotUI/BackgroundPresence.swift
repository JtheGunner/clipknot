/// How the app shows itself to the system: with a Dock icon and menu bar, or only as a menu-bar item.
public enum PresenceMode: Equatable, Sendable {
    /// Dock icon and application menu.
    case regular
    /// No Dock icon and no application menu; the status item stays.
    case accessory
}

/// What a request to quit does.
public enum QuitAction: Equatable, Sendable {
    /// Only the main window closes; capture keeps running.
    case closeWindow
    /// The app ends and its cleanup steps run.
    case terminate
}

/// Where a request to quit came from.
public enum QuitSource: Equatable, Sendable {
    /// The Cmd-Q shortcut of the application menu.
    case applicationMenuShortcut
    /// The "ClipKnot beenden" entry of the status menu.
    case statusMenu
}

/// The windows that ask for a Dock icon. The palette, the floating notes and the notices are not
/// among them: they show up over other apps without turning ClipKnot into a regular one.
public enum DockWindow: CaseIterable, Sendable {
    case main
    case filterEditor
    case shortcuts
}

/// The decisions behind background operation: the app lives in the menu bar and only shows a Dock
/// icon while one of its regular windows is open.
public enum BackgroundPresence {
    /// The Dock icon stays while any window is open, minimised windows included.
    public static func mode(openWindows: Set<DockWindow>) -> PresenceMode {
        openWindows.isEmpty ? .accessory : .regular
    }

    /// Only the status menu ends the app; the shortcut closes the main window, or does nothing
    /// when that window is not open.
    public static func quitAction(from source: QuitSource) -> QuitAction {
        switch source {
        case .applicationMenuShortcut: .closeWindow
        case .statusMenu: .terminate
        }
    }
}

/// Keeps track of the open windows and switches the app between its two modes. The window
/// controllers report opening and closing; minimising is neither.
@MainActor
public final class DockPresence {
    private var openWindows: Set<DockWindow> = []
    private let apply: @MainActor (PresenceMode) -> Void

    /// The app starts without a Dock icon. `apply` is only called when the mode changes.
    public init(apply: @escaping @MainActor (PresenceMode) -> Void) {
        self.apply = apply
    }

    /// Call this before the window comes forward, so that the Dock icon and the application menu
    /// are there by then. Reporting an open window again changes nothing.
    public func windowOpened(_ window: DockWindow) {
        update(openWindows.union([window]))
    }

    /// Reporting a closed window again changes nothing.
    public func windowClosed(_ window: DockWindow) {
        update(openWindows.subtracting([window]))
    }

    private func update(_ windows: Set<DockWindow>) {
        let previousMode = BackgroundPresence.mode(openWindows: openWindows)
        openWindows = windows
        let mode = BackgroundPresence.mode(openWindows: windows)
        if mode != previousMode { apply(mode) }
    }
}
