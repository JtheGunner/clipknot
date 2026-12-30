import AppKit
import ClipKnotCore
import SwiftUI
import Testing

@testable import ClipKnotUI

/// A window off every screen that counts the popovers opened in it. They follow the window off the
/// screens, and are transparent in case AppKit moves one back.
private final class PopoverCountingWindow: OffScreenKeyWindow {
    /// How often a popover was opened. One that points at a view outside the window opens and closes
    /// several times in a row, and chance decides whether it ends open.
    private(set) var popoverOpenings = 0

    override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
        popoverOpenings += 1
        childWin.alphaValue = 0
        childWin.ignoresMouseEvents = true
        super.addChildWindow(childWin, ordered: place)
    }

    @objc func showWithoutFading(_ notification: Notification) {
        (notification.object as? NSPopover)?.animates = false
    }
}

/// The main window with its real toolbar, off every screen. The clipboard holds four entries, two of
/// them in the pasteboard "Alpha".
@MainActor private final class HostedMainWindow {
    let services: AppServices
    let state: MainWindowState
    let window: PopoverCountingWindow

    init(width: CGFloat, showsSidebar: Bool = true) async throws {
        let id = UUID().uuidString
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("ToolbarSearchWindowTests-\(id).db").path
        let database = try Database(path: path, key: Data(repeating: 7, count: 32))
        try Schema.migrator.migrate(database)
        let contents = ContentStore(database: database)
        let store = PasteboardStore(database: database)
        let board = try store.create(name: "Alpha")
        for text in ["apple pie", "apple tart"] {
            try store.add(contentID: try contents.record(text: text).contentID, to: board.id)
        }
        _ = try contents.record(text: "pie chart")
        _ = try contents.record(text: "pear")
        services = AppServices(database: database)
        let servicesModel = AppServicesModel()
        servicesModel.markReady(services)
        state = MainWindowState(
            defaults: try #require(UserDefaults(suiteName: "ToolbarSearchWindowTests-\(id)")))
        let coordinator = MainWindowCoordinator(state: state, services: servicesModel)

        // Set up as `MainWindowController` does.
        let hosting = NSHostingController(rootView: MainWindowView(coordinator: coordinator))
        hosting.sceneBridgingOptions = [.title, .toolbars]
        window = PopoverCountingWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.title = coordinator.windowTitle
        // A popover that fades in would undo the transparency.
        NotificationCenter.default.addObserver(
            window, selector: #selector(PopoverCountingWindow.showWithoutFading),
            name: NSPopover.willShowNotification, object: nil)
        window.setContentSize(NSSize(width: width, height: 600))
        window.showOffScreen()
        try await settle()
        if !showsSidebar {
            let content = try #require(window.contentView)
            let split = try #require(Self.first(NSSplitView.self, in: content))
            let controller = try #require(split.delegate as? NSSplitViewController)
            try #require(controller.splitViewItems.first).isCollapsed = true
            try await settle()
        }
    }

    func settle() async throws {
        try await TurnWait.settle(window, for: .milliseconds(400))
    }

    /// Closes the window with an open popover, which would otherwise stay until the process ends.
    func close() {
        for popover in window.childWindows ?? [] { popover.close() }
        window.close()
    }

    func resize(toWidth width: CGFloat) async throws {
        window.setContentSize(NSSize(width: width, height: 600))
        try await settle()
    }

    /// The search terms of the areas that have one.
    var searchTexts: [AppArea: String] {
        let texts: [AppArea: String] = [
            .clipboard: services.clipboard.query, .snippets: services.snippets.query.text,
            .notes: services.notes.searchText, .pasteboards: services.pasteboards.searchText,
            .templates: services.templates.searchText,
        ]
        return texts.filter { !$0.value.isEmpty }
    }

    /// Whether the toolbar has moved the search button into the overflow menu.
    var hasFindInOverflowMenu: Bool {
        get throws { try !findItem.isVisible }
    }

    private var findItem: NSToolbarItem {
        get throws { try #require(window.toolbar?.items.first { $0.label == "Find" }) }
    }

    func pressCommandF() throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "f",
                charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
        #expect(window.performKeyEquivalent(with: event))
    }

    /// Chooses "Find" as a click in the overflow menu does.
    func chooseFindInOverflowMenu() throws {
        let entry = try #require(try findItem.menuFormRepresentation)
        let action = try #require(entry.action)
        #expect(NSApplication.shared.sendAction(action, to: entry.target, from: entry))
    }

    /// The editor of the search field in the open popover; nil unless the field has the focus.
    var focusedSearchEditor: NSTextView? {
        guard let popover = window.childWindows?.last,
            let editor = popover.firstResponder as? NSTextView, editor.isFieldEditor
        else { return nil }
        return editor
    }

    var isSearchOpen: Bool { window.childWindows?.isEmpty == false }

    func waitForFocusedSearch() async throws {
        try await TurnWait.require(
            "the search field to have the focus", layingOut: window, deadline: .seconds(10)
        ) { focusedSearchEditor != nil }
        let windows = [window] + (window.childWindows ?? [])
        for window in windows {
            #expect(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })
        }
    }

    func waitForClosedSearch() async throws {
        try await TurnWait.require(
            "the search to close", layingOut: window, deadline: .seconds(10)
        ) { !isSearchOpen }
    }

    /// Waits for the focus to stay in the search field, then types as a user does.
    func typeIntoSearch(_ text: String) async throws {
        try await settle()
        try await waitForFocusedSearch()
        let editor = try #require(focusedSearchEditor)
        editor.insertText(text, replacementRange: editor.selectedRange())
        try await settle()
    }

    private static func first<Found: NSView>(_ type: Found.Type, in view: NSView) -> Found? {
        if let found = view as? Found { return found }
        return view.subviews.lazy.compactMap { first(type, in: $0) }.first
    }
}

extension KeyboardFocusTests {
    @MainActor
    @Suite("Search in the toolbar of the main window", .serialized)
    struct ToolbarSearchWindowTests {
        /// The window starts wide: a button that had been in the toolbar before it moved into the
        /// overflow menu opened a popover that closed again at once.
        @Test(arguments: [760, 900, 1024, 1500], [true, false])
        func commandFOpensTheFocusedField(width: Int, showsSidebar: Bool) async throws {
            let hosted = try await HostedMainWindow(width: 1500, showsSidebar: showsSidebar)
            defer { hosted.close() }
            let model = hosted.services.clipboard
            try await hosted.resize(toWidth: CGFloat(width))
            model.setDayFilter(try #require(model.dayChoices.first).day)
            model.setPasteboardFilter(id: try #require(model.pasteboardChoices.first).id)
            try await hosted.settle()
            if width == 760 { #expect(try hosted.hasFindInOverflowMenu) }
            if width == 1500 { #expect(try !hosted.hasFindInOverflowMenu) }
            // Older systems space the toolbar differently.
            if #available(macOS 26.0, *), width == 900 || (width == 1024 && showsSidebar) {
                #expect(try hosted.hasFindInOverflowMenu)
            }

            try hosted.pressCommandF()
            try await hosted.typeIntoSearch("pie")

            #expect(hosted.window.popoverOpenings == 1)
            #expect(model.query == "pie")
            #expect(model.rows.map(\.row.title) == ["apple pie"])
        }

        @Test(arguments: [760, 1024, 1500])
        func commandFClosesTheOpenFieldAndOpensItAgain(width: Int) async throws {
            let hosted = try await HostedMainWindow(width: 1500)
            defer { hosted.close() }
            try await hosted.resize(toWidth: CGFloat(width))

            try hosted.pressCommandF()
            try await hosted.waitForFocusedSearch()
            try hosted.pressCommandF()
            try await hosted.waitForClosedSearch()
            try hosted.pressCommandF()
            try await hosted.waitForFocusedSearch()

            #expect(hosted.window.popoverOpenings == 2)
        }

        /// The field stays open below the overflow menu while the button returns to the toolbar.
        @Test func commandFClosesTheFieldAfterTheWindowWasWidened() async throws {
            let hosted = try await HostedMainWindow(width: 760)
            defer { hosted.close() }
            try #require(try hosted.hasFindInOverflowMenu)
            try hosted.pressCommandF()
            try await hosted.waitForFocusedSearch()

            try await hosted.resize(toWidth: 1500)
            try #require(try !hosted.hasFindInOverflowMenu)
            try #require(hosted.isSearchOpen)
            try hosted.pressCommandF()
            try await hosted.settle()
            try await hosted.waitForClosedSearch()

            #expect(hosted.window.popoverOpenings == 1)
        }

        /// The field closes by itself with the button it points at.
        @Test func commandFOpensTheFieldAgainAfterTheWindowWasNarrowed() async throws {
            let hosted = try await HostedMainWindow(width: 1500)
            defer { hosted.close() }
            try hosted.pressCommandF()
            try await hosted.waitForFocusedSearch()

            try await hosted.resize(toWidth: 760)
            try await hosted.waitForClosedSearch()
            try hosted.pressCommandF()
            try await hosted.typeIntoSearch("pie")

            #expect(hosted.services.clipboard.query == "pie")
        }

        @Test(arguments: [760, 1024])
        func findInTheOverflowMenuOpensTheFocusedField(width: Int) async throws {
            let hosted = try await HostedMainWindow(width: 1500)
            defer { hosted.close() }
            let model = hosted.services.clipboard
            model.setDayFilter(try #require(model.dayChoices.first).day)
            try await hosted.resize(toWidth: CGFloat(width))
            if width == 760 { #expect(try hosted.hasFindInOverflowMenu) }
            if #available(macOS 26.0, *) { #expect(try hosted.hasFindInOverflowMenu) }

            try hosted.chooseFindInOverflowMenu()
            try await hosted.typeIntoSearch("pie")

            #expect(hosted.window.popoverOpenings == 1)
            #expect(model.query == "pie")
        }

        /// Every area with a search is visited, so all of them are alive behind the shown one.
        @Test(
            arguments: [AppArea.clipboard, .snippets, .notes, .pasteboards, .templates],
            [760, 1500])
        func commandFSearchesTheShownAreaOnly(area: AppArea, width: Int) async throws {
            let hosted = try await HostedMainWindow(width: CGFloat(width))
            defer { hosted.close() }
            for visited in [AppArea.snippets, .notes, .pasteboards, .templates, .clipboard, area] {
                hosted.state.selectedArea = visited
                try await hosted.settle()
            }

            try hosted.pressCommandF()
            try await hosted.typeIntoSearch("pie")

            #expect(hosted.searchTexts == [area: "pie"])
            #expect(hosted.window.childWindows?.count == 1)
        }

        @Test(arguments: [760, 1500])
        func leavingTheAreaClosesItsSearch(width: Int) async throws {
            let hosted = try await HostedMainWindow(width: CGFloat(width))
            defer { hosted.close() }
            try hosted.pressCommandF()
            try await hosted.waitForFocusedSearch()

            hosted.state.selectedArea = .snippets
            try await hosted.waitForClosedSearch()

            hosted.state.selectedArea = .clipboard
            try await hosted.settle()
            #expect(!hosted.isSearchOpen)
        }
    }
}
