import SwiftUI

/// The content of the main window: a sidebar of areas and the selected area next to it.
public struct MainWindowView: View {
    @Bindable private var state: MainWindowState
    private let services: AppServicesModel
    private let coordinator: MainWindowCoordinator

    public init(coordinator: MainWindowCoordinator) {
        self.coordinator = coordinator
        state = coordinator.state
        services = coordinator.services
    }

    public var body: some View {
        NavigationSplitView {
            List(services.availableAreas, selection: $state.selectedArea) { area in
                Label {
                    Text(area.title)
                } icon: {
                    AreaIconTile(area: area)
                }
                .padding(.vertical, 3)
                .tag(area)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 200, max: 280)
        } detail: {
            detail
                .navigationTitle(state.selectedArea.title)
                // Every area gets the same tall title bar: without any toolbar item the system
                // draws a short bar with a small title, and the sidebar no longer reaches the top.
                .toolbar {
                    navigationToolbarItem
                    Self.placeholderToolbarItem
                }
        }
        .frame(minWidth: 760, minHeight: 480)
        // A module switched off while its area is open leaves the window on the default area.
        .onChange(of: services.enabledModules) {
            state.leaveUnavailableArea(in: services.availableAreas)
        }
    }

    /// Back and forward as one connected group. The shortcuts (Cmd-[ and Cmd-]) live in the menu.
    private var navigationToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            ControlGroup {
                Button {
                    coordinator.goBack()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .help("Back (⌘[)")
                .accessibilityLabel(String(localized: "Back"))
                .disabled(!coordinator.canGoBack)
                Button {
                    coordinator.goForward()
                } label: {
                    Label("Forward", systemImage: "chevron.right")
                }
                .help("Forward (⌘])")
                .accessibilityLabel(String(localized: "Forward"))
                .disabled(!coordinator.canGoForward)
            }
            .controlGroupStyle(.navigation)
        }
    }

    @ToolbarContentBuilder private static var placeholderToolbarItem: some ToolbarContent {
        // The API exists in the macOS 26 SDK only; older toolchains (the release runner) skip it.
        #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .automatic) { Color.clear.frame(width: 1, height: 1) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .automatic) { Color.clear.frame(width: 1, height: 1) }
            }
        #else
            ToolbarItem(placement: .automatic) { Color.clear.frame(width: 1, height: 1) }
        #endif
    }

    @ViewBuilder private var detail: some View {
        switch MainWindowDetail(
            status: services.status, area: state.selectedArea, pane: state.selectedSettingsPane)
        {
        case .opening:
            ProgressView(String(localized: "Opening the database …"))
        case .unavailable(let message):
            ContentUnavailableView(
                String(localized: "Clipboard unavailable"),
                systemImage: "exclamationmark.triangle",
                description: Text(message))
        case .about:
            AboutForm()
        case .areas:
            area
        }
    }

    /// The selected area, with every visited one kept alive behind it.
    private var area: some View {
        KeptAreasView(selected: state.selectedArea, available: services.availableAreas) {
            content(for: $0)
        }
    }

    @ViewBuilder private func content(for area: AppArea) -> some View {
        switch (area, services.services) {
        case (.templates, let services?):
            TemplatesAreaView(model: services.templates)
        case (.snippets, let services?):
            SnippetsAreaView(model: services.snippets)
        case (.settings, let services?):
            SettingsAreaView(
                model: services.settings, importer: services.importer, transfer: services.transfer,
                pane: $state.selectedSettingsPane)
        case (.clipboard, let services?):
            ClipboardAreaView(model: services.clipboard)
        case (.notes, let services?):
            NotesAreaView(model: services.notes)
        case (.pasteboards, let services?):
            PasteboardsAreaView(model: services.pasteboards)
        default:
            AreaPlaceholderView(area: area)
        }
    }
}

#Preview("Ready") {
    let services = AppServicesModel()
    return MainWindowView(
        coordinator: MainWindowCoordinator(
            state: MainWindowState(defaults: UserDefaults(suiteName: "preview")!),
            services: services))
}

#Preview("Unavailable") {
    let services = AppServicesModel()
    services.markUnavailable(
        String(localized: "Recording inactive: Database or settings unreadable"))
    return MainWindowView(
        coordinator: MainWindowCoordinator(
            state: MainWindowState(defaults: UserDefaults(suiteName: "preview")!),
            services: services))
}
