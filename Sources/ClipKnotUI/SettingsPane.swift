import ClipKnotCore

/// An item of the settings sidebar, listed in declaration order: the app-wide settings, the
/// clipboard (always on), one item per module and "About". A switched-off module keeps its item,
/// because that is where it is switched on again.
public enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    // The raw value is stored as the last selected pane.
    case general
    case clipboard
    case snippets
    case notes
    case pasteboards
    case templates
    case about

    public var id: String { rawValue }

    /// The module the pane switches on and off; nil for panes without a switch.
    var module: AppModule? {
        area?.module
    }

    /// The area whose icon the pane shows; nil for "About", which belongs to none.
    private var area: AppArea? {
        switch self {
        case .general: .settings
        case .clipboard: .clipboard
        case .snippets: .snippets
        case .notes: .notes
        case .pasteboards: .pasteboards
        case .templates: .templates
        case .about: nil
        }
    }

    /// The SF Symbol of the sidebar icon.
    var symbolName: String {
        area?.symbolName ?? "info.circle"
    }

    /// The background colour of the sidebar icon tile.
    var tileColor: AreaTileColor {
        area?.tileColor ?? .teal
    }

    /// The label in the settings sidebar. A module pane carries the module's name.
    var title: String {
        if self == .general { return String(localized: "General") }
        guard let area else { return String(localized: "About") }
        return module?.title ?? area.title
    }

    /// The sections of the pane, top to bottom, below the module switch where there is one.
    var sections: [SettingsSection] {
        switch self {
        case .general:
            [
                .language, .start, .notifications, .tools, .appearance, .permissions,
                .scriptInterface, .textImport, .dataTransfer,
            ]
        case .clipboard: [.paste, .capture, .retention, .ignoring, .secrets, .bitwarden]
        case .snippets: [.snippetCapture]
        case .notes: [.noteColors]
        case .pasteboards, .templates: []
        case .about: [.appInfo, .projectLinks, .privacy, .licenses]
        }
    }

    /// Whether the sections can be operated: not while the pane's module is switched off.
    func areOptionsEnabled(modules: Set<AppModule>) -> Bool {
        module.map(modules.contains) ?? true
    }
}

/// A group of settings that belongs to exactly one pane.
enum SettingsSection: CaseIterable {
    case language, start, notifications, tools, appearance, permissions, scriptInterface, textImport
    case dataTransfer
    case paste, capture, retention, ignoring, secrets, bitwarden
    case snippetCapture
    case noteColors
    case appInfo, projectLinks, privacy, licenses
}
