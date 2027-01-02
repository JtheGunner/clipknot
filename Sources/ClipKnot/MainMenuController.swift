import AppKit
import ClipKnotCore
import ClipKnotUI

/// Builds the application menu bar (App, Edit, View, Window) that a regular app shows while it is
/// active. The menu-bar icon's own menu is separate and lives in `StatusItemController`.
@MainActor
final class MainMenuController: NSObject, NSMenuItemValidation {
    private let coordinator: MainWindowCoordinator
    private let viewMenu = NSMenu(title: String(localized: "View"))

    init(coordinator: MainWindowCoordinator) {
        self.coordinator = coordinator
    }

    func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()
        for submenu in [makeAppMenu(), makeEditMenu(), makeViewMenu(), makeWindowMenu()] {
            let item = NSMenuItem()
            item.submenu = submenu
            mainMenu.addItem(item)
        }
        followAvailableAreas()
        return mainMenu
    }

    /// The area items follow the modules: switching one off removes its item at once.
    private func followAvailableAreas() {
        withObservationTracking {
            _ = coordinator.services.availableAreas
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.fillViewMenu()
                self?.followAvailableAreas()
            }
        }
    }

    private func makeAppMenu() -> NSMenu {
        let name = AppInfo.name
        let menu = NSMenu(title: name)
        let about = NSMenuItem(
            title: String(localized: "About \(name)"), action: #selector(showAbout),
            keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(.separator())
        let settings = NSMenuItem(
            title: String(localized: "Settings …"), action: #selector(showSettings),
            keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Hide \(name)"), action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h")
        let hideOthers = menu.addItem(
            withTitle: String(localized: "Hide Others"),
            action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(
            withTitle: String(localized: "Show All"),
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: "")
        menu.addItem(.separator())
        // Cmd-Q only closes the window; ending the app is the status menu's "ClipKnot beenden".
        let close = menu.addItem(
            withTitle: String(localized: "Close Window"), action: #selector(closeMainWindow),
            keyEquivalent: "q")
        close.target = self
        return menu
    }

    @objc private func closeMainWindow() {
        guard BackgroundPresence.quitAction(from: .applicationMenuShortcut) == .closeWindow
        else { return }
        coordinator.dismissWindow?()
    }

    /// Text fields in the window need the standard editing commands.
    private func makeEditMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Edit"))
        menu.addItem(
            withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = menu.addItem(
            withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)),
            keyEquivalent: "x")
        menu.addItem(
            withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)),
            keyEquivalent: "c")
        menu.addItem(
            withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)),
            keyEquivalent: "v")
        menu.addItem(
            withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a")
        return menu
    }

    private func makeViewMenu() -> NSMenu {
        fillViewMenu()
        return viewMenu
    }

    private func fillViewMenu() {
        let menu = viewMenu
        menu.removeAllItems()
        menu.addItem(
            withTitle: String(localized: "Show or hide the sidebar"),
            action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s"
        ).keyEquivalentModifierMask = [.command, .control]
        menu.addItem(.separator())
        for (title, action, key) in [
            (String(localized: "Back"), #selector(goBack), "["),
            (String(localized: "Forward"), #selector(goForward), "]"),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for (index, area) in coordinator.services.availableAreas.enumerated() {
            let item = NSMenuItem(
                title: area.title, action: #selector(showArea(_:)), keyEquivalent: "\(index + 1)")
            item.target = self
            item.representedObject = area.rawValue
            menu.addItem(item)
        }
    }

    private func makeWindowMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Window"))
        menu.addItem(
            withTitle: String(localized: "Minimize"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m")
        menu.addItem(
            withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        NSApp.windowsMenu = menu
        return menu
    }

    @objc private func showAbout() {
        coordinator.showSettings(.about)
    }

    @objc private func showSettings() {
        coordinator.show(.settings)
    }

    @objc private func goBack() {
        coordinator.goBack()
    }

    @objc private func goForward() {
        coordinator.goForward()
    }

    @objc private func showArea(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
            let area = AppArea(rawValue: rawValue)
        else { return }
        coordinator.show(area)
    }

    /// Back and forward are only enabled with a target. Their key equivalents are menu items, so
    /// they also work while a text field has focus.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(goBack): coordinator.canGoBack
        case #selector(goForward): coordinator.canGoForward
        default: true
        }
    }
}
