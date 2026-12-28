import AppKit
import ClipKnotCore
import SwiftUI
import Testing

@testable import ClipKnotUI

@MainActor @Observable private final class PresenceState {
    var presence = AreaPresence.settled
    /// The presence the hierarchy has caught up with.
    var seenPresence: AreaPresence?
}

private struct PresenceRoot<Content: View>: View {
    let state: PresenceState
    let content: Content

    var body: some View {
        content
            .onChange(of: state.presence, initial: true) { _, presence in
                state.seenPresence = presence
            }
            .environment(\.areaPresence, state.presence)
    }
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    var count: Int { lock.withLock { calls } }

    func increment() { lock.withLock { calls += 1 } }
}

/// A table with one cell, as the areas have them.
private struct OneCellTable<Cell: View>: View {
    struct Row: Identifiable {
        let id = 0
    }

    @ViewBuilder let cell: Cell

    var body: some View {
        Table([Row()]) {
            TableColumn("Datum") { _ in cell }
        }
    }
}

/// An area in a window that is never shown, with a presence the test drives.
@MainActor private struct HostedArea {
    let state = PresenceState()
    let window: NSWindow

    init(_ content: some View) async throws {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PresenceRoot(state: state, content: content))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(NSSize(width: 900, height: 600))
        try await wait(for: "the area to see settled") { state.seenPresence == .settled }
        try await settle()
    }

    func show(_ presence: AreaPresence) async throws {
        state.presence = presence
        try await wait(for: "the area to see \(presence)") { state.seenPresence == presence }
    }

    /// Gives the hierarchy time to finish updating.
    func settle() async throws {
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        window.layoutIfNeeded()
    }

    /// Lays the window out until `condition` holds, and fails the test if the `TurnWait` gives up
    /// first.
    func wait(
        for expectation: String, sourceLocation: SourceLocation = #_sourceLocation,
        until condition: () -> Bool
    ) async throws {
        try await TurnWait.require(
            expectation, layingOut: window, sourceLocation: sourceLocation, until: condition)
    }

    func textView<T: NSTextView>(of type: T.Type) -> T? {
        func find(in view: NSView) -> T? {
            if let match = view as? T { return match }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        return window.contentView.flatMap { find(in: $0) }
    }

    func view<T: NSView>(ofType type: T.Type) -> T? {
        func find(in view: NSView) -> T? {
            if let match = view as? T { return match }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        return window.contentView.flatMap { find(in: $0) }
    }

    func pressEscape() throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        _ = window.performKeyEquivalent(with: event)
    }

    func pressCommandS() throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "s",
                charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        _ = window.performKeyEquivalent(with: event)
    }
}

@MainActor
@Suite("Hidden areas", .serialized)
struct HiddenAreaTests {
    private static func makeDatabase() throws -> Database {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("HiddenAreaTests-\(UUID().uuidString).db").path
        let database = try Database(path: path, key: Data(repeating: 7, count: 32))
        try Schema.migrator.migrate(database)
        return database
    }

    private static func addSnippet(_ text: String, to store: SnippetStore) throws -> Int64 {
        guard
            case .created(let id) = try SnippetCreator(store: store).create(
                text: text, language: .shell, comment: nil)
        else { throw HiddenAreaFailure.notCreated }
        return id
    }

