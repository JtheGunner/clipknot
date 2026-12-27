import Foundation

/// The parts of an expansion that ask or touch the system, replaceable in tests.
@MainActor
public protocol ExpansionSystem {
    /// Needed to read keys.
    var isInputMonitoringGranted: Bool { get }
    /// Needed to send backspaces and Command+V.
    var isAccessibilityGranted: Bool { get }
    /// Whether an app asked the system to keep keystrokes private, as password fields do.
    var isSecureInputEnabled: Bool { get }
    /// Whether a window or panel of ClipKnot takes the keyboard.
    var isOwnWindowKey: Bool { get }
    /// Whether a modal dialog of ClipKnot is open, whether or not it has the keyboard.
    var isOwnDialogOpen: Bool { get }
    /// Whether a click at this point, in global display coordinates with the origin at the top
    /// left, hits a window of ClipKnot. False when unknown.
    func isOwnWindow(at point: CGPoint) -> Bool
    var frontmostApp: PasteTarget? { get }
    /// The app holding the keyboard focus, which for a panel is not the frontmost one; nil when
    /// unknown.
    var focusedApp: PasteTarget? { get }
    /// Whether the focused element is a secure text field; nil when unknown.
    var isSecureFieldFocused: Bool? { get }
    /// How many keys and mouse buttons were pressed so far. The system counts them as they
    /// happen, also while the tap has not reported them yet. The value wraps around.
    var inputEventCount: UInt32 { get }
    func sendBackspaces(_ count: Int)
}

/// What the event tap reports.
public enum TapEvent: Sendable, Equatable {
    case key(KeyStroke)
    /// A mouse button went down here, in global display coordinates.
    case mouseDown(at: CGPoint)
    /// The system disabled the tap for a moment, so events may be missing.
    case interrupted
}

/// A listen-only tap on the keyboard and the mouse buttons.
@MainActor
public protocol KeyTap: AnyObject {
    var isRunning: Bool { get }
    /// Returns whether the tap could be created.
    @discardableResult
    func start(_ handler: @escaping @MainActor (TapEvent) -> Void) -> Bool
    func stop()
}
