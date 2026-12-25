import AppKit
import SwiftUI
import Testing

@testable import ClipKnotUI

@MainActor @Observable private final class TableState {
    var selected: AppArea = .notes
    var presences: [AppArea: AreaPresence] = [:]
}

private struct Row: Identifiable {
    let id: Int
}

/// A real table with the same helpers as `AreaTable`, as high as `height`, at the top of the area.
private struct TableArea: View {
    let area: AppArea
    let height: CGFloat
    let state: TableState

    @Environment(\.areaPresence) private var presence

    var body: some View {
        VStack(spacing: 0) {
            Table([Row(id: 0), Row(id: 1)]) {
                TableColumn(area.rawValue) { row in Text("\(row.id)") }
            }
            .tableRowHover()
            .tableContentColumnFit()
            .frame(height: height)
            Spacer(minLength: 0)
        }
        .onChange(of: presence, initial: true) { _, presence in
            state.presences[area] = presence
        }
    }
}

private struct TablesRoot: View {
    let state: TableState
    let heights: [AppArea: CGFloat]

    var body: some View {
        KeptAreasView(selected: state.selected, available: [.clipboard, .notes]) { area in
            TableArea(area: area, height: heights[area] ?? 0, state: state)
        }
    }
}

@MainActor
@Suite("Tables of kept areas", .serialized)
struct KeptAreaTablesTests {
    private static func tables(in view: NSView) -> [NSTableView] {
        if let table = view as? NSTableView { return [table] }
        return view.subviews.flatMap { tables(in: $0) }
    }

    /// Visits the notes and then the clipboard, and returns the table titled like each area once
    /// the helpers had time to attach.
    private func visitBoth(heights: [AppArea: CGFloat]) async throws -> [AppArea: NSTableView] {
        let state = TableState()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 600),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: TablesRoot(state: state, heights: heights))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(NSSize(width: 500, height: 600))

        for area in [AppArea.notes, .clipboard] {
            state.selected = area
            let deadline = ContinuousClock.now + .seconds(60)
            repeat {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            } while state.presences[area] != .settled && ContinuousClock.now < deadline
            try #require(state.presences[area] == .settled)
            for _ in 0..<20 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        var found: [AppArea: NSTableView] = [:]
        for table in Self.tables(in: host) {
            let title = table.tableColumns.first?.title ?? ""
            if let area = AppArea(rawValue: title) { found[area] = table }
        }
        return found
    }

    /// The column fit turns the system's autoresizing off on the table it attached to.
    @Test(arguments: [
        [AppArea.notes: CGFloat(260), .clipboard: 500],
        [.notes: 500, .clipboard: 260],
        [.notes: 400, .clipboard: 400],
    ])
    func everyTableGetsItsOwnHelpers(heights: [AppArea: CGFloat]) async throws {
        let tables = try await visitBoth(heights: heights)
        try #require(tables.count == 2)

        for (area, table) in tables {
            #expect(table.columnAutoresizingStyle == .noColumnAutoresizing, "\(area)")
        }
    }
}
