import AppKit
import Foundation
import SwiftUI
import Testing

@testable import ClipKnotCore
@testable import ClipKnotUI

/// The review of unclear password remnants, laid out in windows that are never shown.
@MainActor
@Suite struct RemainderReviewSheetTests {
    private func place(
        _ text: String, id: Int = 0, field: UnclearRemainder.Field = .variant(1),
        variantCount: Int = 1
    ) throws -> UnclearRemainder {
        let range = try #require(SnippetAnonymizer().unclearRemainders(in: text).first)
        return UnclearRemainder(
            id: id, snippetID: 1, snippetText: text, variantCount: variantCount, field: field,
            checkedText: text, range: range)
    }

    private func views<Found: NSView>(_ type: Found.Type, in view: NSView) -> [Found] {
        if let found = view as? Found { return [found] }
        return view.subviews.flatMap { views(type, in: $0) }
    }

    @Test func theMarkedTextIsExactlyWhatWouldBeRemoved() throws {
        let place = try place("ls\nDB_PASSWORD=<VALUE> battery staple” ./run.sh")

        let text = RemainderPlaceCell.marked(place.excerpt)

        #expect(String(text.characters) == "DB_PASSWORD=<VALUE> battery staple” ./run.sh")
        let marked = text.runs.filter { $0.underlineStyle != nil && $0.backgroundColor != nil }
        #expect(marked.map { String(text[$0.range].characters) } == [" battery staple”"])
    }

    @Test func theLocationNamesTheField() throws {
        let text = "DB_PASSWORD=<VALUE> battery staple” ls"
        #expect(RemainderPlaceCell.location(of: try place(text)) == "In the text")
        #expect(
            RemainderPlaceCell.location(of: try place(text, variantCount: 3))
                == "In the text of one of 3 variants")
        #expect(
            RemainderPlaceCell.location(of: try place(text, field: .comment)) == "In the comment")
        #expect(RemainderPlaceCell.location(of: try place(text, field: .topic)) == "In the topic")
    }

    @Test func everyPlaceHasARowThatShowsAllOfItsTextAndAChoice() async throws {
        let long = String(repeating: "word ", count: 80)
        let review = RemainderReview(places: [
            try place("DB_PASSWORD=<VALUE> battery staple” ./run.sh", id: 0),
            try place("DB_PASSWORD=<VALUE> \(long)end” ./run.sh", id: 1),
        ])
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 440), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(
            rootView: RemainderReviewSheet(review: review, apply: {}, cancel: {}))
        window.contentView = host
        try await TurnWait.settle(window, for: .milliseconds(300))

        let table = try #require(views(NSTableView.self, in: host).first)
        #expect(table.numberOfRows == 2)
        // 400 characters do not fit the first column in less than six lines.
        let lineHeight = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
            .boundingRectForFont.height
        #expect(
            table.rect(ofRow: 1).height > table.rect(ofRow: 0).height + 5 * lineHeight)
        let choices = views(NSSegmentedControl.self, in: host)
        #expect(choices.count == 2)
        #expect(choices.map(\.selectedSegment) == [0, 0])
        // Both columns are visible without scrolling sideways.
        let clip = try #require(table.enclosingScrollView?.contentView)
        #expect(table.rect(ofColumn: 1).maxX <= clip.bounds.width)

        review.setCleans(true, 1)
        try await TurnWait.settle(window, for: .milliseconds(300))
        #expect(views(NSSegmentedControl.self, in: host).map(\.selectedSegment) == [0, 1])
    }

    @Test(arguments: [["Keep", "Clean up"], ["Behalten", "Bereinigen"]])
    func theChoiceFitsItsColumn(titles: [String]) {
        let control = NSSegmentedControl(
            labels: titles, trackingMode: .selectOne, target: nil, action: nil)
        #expect(control.fittingSize.width <= AreaColumnWidth.choice.bounds.min)
    }

    @Test func theSettingsAskForTheSheetOnceThereAreUnclearPlaces() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RemainderReviewSheetTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try Database(
            path: directory.appendingPathComponent("db").path, key: Data(repeating: 7, count: 32))
        try Schema.migrator.migrate(database)
        let snippets = SnippetStore(database: database)
        _ = try snippets.add(
            text: "DB_PASSWORD=<VALUE> battery horses’ ./run.sh", language: .shell, origin: .auto,
            appName: nil)
        let model = SettingsModel(
            services: SettingsServices(
                snippets: snippets,
                defaults: UserDefaults(suiteName: "RemainderReviewSheetTests-\(UUID().uuidString)")!
            ))
        let window = try await HostedAreaWindow(
            Form { SettingsSnippetCaptureSection(model: model) }.formStyle(.grouped),
            recordsSheets: true)
        #expect(window.requestedDialogs == 0)

        model.startRemainderCheck()
        await model.remainderTask?.value
        try await window.settle()

        #expect(model.remainderReview != nil)
        #expect(window.requestedDialogs == 1)
    }
}
