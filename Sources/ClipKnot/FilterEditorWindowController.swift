import AppKit
import ClipKnotCore
import ClipKnotUI
import SwiftUI

/// The window of the filter editor. The editor itself is SwiftUI; this only owns the window.
@MainActor
final class FilterEditorWindowController: NSObject, NSWindowDelegate {
    private static let frameAutosaveName = "li.wuermli.clipknot.filterEditorWindow"

    private let model: FilterEditorModel
    private let dockPresence: DockPresence
    private var window: NSWindow?

    init(store: CustomFilterStore, dockPresence: DockPresence) {
        model = FilterEditorModel(store: store)
        self.dockPresence = dockPresence
        super.init()
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        model.reload()
        dockPresence.windowOpened(.filterEditor)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        dockPresence.windowClosed(.filterEditor)
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: FilterEditorView(model: model))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Filter"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 900, height: 600))
        if !window.setFrameUsingName(Self.frameAutosaveName) { window.center() }
        window.setFrameAutosaveName(Self.frameAutosaveName)
        return window
    }
}
