import AppKit
import ApplicationServices
import ClipKnotCore

extension SafePasteTargetSource {
    /// A hanging app must not hold a paste up for long.
    private static let accessibilityTimeout: Float = 0.1

    /// Reads what is in front. It has a context of its own, so that a browser the clipboard history
    /// is still waiting for does not count as one that cannot be read.
    static func system() -> SafePasteTargetSource {
        let environment = SystemContext().environment
        return SafePasteTargetSource(
            frontmostApp: { NSWorkspace.shared.frontmostApplication.map(app) },
            focusedApp: {
                focusedProcess().flatMap { NSRunningApplication(processIdentifier: $0) }.map(app)
            },
            windowTitle: environment.windowTitle,
            browserAddress: { bundleID in
                guard let script = BrowserCatalog.script(forBundleID: bundleID),
                    let address = environment.browserAddress(script, bundleID),
                    // The address of a private window is not asked for, so the page is unknown.
                    address != BrowserCatalog.privateMarker
                else { return nil }
                return address
            },
            processes: { TerminalPrograms.inForeground(of: $0) })
    }

    /// A program without a bundle is known by the name of its file.
    private static func app(_ app: NSRunningApplication) -> App {
        App(
            bundleID: app.bundleIdentifier ?? app.executableURL?.lastPathComponent,
            processID: app.processIdentifier)
    }

    private static func focusedProcess() -> pid_t? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, accessibilityTimeout)
        var value: CFTypeRef?
        var processID: pid_t = 0
        guard
            AXUIElementCopyAttributeValue(
                system, kAXFocusedApplicationAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXUIElementGetTypeID(),
            AXUIElementGetPid(value as! AXUIElement, &processID) == .success
        else { return nil }
        return processID
    }
}
