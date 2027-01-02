import AppKit
import SwiftUI
import Testing

@testable import ClipKnotUI

private struct ResizeRow: Identifiable, Sendable {
    let id: Int
}

/// The column sets of two areas, with the widths their views declare.
private enum ColumnSet: CaseIterable {
    case notes, snippets

    var contentMinimum: CGFloat {
        switch self {
        case .notes: 160
        case .snippets: 200
        }
    }

    /// The columns shown next to the content column.
    var others: [AreaColumnWidth] {
        switch self {
        case .notes: [.state, .relativeDate, .absoluteDate, .actions]
        case .snippets: [.symbolCount, .shortLabel, .relativeDate, .total, .absoluteDate]
        }
    }
}

private struct ResizeTable: View {
    let set: ColumnSet
    let area: String
    var rowCount = 2

    var body: some View {
        switch set {
        case .notes: table { notesColumns }
        case .snippets: table { snippetColumns }
        }
    }

    private func table<Columns: TableColumnContent>(
        @TableColumnBuilder<ResizeRow, AreaTableSort<ResizeRow, AreaNoSortKey>> columns:
            @escaping () -> Columns
    ) -> some View
    where
        Columns.TableRowValue == ResizeRow,
        Columns.TableColumnSortComparator == AreaTableSort<ResizeRow, AreaNoSortKey>
    {
        AreaTable(
            area: area, rows: (0..<rowCount).map(ResizeRow.init), selection: .constant(nil),
            empty: AreaEmptyState(title: "Leer", systemImage: "tray", description: "Leer"),
            onOpen: { _ in }, menu: { _ in EmptyView() }, columns: columns)
    }

    @TableColumnBuilder<ResizeRow, AreaTableSort<ResizeRow, AreaNoSortKey>>
    private var notesColumns:
        some TableColumnContent<ResizeRow, AreaTableSort<ResizeRow, AreaNoSortKey>>
    {
        TableColumn("Note") { (_: ResizeRow) in
            AreaPrimaryCell(title: "Note", subtitle: "5 Zeichen")
        }
        .width(min: 160, ideal: 260)
        .disabledCustomizationBehavior(.visibility)
        .customizationID("title")
        TableColumn("Window") { (_: ResizeRow) in Text("Open") }
            .width(.state)
            .customizationID("window")
        TableColumn("Modified") { (_: ResizeRow) in Text("yesterday") }
            .width(.relativeDate)
            .customizationID("updated")
        TableColumn("Created") { (_: ResizeRow) in Text("yesterday") }
            .width(.absoluteDate)
            .customizationID("created")
        TableColumn("") { (_: ResizeRow) in Text("") }
            .width(.actions)
            .disabledCustomizationBehavior(.all)
            .customizationID("actions")
    }

    @TableColumnBuilder<ResizeRow, AreaTableSort<ResizeRow, AreaNoSortKey>>
    private var snippetColumns:
        some TableColumnContent<ResizeRow, AreaTableSort<ResizeRow, AreaNoSortKey>>
    {
        TableColumn("Snippet") { (_: ResizeRow) in
            AreaPrimaryCell(leading: .tile("sw"), title: "let a = 1", subtitle: "Programm")
        }
        .width(min: 200, ideal: 340)
        .disabledCustomizationBehavior(.visibility)
        .customizationID("title")
        TableColumn("Variants") { (_: ResizeRow) in Text("2") }
            .width(.symbolCount)
            .customizationID("variants")
        TableColumn("Language") { (_: ResizeRow) in Text("Swift") }
            .width(.shortLabel)
            .customizationID("language")
        TableColumn("Topic") { (_: ResizeRow) in Text("Programm") }
            .width(.name)
            .defaultVisibility(.hidden)
            .customizationID("topic")
        TableColumn("Last used") { (_: ResizeRow) in Text("yesterday") }
            .width(.relativeDate)
            .customizationID("lastUsed")
        TableColumn("Frequency") { (_: ResizeRow) in Text("3×") }
            .width(.total)
            .customizationID("count")
        TableColumn("Created") { (_: ResizeRow) in Text("yesterday") }
            .width(.absoluteDate)
            .customizationID("created")
    }
}

