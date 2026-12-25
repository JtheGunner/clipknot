import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ClipKnotCore

/// The permissions, secure input, focus and backspaces of an abbreviation expansion.
@MainActor
struct SystemExpansion: ExpansionSystem {
    /// A hanging app must not stall the key handling.
    private static let accessibilityTimeout: Float = 0.1

    var isInputMonitoringGranted: Bool { CGPreflightListenEventAccess() }
    var isAccessibilityGranted: Bool { AXIsProcessTrusted() }
    var isSecureInputEnabled: Bool { IsSecureEventInputEnabled() }
    var isOwnWindowKey: Bool { NSApp.keyWindow != nil }
    /// AppKit reports the window of every `runModal` session: alerts, open and save panels.
    var isOwnDialogOpen: Bool { NSApp.modalWindow != nil }

    func isOwnWindow(at point: CGPoint) -> Bool {
        // AppKit counts from the bottom of the primary screen, events from its top.
        guard let primary = NSScreen.screens.first else { return false }
        let screenPoint = NSPoint(x: point.x, y: primary.frame.maxY - point.y)
        // The window a click there would hit, of any app.
        let number = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        // The owning process, so that the menus of the template form count as well.
        guard number > 0,
            let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number))
                as? [[String: Any]],
            let owner = windows.first?[kCGWindowOwnerPID as String] as? pid_t
        else { return false }
        return owner == ProcessInfo.processInfo.processIdentifier
    }

    var frontmostApp: PasteTarget? {
        NSWorkspace.shared.frontmostApplication.map {
            PasteTarget(processID: $0.processIdentifier, bundleID: $0.bundleIdentifier)
        }
    }

    var focusedApp: PasteTarget? {
        guard let element = focused(kAXFocusedApplicationAttribute) else { return nil }
        var processID: pid_t = 0
        guard AXUIElementGetPid(element, &processID) == .success else { return nil }
        return PasteTarget(
            processID: processID,
            bundleID: NSRunningApplication(processIdentifier: processID)?.bundleIdentifier)
    }

    var isSecureFieldFocused: Bool? {
        guard let element = focused(kAXFocusedUIElementAttribute) else { return nil }
        let role = attribute(kAXRoleAttribute, of: element)
        guard role.result == .success else { return nil }
        let subrole = attribute(kAXSubroleAttribute, of: element)
        // Many elements have no subrole; any other failure leaves the answer open.
        guard [.success, .noValue, .attributeUnsupported].contains(subrole.result) else {
            return nil
        }
        return [role.value, subrole.value].contains(kAXSecureTextFieldSubrole)
    }

    var inputEventCount: UInt32 {
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        return types.reduce(0) {
            $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
        }
    }

    func sendBackspaces(_ count: Int) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = CGKeyCode(kVK_Delete)
        for _ in 0..<count {
            for keyDown in [true, false] {
                let event = CGEvent(
                    keyboardEventSource: source, virtualKey: key, keyDown: keyDown)
                // No modifiers: a held Option or Command would delete a word or a line.
                event?.flags = []
                SyntheticEvent.mark(event)
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    private func attribute(
        _ name: String, of element: AXUIElement
    ) -> (result: AXError, value: String?) {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return (result, value as? String)
    }

    private func focused(_ attribute: String) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, Self.accessibilityTimeout)
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(system, attribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, Self.accessibilityTimeout)
        return element
    }
}
