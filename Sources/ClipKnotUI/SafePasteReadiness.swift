/// What safe paste can do with the permissions it has.
public enum SafePasteReadiness: Equatable, Sendable {
    /// The paste keys are held back until the clipboard is ready.
    case held
    /// Without Accessibility ClipKnot cannot see where a paste goes.
    case nothingReplaced
    /// Secrets are replaced, but ⌘V is not held back. macOS 27.3 asks for Input Monitoring there.
    case needsInputMonitoring
    /// Everything is granted, and macOS applies it to the next start of the app.
    case needsRestart

    public init(
        isKeyTapRunning: Bool, isAccessibilityGranted: Bool, isInputMonitoringGranted: Bool
    ) {
        if isKeyTapRunning {
            self = .held
        } else if !isAccessibilityGranted {
            self = .nothingReplaced
        } else {
            self = isInputMonitoringGranted ? .needsRestart : .needsInputMonitoring
        }
    }
}
