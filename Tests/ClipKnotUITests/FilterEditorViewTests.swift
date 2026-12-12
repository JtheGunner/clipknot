import AppKit
import ClipKnotCore
import Foundation
import SwiftUI
import Testing

@testable import ClipKnotUI

/// The filter editor in a window that is never shown, with the filters stored as given.
@MainActor private struct HostedFilterEditor {
    let model: FilterEditorModel
    let window: NSWindow
    let host: NSView

    init(storedFilters: String?) async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("FilterEditorViewTests-\(UUID().uuidString).db").path
        let database = try Database(path: path, key: Data(repeating: 7, count: 32))
        try Schema.migrator.migrate(database)
        let settings = SettingsStore(database: database)
        if let storedFilters { try settings.set(storedFilters, for: "customFilters") }
        model = FilterEditorModel(store: CustomFilterStore(settings: settings))
        model.reload()

        let size = NSSize(width: 900, height: 600)
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: FilterEditorView(model: model))
        hosting.sizingOptions = []
        host = hosting
        window.contentView = hosting
        window.setContentSize(size)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        window.layoutIfNeeded()
    }

    /// The rows of the filter list on the left: the built-in group's heading and its filters.
    var listRows: Int {
        Self.tables(in: host).map(\.numberOfRows).max() ?? 0
    }

    /// How much taller than the window the editor's columns are laid out; zero when they fit.
    var overflowHeight: CGFloat {
        let columns = Self.views(NSSplitView.self, in: host).first
        return max(0, (columns?.frame.height ?? 0) - host.bounds.height)
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        views(NSTableView.self, in: view)
    }

    private static func views<Found: NSView>(_ type: Found.Type, in view: NSView) -> [Found] {
        if let found = view as? Found { return [found] }
        return view.subviews.flatMap { views(type, in: $0) }
    }
}

@MainActor
@Suite struct FilterEditorViewTests {
    @Test func theListOfFiltersIsShownWhenTheStoredFiltersAreReadable() async throws {
        let editor = try await HostedFilterEditor(storedFilters: nil)
        #expect(!editor.model.loadFailed)
        #expect(editor.listRows > TextFilter.allCases.count)
        #expect(editor.overflowHeight == 0)
    }

    @Test func theListOfFiltersIsStillShownWhenTheStoredFiltersCannotBeRead() async throws {
        let editor = try await HostedFilterEditor(storedFilters: "das ist kein JSON")
        #expect(editor.model.loadFailed)
        #expect(editor.listRows > TextFilter.allCases.count)
        #expect(editor.overflowHeight == 0)
    }
}