    private static func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("hidden-area-test-\(UUID().uuidString)"))
    }

    @Test func leavingTheNotesAreaSavesThePendingText() async throws {
        let store = NoteStore(database: try Self.makeDatabase())
        let note = try store.create()
        try store.setOpen(id: note.id, false)
        let model = NotesAreaModel(
            store: store, copyWriter: OwnCopyWriter(pasteboard: Self.makePasteboard()))
        model.reload()
        model.select(note.id)
        let area = try await HostedArea(NotesAreaView(model: model))
        let textView = try #require(area.textView(of: NoteTextView.self))
        func storedText() throws -> String {
            let rtf = try #require(try store.all().first).rtf
            return NSAttributedString(rtf: rtf, documentAttributes: nil)?.string ?? ""
        }

        textView.insertText("Milch", replacementRange: NSRange(location: 0, length: 0))
        // The debounced save has not run yet, so only leaving can have written the text below.
        #expect(try storedText() == "")
        try await area.show(.hidden)

        #expect(try storedText() == "Milch")
    }

    @Test func aHiddenTemplatesAreaIgnoresCommandS() async throws {
        let store = TemplateStore(database: try Self.makeDatabase())
        let model = TemplatesModel(store: store)
        let area = try await HostedArea(TemplatesAreaView(model: model))
        model.name = "A"
        model.body = "b"

        try await area.show(.hidden)
        try await area.settle()
        try area.pressCommandS()
        try await area.settle()
        #expect(try store.list().isEmpty)

        try await area.show(.settled)
        try await area.settle()
        try area.pressCommandS()
        try await area.wait(for: "the template to be saved") { (try? store.list().count) == 1 }
    }

    @Test func aSnippetTextEditStaysOpenWhileTheAreaIsHidden() async throws {
        let database = try Self.makeDatabase()
        let store = SnippetStore(database: database)
        let id = try Self.addSnippet("ls -la /tmp/a", to: store)
        let model = SnippetsModel(
            store: store, copyWriter: OwnCopyWriter(pasteboard: Self.makePasteboard()))
        model.reload()
        model.select(id)
        let area = try await HostedArea(SnippetsAreaView(model: model))
        model.startTextEdit()
        model.textEditDraft = "ls -la /tmp/b"

        try await area.show(.hidden)
        try await area.settle()
        try area.pressCommandS()
        try area.pressEscape()
        try await area.settle()
        #expect(model.isEditingText)
        #expect(model.textEditDraft == "ls -la /tmp/b")
        #expect(try store.snippet(id: id)?.text == "ls -la /tmp/a")

        try await area.show(.settled)
        try await area.settle()
        #expect(model.textEditDraft == "ls -la /tmp/b")
        try area.pressCommandS()
        try await area.wait(for: "the edited text to be saved") {
            (try? store.snippet(id: id)?.text) == "ls -la /tmp/b"
        }
        #expect(!model.isEditingText)
    }

    @Test func escapeCancelsTheEditOfTheShownArea() async throws {
        let database = try Self.makeDatabase()
        let store = SnippetStore(database: database)
        let id = try Self.addSnippet("ls -la /tmp/a", to: store)
        let model = SnippetsModel(
            store: store, copyWriter: OwnCopyWriter(pasteboard: Self.makePasteboard()))
        model.reload()
        model.select(id)
        let area = try await HostedArea(SnippetsAreaView(model: model))
        model.startTextEdit()
        model.textEditDraft = "ls -la /tmp/b"
        try await area.settle()

        try area.pressEscape()

        try await area.wait(for: "the edit to end") { !model.isEditingText }
        #expect(try store.snippet(id: id)?.text == "ls -la /tmp/a")
    }

    @Test func selectingAnotherSnippetEndsTheEdit() async throws {
        let database = try Self.makeDatabase()
        let store = SnippetStore(database: database)
        let first = try Self.addSnippet("ls -la /tmp/a", to: store)
        let second = try Self.addSnippet("git status", to: store)
        let model = SnippetsModel(
            store: store, copyWriter: OwnCopyWriter(pasteboard: Self.makePasteboard()))
        model.reload()
        model.select(first)
        let area = try await HostedArea(SnippetsAreaView(model: model))
        model.startTextEdit()
        model.textEditDraft = "ls -la /tmp/b"
        try await area.settle()

        model.select(second)

        try await area.wait(for: "the edit to end") { !model.isEditingText }
        #expect(try store.snippet(id: first)?.text == "ls -la /tmp/a")
    }

    @Test func choosingAnotherVariantEndsTheEdit() async throws {
        let database = try Self.makeDatabase()
        let store = SnippetStore(database: database)
        let id = try Self.addSnippet("ls -la /tmp/a", to: store)
        // Same structure, so it joins as a second variant.
        _ = try SnippetCreator(store: store).create(
            text: "ls -la /tmp/b", language: .shell, comment: nil)
        let model = SnippetsModel(
            store: store, copyWriter: OwnCopyWriter(pasteboard: Self.makePasteboard()))
        model.reload()
        model.select(id)
        try #require(model.variants.count == 2)
        let area = try await HostedArea(SnippetsAreaView(model: model))
        model.startTextEdit()
        model.textEditDraft = "ls -la /tmp/c"
        try await area.settle()

        model.selectedVariantID = try #require(
            model.variants.first { $0.id != model.textEdit?.variantID }?.id)

        try await area.wait(for: "the edit to end") { !model.isEditingText }
    }

    @Test func editingAnotherRowFromItsMenuKeepsTheNewEdit() async throws {
        let database = try Self.makeDatabase()
        let store = SnippetStore(database: database)
        let first = try Self.addSnippet("ls -la /tmp/a", to: store)
        let second = try Self.addSnippet("git status", to: store)
        let model = SnippetsModel(
            store: store, copyWriter: OwnCopyWriter(pasteboard: Self.makePasteboard()))
        model.reload()
        model.select(first)
        let area = try await HostedArea(SnippetsAreaView(model: model))

        // What the row menu's Edit does: select the row, then start editing it.
        model.select(second)
        model.startTextEdit()
        try await area.settle()

        #expect(model.isEditingText)
        #expect(model.textEdit?.snippetID == second)
        #expect(model.textEditDraft == "git status")
    }

    @Test func aHiddenClipboardAreaDoesNotPickUpNewEntries() async throws {
        let database = try Self.makeDatabase()
        let contents = ContentStore(database: database)
        _ = try contents.record(text: "eins")
        let model = ClipboardModel(
            database: database,
            services: ClipboardServices(
                notes: NoteStore(database: database), loadImage: { _ in nil },
                loadFlavours: { _ in [:] },
                copyWriter: OwnCopyWriter(pasteboard: Self.makePasteboard())),
            thumbnails: ThumbnailCache())
        let area = try await HostedArea(ClipboardAreaView(model: model))
        try await area.wait(for: "the first entry") { model.rows.map(\.row.title) == ["eins"] }

        try await area.show(.hidden)
        _ = try contents.record(text: "zwei")
        // Longer than the polling interval of the area.
        try await Task.sleep(for: .milliseconds(2500))
        #expect(model.rows.map(\.row.title) == ["eins"])

        try await area.show(.settled)
        try await area.wait(for: "the entry copied while hidden") {
            model.rows.map(\.row.title).sorted() == ["eins", "zwei"]
        }
    }

    /// The kept table does not rebuild its cells, so "vor 9 Sek." would stay on screen.
    @Test func returningCountsRelativeDatesAgain() async throws {
        try await Self.expectTheTimeReadAgainOnReturn(OneCellTable { AreaDateCell(date: Date()) })
    }

    /// After midnight a kept day header would go on saying "Heute" for yesterday.
    @Test func returningNamesTheDaysAgain() async throws {
        try await Self.expectTheTimeReadAgainOnReturn(
            OneCellTable { ClipboardDayCell(day: Date()) })
    }

    private static func expectTheTimeReadAgainOnReturn(_ content: some View) async throws {
        let counter = CallCounter()
        let clock = AreaClock {
            counter.increment()
            return Date()
        }
        let area = try await HostedArea(content.environment(\.areaClock, clock))
        try await area.wait(for: "the time to be read") { counter.count > 0 }

        try await area.show(.hidden)
        try await area.settle()
        let whileHidden = counter.count
        try await area.show(.settled)

        try await area.wait(for: "the time to be read again") { counter.count > whileHidden }
    }

    @Test func leavingTheSettingsDropsTheTypedSecretException() async throws {
        let model = SettingsModel(
            services: SettingsServices(
                capture: CaptureControl(), limits: CaptureLimits(),
                retention: ClipboardRetention(), paste: PasteControl(),
                snippetCapture: SnippetCaptureControl(enabled: false), queue: PasteQueue(),
                defaults: try #require(
                    UserDefaults(suiteName: "HiddenAreaTests-\(UUID().uuidString)"))))
        let area = try await HostedArea(Form { SettingsSecretsSection(model: model) })
        let field = try #require(area.view(ofType: NSSecureTextField.self))
        try #require(area.window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("hunter2", replacementRange: NSRange(location: 0, length: 0))
        try await area.settle()
        try #require(field.stringValue == "hunter2")

        try await area.show(.hidden)
        try await area.settle()

        #expect(area.view(ofType: NSSecureTextField.self)?.stringValue == "")
    }

    @Test func returningToTheClipboardAreaKeepsTheSearch() async throws {
        let database = try Self.makeDatabase()
        _ = try ContentStore(database: database).record(text: "eins")
        let model = ClipboardModel(
            database: database,
            services: ClipboardServices(
                notes: NoteStore(database: database), loadImage: { _ in nil },
                loadFlavours: { _ in [:] },
                copyWriter: OwnCopyWriter(pasteboard: Self.makePasteboard())),
            thumbnails: ThumbnailCache())
        let area = try await HostedArea(ClipboardAreaView(model: model))
        try await area.wait(for: "the entry") { model.rows.count == 1 }
        model.setQuery("eins")

        try await area.show(.hidden)
        try await area.show(.settled)
        try await area.settle()

        #expect(model.query == "eins")
    }
}

private enum HiddenAreaFailure: Error { case notCreated }
