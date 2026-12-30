import AppKit
import ClipKnotUI
import SwiftUI

/// Owns the one main window. The window is created on first use, never at launch, so the app
/// still starts quietly in the menu bar (also when it is started at login), and closing it only
/// hides it: capture keeps running. It reports both to `DockPresence`, which owns the Dock icon.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private static let frameAutosaveName = "li.wuermli.clipknot.mainWindow"
    private static let defaultSize = NSSize(width: 1120, height: 720)

    private let coordinator: MainWindowCoordinator
    private let dockPresence: DockPresence
    private var window: NSWindow?

    init(coordinator: MainWindowCoordinator, dockPresence: DockPresence) {
        self.coordinator = coordinator
        self.dockPresence = dockPresence
        super.init()
        coordinator.presentWindow = { [weak self] in self?.present() }
        coordinator.dismissWindow = { [weak self] in self?.window?.performClose(nil) }
    }

    /// Shows the window, or brings the existing one forward. There is never a second window.
    func present() {
        let window = window ?? makeWindow()
        self.window = window
        // The Dock icon and the application menu are needed before the window comes forward.
        dockPresence.windowOpened(.main)
        // SwiftUI delivers the title only after its first render; without this a freshly made
        // window would show "Untitled" for that moment. Later changes still come from SwiftUI.
        window.title = coordinator.windowTitle
        // A window parked in the Dock is not brought back by ordering it front.
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Only closing (not minimising) the window reports it as gone; capture is not affected.
    func windowWillClose(_ notification: Notification) {
        dockPresence.windowClosed(.main)
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(
            rootView: MainWindowView(coordinator: coordinator))
        // The area's name becomes the window title and the toolbar items reach the window.
        hosting.sceneBridgingOptions = [.title, .toolbars]
        let window = NSWindow(contentViewController: hosting)
        // Full-size content is what lets the sidebar reach the top of the window and carry the
        // close, minimise and zoom buttons, like the system apps do.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(Self.defaultSize)
        window.center()
        // Naming the frame restores the size and position of the previous launch.
        window.setFrameAutosaveName(Self.frameAutosaveName)
        return window
    }
}
