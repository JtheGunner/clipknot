import AppKit
import Testing

@testable import ClipKnotUI

/// A list with `rowCount` rows, styled like the search palette's.
@MainActor private final class HostedList: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    let scroll = NSScrollView()
    let window: NSWindow
    /// The rows the list holds; call `reload()` after a change.
    var rowCount: Int

    init(rowCount: Int, rowHeight: CGFloat) {
        self.rowCount = rowCount
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 1000),
            styleMask: [.borderless], backing: .buffered, defer: true)
        super.init()
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry")))
        table.headerView = nil
        table.style = .inset
        table.rowHeight = rowHeight
        table.dataSource = self
        table.delegate = self
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let content = NSView(frame: window.contentLayoutRect)
        content.addSubview(scroll)
        window.contentView = content
        table.reloadData()
    }

    /// Gives the list the height the table asks for to show `shown` rows.
    func fit(showing shown: Int) {
        scroll.frame = NSRect(x: 0, y: 0, width: 400, height: table.height(showingRows: shown))
        window.contentView?.layoutSubtreeIfNeeded()
        table.sizeLastColumnToFit()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    var visible: NSRect { scroll.documentVisibleRect }

    /// Changes the rows of the shown list, as a search in the open palette does.
    func reload(rowCount: Int) {
        self.rowCount = rowCount
        table.reloadData()
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rowCount }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int)
        -> NSView?
    {
        NSTextField(labelWithString: "Row \(row)")
    }
}

@MainActor @Suite("Table height for a number of rows")
struct TableViewHeightTests {
    /// Row heights of the palette at a small, the standard and a large text size or density.
    nonisolated static let rowHeights: [CGFloat] = [32, 44, 60]

    @Test(arguments: [1, 4, 8], rowHeights)
    func everyRowFitsWithoutScrolling(rows: Int, rowHeight: CGFloat) {
        let list = HostedList(rowCount: rows, rowHeight: rowHeight)
        list.fit(showing: rows)

        for row in 0..<rows {
            #expect(list.visible.contains(list.table.rect(ofRow: row)), "row \(row)")
        }
        #expect(list.table.frame.height <= list.visible.height)
    }

    @Test(arguments: rowHeights)
    func aLongerListShowsTheFirstRowsAndScrolls(rowHeight: CGFloat) {
        let list = HostedList(rowCount: 20, rowHeight: rowHeight)
        list.fit(showing: 8)

        for row in 0..<8 {
            #expect(list.visible.contains(list.table.rect(ofRow: row)), "row \(row)")
        }
        #expect(!list.visible.contains(list.table.rect(ofRow: 8)))
        #expect(list.table.frame.height > list.visible.height)
    }

    @Test func anEmptyListKeepsTheRoomOfOneRow() {
        let empty = HostedList(rowCount: 0, rowHeight: 44)
        let single = HostedList(rowCount: 1, rowHeight: 44)

        #expect(empty.table.height(showingRows: 1) == single.table.height(showingRows: 1))
    }

    @Test func theHeightGrowsByOneRowPerRow() {
        let list = HostedList(rowCount: 20, rowHeight: 44)

        #expect(list.table.height(showingRows: 5) - list.table.height(showingRows: 4) == 44)
    }

    @Test(arguments: [0, 1, 4])
    func aListThatShrinksInPlaceGetsTheHeightOfItsRows(rows: Int) {
        let list = HostedList(rowCount: 20, rowHeight: 44)
        list.fit(showing: 8)
        list.reload(rowCount: rows)
        let fresh = HostedList(rowCount: rows, rowHeight: 44)

        #expect(list.table.height(showingRows: rows) == fresh.table.height(showingRows: rows))
    }
}
