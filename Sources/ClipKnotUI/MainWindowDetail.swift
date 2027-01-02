/// What the detail side of the main window shows.
enum MainWindowDetail: Equatable {
    case areas, about, opening
    case unavailable(String)

    /// The "About" pane needs nothing but the bundle. It is reachable while the database is still
    /// opening or cannot be opened, which is when its version and report link are needed most.
    init(status: AppServicesModel.Status, area: AppArea, pane: SettingsPane) {
        switch status {
        case .ready: self = .areas
        case _ where area == .settings && pane == .about: self = .about
        case .starting: self = .opening
        case .unavailable(let message): self = .unavailable(message)
        }
    }
}
