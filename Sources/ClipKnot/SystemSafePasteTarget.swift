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
            isAllowed: { AXIsProcessTrusted() },
            frontmostApp: { NSWorkspace.shared.frontmostApplication.map(app) },
            focusedApp: {
                focusedProcess().flatMap { NSRunningApplication(processIdentifier: $0) }.map(app)
            },
            windowTitle: environment.windowTitle,
            pageAddresses: pageAddresses,
            browserAddress: { bundleID in
                guard let script = BrowserCatalog.script(forBundleID: bundleID),
                    let address = environment.browserAddress(script, bundleID),
                    address != BrowserCatalog.privateMarker
                else { return nil }
                return address
            },
            processes: { TerminalPrograms.inForeground(of: $0) },
            isInTextWindow: {
                let path = focusPath(of: $0, depth: SafePasteEditorFocus.depth)
                return path.isEmpty ? nil : SafePasteEditorFocus.isTextWindow(path)
            },
            isInAddressBar: {
                SafePasteEditorFocus.isAddressBar(
                    focusPath(of: $0, depth: SafePasteEditorFocus.addressBarDepth))
            })
    }

    /// A program without a bundle is known by the name of its file.
    private static func app(_ app: NSRunningApplication) -> App {
        App(
            bundleID: app.bundleIdentifier ?? app.executableURL?.lastPathComponent,
            processID: app.processIdentifier)
    }

    /// The element with the keyboard and those around it. Roles, labels and classes only: what is
    /// written in them is not read.
    private static func focusPath(
        of processID: pid_t, depth: Int
    ) -> [SafePasteEditorFocus.Element] {
        guard AXIsProcessTrusted() else { return [] }
        var path: [SafePasteEditorFocus.Element] = []
        var next = element(
            kAXFocusedUIElementAttribute, of: AXUIElementCreateApplication(processID))
        while let current = next, path.count < depth {
            guard let role = value(kAXRoleAttribute, of: current) as? String else { break }
            path.append(
                SafePasteEditorFocus.Element(
                    role: role,
                    label: value(kAXDescriptionAttribute, of: current) as? String ?? "",
                    classes: value("AXDOMClassList", of: current) as? [String] ?? []))
            // Neither what is around a page nor what is around a window tells more.
            if role == "AXWebArea" || role == "AXWindow" { break }
            next = element(kAXParentAttribute, of: current)
        }
        return path
    }

    /// How far a page is followed outwards; pages are nested deeply.
    private static let pageDepth = 200

    /// Used to tell an AI chat from any other page and forgotten after that, so this also reads
    /// private windows.
    private static func pageAddresses(of processID: pid_t) -> [String] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(processID)
        var addresses: [String] = []
        var next = element(kAXFocusedUIElementAttribute, of: app)
        for _ in 0..<pageDepth {
            guard let current = next, let role = value(kAXRoleAttribute, of: current) as? String
            else { break }
            if role == "AXWebArea",
                let address = (value(kAXURLAttribute, of: current) as? URL)?.absoluteString
            {
                addresses.append(address)
            }
            if role == "AXWindow" { break }
            next = element(kAXParentAttribute, of: current)
        }
        if addresses.isEmpty,
            let window = element(kAXFocusedWindowAttribute, of: app),
            let address = value(kAXDocumentAttribute, of: window) as? String, !address.isEmpty
        {
            addresses.append(address)
        }
        return addresses
    }

    private static func element(_ name: String, of parent: AXUIElement) -> AXUIElement? {
        guard let value = value(name, of: parent), CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    private static func value(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, accessibilityTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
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
