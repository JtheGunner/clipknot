/// Why a row of the palette cannot be filtered or queued, as the hint for the user.
extension PaletteMode {
    /// Nil when `row`, shown in this mode, can be pasted through a filter.
    public func filterRefusal(for row: PaletteRow) -> String? {
        if self == .templates { return String(localized: "Filters do not apply to templates.") }
        if row.isImage { return String(localized: "Filters do not apply to images.") }
        return nil
    }

    /// Nil when `row`, shown in this mode, can be added to the paste queue.
    public func queueRefusal(for row: PaletteRow) -> String? {
        if self == .templates {
            return String(localized: "Templates cannot be added to the queue.")
        }
        if row.isImage { return String(localized: "Images cannot be added to the queue.") }
        return nil
    }
}