/// The table as the main window holds it: in the list part of an area, next to a sidebar. The
/// system lays the scroll view of the table under that sidebar and insets its content, so the view
/// is wider than what can be seen of it.
private struct HostedRoot: View {
    var table: ResizeTable
    let hasSidebar: Bool
    var sidebarWidth = HostedRoot.sidebarWidth

    static let sidebarWidth: CGFloat = 200

    var body: some View {
        if hasSidebar {
            NavigationSplitView {
                List { Text("Notes") }
                    .navigationSplitViewColumnWidth(sidebarWidth)
            } detail: {
                AreaListDetail(area: table.area) {
                    table
                } detail: {
                    Text("Detail")
                }
            }
        } else {
            table
        }
    }
}

/// Holds the main thread once, as a busy CI runner can, at the moment the CI failure of
/// `aColumnResizedByHandKeepsItsWidth` points to: SwiftUI has built the area table, and the probe
/// of `AreaTableColumnFit` has not attached to it yet, so its first fit is still due.
///
/// The hold is a block on the main queue that puts itself back until the table is there. It is
/// queued before the table can be built, so an attach the probe queues for the table comes after
/// it, and the first fit, which the attach queues, later still. What the block found when it held
/// is recorded in `moment`; the test checks it, as the block may run outside the test.
@MainActor private final class MainThreadHold {
    /// The state the main thread was held in.
    struct Moment {
        /// Whether SwiftUI had built the area table.
        let isTableBuilt: Bool
        /// Whether the probe had attached, which turns the system's autoresizing off and only then
        /// schedules the first fit.
        let isColumnFitAttached: Bool
    }

    private let duration: Duration
    private weak var host: NSView?
    /// Set once the main thread was held; nil until then.
    private(set) var moment: Moment?

    init(duration: Duration, host: NSView) {
        self.duration = duration
        self.host = host
    }

    func start() {
        DispatchQueue.main.async { [weak self] in self?.holdOnceBuilt() }
    }

    /// Ends without holding once the host is gone, so a test that failed leaves no block behind.
    private func holdOnceBuilt() {
        guard let host else { return }
        guard let table = HostedAreaTable.table(in: host) else { return start() }
        moment = Moment(
            isTableBuilt: true,
            isColumnFitAttached: table.columnAutoresizingStyle == .noColumnAutoresizing)
        Thread.sleep(forTimeInterval: duration / .seconds(1))
    }
}

/// An area table in a window that is never shown. It reads and writes its column layout in the
/// defaults of the test process under its own area name, as the app does.
@MainActor private struct HostedAreaTable {
    let window: NSWindow
    let host: NSHostingView<HostedRoot>
    let table: NSTableView
    /// The hold `init` set up, if any; see `MainThreadHold`.
    let mainThreadHold: MainThreadHold?

