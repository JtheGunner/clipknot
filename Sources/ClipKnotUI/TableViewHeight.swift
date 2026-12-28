import AppKit

extension NSTableView {
    /// The height a scroll view needs to show `count` rows in full, at least one, including the
    /// room the table's style keeps around its rows (the inset style adds some above the first
    /// row). That room is read from the table itself, as it differs between styles and systems.
    public func height(showingRows count: Int) -> CGFloat {
        let pitch = rowHeight + intercellSpacing.height
        let room = max(0, fittingSize.height - CGFloat(numberOfRows) * pitch)
        return room + CGFloat(max(count, 1)) * pitch
    }
}
