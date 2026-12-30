import Testing

@testable import ClipKnotUI

@Suite struct BackgroundPresenceTests {
    @Test func noOpenWindowHidesDockIcon() {
        #expect(BackgroundPresence.mode(openWindows: []) == .accessory)
    }

    @Test(arguments: DockWindow.allCases)
    func anyOpenWindowShowsDockIcon(window: DockWindow) {
        #expect(BackgroundPresence.mode(openWindows: [window]) == .regular)
    }

    @Test func shortcutOnlyClosesWindow() {
        #expect(BackgroundPresence.quitAction(from: .applicationMenuShortcut) == .closeWindow)
    }

    @Test func statusMenuTerminates() {
        #expect(BackgroundPresence.quitAction(from: .statusMenu) == .terminate)
    }
}

@MainActor
@Suite struct DockPresenceTests {
    /// Records every switch the presence asks the system for.
    @MainActor
    private final class Switches {
        var modes: [PresenceMode] = []
    }

    private let switches: Switches
    private let presence: DockPresence

    init() {
        let switches = Switches()
        self.switches = switches
        presence = DockPresence { switches.modes.append($0) }
    }

    @Test func launchSwitchesNothing() {
        #expect(switches.modes.isEmpty)
    }

    @Test(arguments: DockWindow.allCases)
    func singleWindowShowsAndHidesDockIcon(window: DockWindow) {
        presence.windowOpened(window)
        #expect(switches.modes == [.regular])
        presence.windowClosed(window)
        #expect(switches.modes == [.regular, .accessory])
    }

    /// Nothing at all is asked of the system while another window stays, so that window is
    /// neither hidden nor deactivated.
    @Test(arguments: [DockWindow.filterEditor, .shortcuts])
    func closingMainWindowKeepsDockIconForOtherWindow(other: DockWindow) {
        presence.windowOpened(.main)
        presence.windowOpened(other)
        presence.windowClosed(.main)
        #expect(switches.modes == [.regular])
        presence.windowClosed(other)
        #expect(switches.modes == [.regular, .accessory])
    }

    @Test func dockIconGoesWithLastWindowInAnyOrder() {
        let orders: [[DockWindow]] = [
            [.main, .filterEditor, .shortcuts], [.main, .shortcuts, .filterEditor],
            [.filterEditor, .main, .shortcuts], [.filterEditor, .shortcuts, .main],
            [.shortcuts, .main, .filterEditor], [.shortcuts, .filterEditor, .main],
        ]
        for opening in orders {
            for closing in orders {
                switches.modes = []
                for window in opening { presence.windowOpened(window) }
                for window in closing.dropLast() { presence.windowClosed(window) }
                #expect(switches.modes == [.regular], "\(opening) then \(closing)")
                presence.windowClosed(closing[2])
                #expect(switches.modes == [.regular, .accessory], "\(opening) then \(closing)")
            }
        }
    }

    /// Showing a window that is already open reports it again; one close still ends it.
    @Test func windowShownTwiceClosesOnce() {
        presence.windowOpened(.filterEditor)
        presence.windowOpened(.filterEditor)
        presence.windowClosed(.filterEditor)
        #expect(switches.modes == [.regular, .accessory])
    }

    /// Cmd-Q asks the main window to close even when it is closed already.
    @Test func closingMainWindowTwiceKeepsDockIconForOtherWindow() {
        presence.windowOpened(.main)
        presence.windowOpened(.shortcuts)
        presence.windowClosed(.main)
        presence.windowClosed(.main)
        #expect(switches.modes == [.regular])
    }

    @Test func closingWithoutOpenWindowSwitchesNothing() {
        presence.windowClosed(.main)
        #expect(switches.modes.isEmpty)
    }

    @Test func reopenedWindowShowsDockIconAgain() {
        presence.windowOpened(.shortcuts)
        presence.windowClosed(.shortcuts)
        presence.windowOpened(.shortcuts)
        #expect(switches.modes == [.regular, .accessory, .regular])
    }
}