    /// With a `mainThreadHold` above zero, the main thread is held that long once the table is
    /// built and before the first column fit; see `MainThreadHold`.
    init(
        set: ColumnSet, area: String, width: CGFloat, hasSidebar: Bool = false,
        mainThreadHold hold: Duration = .zero
    ) async throws {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 300),
            styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        host = NSHostingView(
            rootView: HostedRoot(
                table: ResizeTable(set: set, area: area), hasSidebar: hasSidebar))
        host.sizingOptions = []
        mainThreadHold = hold > .zero ? MainThreadHold(duration: hold, host: host) : nil
        mainThreadHold?.start()
        window.contentView = host
        window.setContentSize(NSSize(width: width, height: 300))
        table = try await Self.builtTable(in: host)
        try await settle(untilFittedSinceTakenOver: true)
    }

    func resize(to width: CGFloat) async throws {
        window.setContentSize(NSSize(width: width, height: 300))
        try await settle(untilFittedSinceTakenOver: false)
    }

    /// Changes the width of a column as dragging its header edge does.
    func setWidth(_ width: CGFloat, ofColumn index: Int) async throws {
        table.tableColumns[index].width = width
        try await settle()
    }

    /// Shows or hides a column by choosing it in the menu of the table header.
    func toggleColumn(titled title: String) async throws {
        let header = try #require(table.headerView)
        let rightClick = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: header.convert(NSPoint.zero, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(header.menu(for: rightClick))
        let hidden = columnLayout.hidden
        menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.title == title }))
        try await TurnWait.require("\(title) to be shown or hidden", layingOut: window) {
            columnLayout.hidden != hidden
        }
        try await settle(untilFittedSinceTakenOver: false)
    }

    func show(rowCount: Int) async throws {
        host.rootView.table.rowCount = rowCount
        try await TurnWait.require("\(rowCount) rows", layingOut: window) {
            table.numberOfRows == rowCount
        }
        try await settle()
    }

    func setSidebarWidth(_ width: CGFloat) async throws {
        let covered = coveredWidth
        host.rootView.sidebarWidth = width
        try await TurnWait.require("the sidebar to change its width", layingOut: window) {
            coveredWidth != covered
        }
        try await settle()
    }

    /// Lays the window out until a turn of the main queue changes nothing. The fitting that
    /// `AreaTableColumnFit` schedules runs in such a turn. Fails the test if that does not happen
    /// before the `TurnWait` gives up: other tests can hold the main actor for seconds.
    private func settle() async throws {
        var previous: ColumnLayout?
        let wait = try await TurnWait.run {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
            let current = columnLayout
            defer { previous = current }
            return current == previous
        }
        try #require(wait.holds, "The columns did not settle in \(wait): \(diagnosis)")
    }

    /// Lays the window out until the columns are fitted to the visible width in two turns of the
    /// main queue in a row, and fails the test if the `TurnWait` gives up first. A fit that was
    /// due at the first of them has run by the second.
    ///
    /// With `sinceTakenOver`, only turns after the probe has turned the system's autoresizing off
    /// count: until then the first fit is still due, and the system's autoresizing can fill the
    /// width as well. Only that moment is read from the style; SwiftUI may set the style again
    /// later, so the check of the fit itself does not depend on it.
    private func settle(untilFittedSinceTakenOver sinceTakenOver: Bool) async throws {
        var isTakenOver = !sinceTakenOver
        var fittedTurns = 0
        let wait = try await TurnWait.run {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
            fittedTurns = isTakenOver && isFitted ? fittedTurns + 1 : 0
            isTakenOver = isTakenOver || table.columnAutoresizingStyle == .noColumnAutoresizing
            return fittedTurns >= 2
        }
        try #require(wait.holds, "The columns were not fitted in \(wait): \(diagnosis)")
    }

    /// The state of the columns, for a wait that timed out.
    private var diagnosis: String {
        let columns = table.tableColumns.map { column in
            "\(column.width) [\(column.minWidth)...\(column.maxWidth)]\(column.isHidden ? " hidden" : "")"
        }
        return "autoresizing \(table.columnAutoresizingStyle.rawValue), visible \(visibleWidth), "
            + "used \(usedWidth), fitted \(isFitted), columns \(columns)"
    }

    /// What `settle` compares from one turn to the next.
    private struct ColumnLayout: Equatable {
        let visibleWidth: CGFloat
        let widths: [CGFloat]
        let hidden: [Bool]
    }

    private var columnLayout: ColumnLayout {
        ColumnLayout(
            visibleWidth: visibleWidth, widths: table.tableColumns.map(\.width),
            hidden: table.tableColumns.map(\.isHidden))
    }

    /// Whether the columns are as `AreaTableColumnFit` leaves them for the visible width, by the
    /// rule it follows: the content column, the one without a maximum, takes what the others
    /// leave. At its minimum, the others are at theirs while the columns still overflow.
    private var isFitted: Bool {
        let columns = shown.map { table.tableColumns[$0] }
        guard let content = columns.max(by: { $0.maxWidth < $1.maxWidth }) else { return false }
        if usedWidth == visibleWidth { return true }
        return content.width == content.minWidth && usedWidth > visibleWidth
            && columns.allSatisfy { $0 === content || $0.width == $0.minWidth }
    }

    /// The width of the part of the scroll view that no sidebar covers.
    var visibleWidth: CGFloat {
        guard let clip = table.enclosingScrollView?.contentView else { return 0 }
        return clip.bounds.width - clip.contentInsets.left - clip.contentInsets.right
    }

    var coveredWidth: CGFloat { table.enclosingScrollView?.contentView.contentInsets.left ?? 0 }

    private var shown: [Int] {
        table.tableColumns.indices.filter { !table.tableColumns[$0].isHidden }
    }

    var contentWidth: CGFloat { table.tableColumns[0].width }

    var otherWidths: [CGFloat] { shown.dropFirst().map { table.tableColumns[$0].width } }

    /// Where the columns end, with the same inset after the last one as before the first.
    var usedWidth: CGFloat {
        table.rect(ofColumn: shown.last!).maxX + table.rect(ofColumn: shown.first!).minX
    }

    /// Lays `host` out until SwiftUI has built the area table, and fails the test if the
    /// `TurnWait` gives up first.
    private static func builtTable(in host: NSView) async throws -> NSTableView {
        var built: NSTableView?
        let wait = try await TurnWait.run {
            host.window?.layoutIfNeeded()
            built = table(in: host)
            if built != nil { return true }
            try await Task.sleep(for: .milliseconds(10))
            return false
        }
        return try #require(built, "SwiftUI did not build the area table in \(wait)")
    }

    /// The area table, not the list of the sidebar, which has one column only.
    static func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView, table.tableColumns.count > 1 { return table }
        return view.subviews.lazy.compactMap { table(in: $0) }.first
    }
}

@MainActor
@Suite("Area table resizing", .serialized)
struct AreaTableResizeTests {
    private func withArea(_ body: @MainActor (String) async throws -> Void) async throws {
        let area = "resizeTests-\(UUID().uuidString)"
        defer {
            for setting in [AreaTableStore.Setting.sort, .columns] {
                UserDefaults.standard.removeObject(forKey: "areaTable.\(area).\(setting.rawValue)")
            }
        }
        try await body(area)
    }

    /// The content column takes what the others leave, so all columns are in sight. Where that
    /// would take it below its minimum, every column is at its minimum.
    private func expectFitted(
        _ hosted: HostedAreaTable, set: ColumnSet,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let minimums = set.others.map(\.bounds.min)
        #expect(
            zip(hosted.otherWidths, minimums).allSatisfy { $0 >= $1 },
            sourceLocation: sourceLocation)
        if hosted.contentWidth > set.contentMinimum {
            #expect(hosted.usedWidth == hosted.visibleWidth, sourceLocation: sourceLocation)
        } else {
            #expect(hosted.contentWidth == set.contentMinimum, sourceLocation: sourceLocation)
            #expect(hosted.usedWidth >= hosted.visibleWidth, sourceLocation: sourceLocation)
            if hosted.usedWidth > hosted.visibleWidth {
                #expect(hosted.otherWidths == minimums, sourceLocation: sourceLocation)
            }
        }
    }

    @Test(arguments: ColumnSet.allCases)
    private func onlyTheContentColumnFollowsTheWidth(set: ColumnSet) async throws {
        try await withArea { area in
            let hosted = try await HostedAreaTable(set: set, area: area, width: 800)
            for width: CGFloat in [1200, 1000, 900, 760, 560, 1200, 560] {
                let before = hosted.otherWidths
                try await hosted.resize(to: width)
                expectFitted(hosted, set: set)
                if hosted.contentWidth > set.contentMinimum {
                    #expect(hosted.otherWidths == before)
                }
            }
        }
    }

    /// The table of an area is built anew when the area is opened again, with the widths stored
    /// while the window was wide.
    @Test(arguments: ColumnSet.allCases)
    private func aLayoutStoredInAWideWindowStillShrinks(set: ColumnSet) async throws {
        try await withArea { area in
            let wide = try await HostedAreaTable(set: set, area: area, width: 1200)
            try await wide.resize(to: 1300)
            wide.window.contentView = nil

            let hosted = try await HostedAreaTable(set: set, area: area, width: 900)
            expectFitted(hosted, set: set)
            try await hosted.resize(to: 760)
            expectFitted(hosted, set: set)
            try await hosted.resize(to: 560)
            expectFitted(hosted, set: set)
        }
    }

    @Test(arguments: ColumnSet.allCases)
    private func aStoredContentWidthBeyondTheWindowIsNarrowed(set: ColumnSet) async throws {
        try await withArea { area in
            let stored = """
                {"perColumnState":[{"base":{"explicit":{"_0":"title"}}},
                {"currentWidth":690,"visibility":{"automatic":{}}}]}
                """
            UserDefaults.standard.set(
                Data(stored.utf8),
                forKey: "areaTable.\(area).\(AreaTableStore.Setting.columns.rawValue)")
            let hosted = try await HostedAreaTable(set: set, area: area, width: 900)
            expectFitted(hosted, set: set)
            try await hosted.show(rowCount: 3)
            expectFitted(hosted, set: set)
            try await hosted.resize(to: 760)
            expectFitted(hosted, set: set)
        }
    }

    /// In the main window only the part next to the sidebar can be seen; the columns have to fit
    /// into that, also with widths stored while the window was wide. Only from macOS 26 on does
    /// the table lie under the sidebar.
    @available(macOS 26, *)
    @Test(arguments: ColumnSet.allCases)
    private func theColumnsFitNextToTheSidebar(set: ColumnSet) async throws {
        try await withArea { area in
            let hosted = try await HostedAreaTable(
                set: set, area: area, width: 1400, hasSidebar: true)
            #expect(hosted.coveredWidth >= HostedRoot.sidebarWidth)
            expectFitted(hosted, set: set)
            for width: CGFloat in [1100, 900, 760, 1400] {
                try await hosted.resize(to: width)
                expectFitted(hosted, set: set)
            }
            hosted.window.contentView = nil

            let reopened = try await HostedAreaTable(
                set: set, area: area, width: 900, hasSidebar: true)
            expectFitted(reopened, set: set)
        }
    }

    /// Dragging the sidebar changes what is covered, not the size of the scroll view.
    @available(macOS 26, *)
    @Test func aWiderSidebarNarrowsTheContentColumn() async throws {
        try await withArea { area in
            let hosted = try await HostedAreaTable(
                set: .notes, area: area, width: 1200, hasSidebar: true)
            let covered = hosted.coveredWidth
            try await hosted.setSidebarWidth(280)
            #expect(hosted.coveredWidth > covered)
            expectFitted(hosted, set: .notes)
        }
    }

    /// Also with the main thread held once the table is built and before the first fit, as on a
    /// busy CI runner: the first fit then comes late and must not undo the width set by hand.
    @Test(arguments: [0, 400])
    func aColumnResizedByHandKeepsItsWidth(mainThreadHeldForMilliseconds hold: Int) async throws {
        try await withArea { area in
            let hosted = try await HostedAreaTable(
                set: .notes, area: area, width: 1000, mainThreadHold: .milliseconds(hold))
            if hold > 0 {
                // Without the hold at that moment this case would only repeat the one without it.
                let moment = try #require(
                    hosted.mainThreadHold?.moment, "The main thread was never held")
                #expect(moment.isTableBuilt)
                #expect(!moment.isColumnFitAttached)
            }

            try await hosted.setWidth(500, ofColumn: 0)
            #expect(hosted.contentWidth == 500)
            try await hosted.show(rowCount: 3)
            #expect(hosted.contentWidth == 500)

            try await hosted.setWidth(128, ofColumn: 2)
            try await hosted.resize(to: 900)
            expectFitted(hosted, set: .notes)
            #expect(hosted.otherWidths[1] == 128)
        }
    }

    /// The topic column of the snippets is hidden until the user picks it in the header menu.
    @Test func aShownOrHiddenColumnIsFittedAtOnce() async throws {
        try await withArea { area in
            let hosted = try await HostedAreaTable(set: .snippets, area: area, width: 1200)
            let before = hosted.contentWidth

            try await hosted.toggleColumn(titled: "Topic")
            #expect(!hosted.table.tableColumns[3].isHidden)
            #expect(hosted.usedWidth == hosted.visibleWidth)
            #expect(hosted.contentWidth < before)

            try await hosted.toggleColumn(titled: "Topic")
            #expect(hosted.table.tableColumns[3].isHidden)
            #expect(hosted.usedWidth == hosted.visibleWidth)
            #expect(hosted.contentWidth == before)

            try await hosted.toggleColumn(titled: "Variants")
            #expect(hosted.table.tableColumns[1].isHidden)
            #expect(hosted.usedWidth == hosted.visibleWidth)
            #expect(hosted.contentWidth > before)
        }
    }

    /// The content column is told apart by its missing maximum, not by its place.
    @Test func aMovedContentColumnStillTakesTheDifference() async throws {
        try await withArea { area in
            let hosted = try await HostedAreaTable(set: .notes, area: area, width: 1000)
            hosted.table.moveColumn(0, toColumn: 1)
            let content = hosted.table.tableColumns[1]
            let other = hosted.table.tableColumns[0].width
            let before = content.width
            try await hosted.resize(to: 900)
            #expect(content.width == before - 100)
            #expect(hosted.table.tableColumns[0].width == other)
        }
    }
}
