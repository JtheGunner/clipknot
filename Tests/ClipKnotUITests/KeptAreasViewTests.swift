import AppKit
import SwiftUI
import Testing

@testable import ClipKnotUI

/// What the hosted container is told, and what its probes have seen.
@MainActor @Observable private final class ProbeLog {
    var selected: AppArea = .clipboard
    var available: [AppArea] = AppArea.allCases
    var creations: [AppArea: Int] = [:]
    var presences: [AppArea: AreaPresence] = [:]
    var showsToolbar: [AppArea: Bool] = [:]
    /// Called as an area is reported settled, within the update that settles it.
    @ObservationIgnored var settled: ((AppArea) -> Void)?
    /// The other areas that were still opaque when `delayFade` had started its lag, so a case can
    /// tell that the lag took effect.
    @ObservationIgnored var fadeDelayedAreas: Set<String> = []
}

/// A text view standing in for an area's content, identified by the area.
private struct ProbeTextView: NSViewRepresentable {
    let identifier: String
    let created: () -> Void

    func makeNSView(context: Context) -> NSTextView {
        created()
        let view = NSTextView(frame: .zero)
        view.identifier = NSUserInterfaceItemIdentifier(identifier)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {}
}

private struct AreaProbe: View {
    let area: AppArea
    let log: ProbeLog

    @Environment(\.areaPresence) private var presence
    @Environment(\.showsAreaToolbar) private var showsToolbar

    var body: some View {
        ProbeTextView(identifier: area.rawValue) { log.creations[area, default: 0] += 1 }
            .onChange(of: presence, initial: true) { _, presence in
                log.presences[area] = presence
                if presence == .settled { log.settled?(area) }
            }
            .onChange(of: showsToolbar, initial: true) { _, showsToolbar in
                log.showsToolbar[area] = showsToolbar
            }
    }
}

private struct HostedRoot: View {
    let log: ProbeLog

    var body: some View {
        HStack(spacing: 0) {
            ProbeTextView(identifier: "sibling") {}
                .frame(width: 100)
            KeptAreasView(selected: log.selected, available: log.available) { area in
                AreaProbe(area: area, log: log)
            }
        }
    }
}

/// What one press of the Tab key did.
private struct TabPress {
    /// The areas that were out of the way of the key.
    let hidden: Set<String>
    /// The identifier of the view that has the focus after the press.
    let focused: String?
}

/// The container in a window that is never shown, starting on the clipboard.
@MainActor private struct HostedKeptAreas {
    let log = ProbeLog()
    let window: NSWindow

    init() async throws {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
            styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: HostedRoot(log: log))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(NSSize(width: 500, height: 300))
        try await wait(for: "the clipboard to settle") { log.presences[.clipboard] == .settled }
    }

    /// Selects `area` and waits until it has settled and the window shows it alone. The state of
    /// SwiftUI is not enough: the Tab key guard reads the transparency of the AppKit views.
    func select(_ area: AppArea) async throws {
        log.selected = area
        try await wait(for: "\(area) to settle and be shown alone") {
            log.presences[area] == .settled && showsOnly(area)
        }
    }

    func textView(_ identifier: String) -> NSTextView? {
        guard let content = window.contentView else { return nil }
        return Self.textViews(in: content).first { $0.identifier?.rawValue == identifier }
    }

    /// Presses Tab as a user would, then moves on from `view` the way AppKit does for that key,
    /// and waits until the faded areas are shown again. Returns the areas that were hidden while
    /// the key was handled and the identifier of the view that has the focus then.
    func tab(from view: NSView, backwards: Bool) async throws -> TabPress {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: backwards ? .shift : [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\t",
                charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
        // A window that is never shown gets no key events; this still passes the app's monitors.
        NSApplication.shared.sendEvent(event)
        let hidden = hiddenAreas
        if backwards {
            window.selectKeyView(preceding: view)
        } else {
            window.selectKeyView(following: view)
        }
        try await wait(for: "the hidden areas to be shown again") { hiddenAreas.isEmpty }
        return TabPress(
            hidden: hidden, focused: (window.firstResponder as? NSView)?.identifier?.rawValue)
    }

    /// Whether `area` is the only area that is not faded out.
    private func showsOnly(_ area: AppArea) -> Bool {
        areaViews.allSatisfy { view in
            Self.isFadedOut(view) != (view.identifier?.rawValue == area.rawValue)
        }
    }

    /// The identifiers of the area views that are hidden, themselves or by a view around them.
    private var hiddenAreas: Set<String> {
        Set(areaViews.filter(\.isHiddenOrHasHiddenAncestor).compactMap(\.identifier?.rawValue))
    }

    private var areaViews: [NSTextView] {
        guard let content = window.contentView else { return [] }
        return Self.textViews(in: content).filter { $0.identifier?.rawValue != "sibling" }
    }

    /// Makes the window take the fade on `lag` after `area` is reported settled: the faded areas
    /// are opaque again from that moment until `lag` has passed. This is the state the CI failure
    /// points to; see `theTabKeyNeverReachesAHiddenArea`. The window can be late by itself: then the
    /// area shown before is opaque anyway and `area` is still faded, and both are left to SwiftUI.
    /// The other areas that are opaque after this are recorded in `log.fadeDelayedAreas`; the test
    /// checks them, as the callback may run outside the test.
    func delayFade(by lag: Duration, onceSettledOn area: AppArea) {
        log.settled = { [log, window] settled in
            guard settled == area, let content = window.contentView else { return }
            log.settled = nil
            let otherAreas = Self.textViews(in: content).filter {
                !["sibling", area.rawValue].contains($0.identifier?.rawValue)
            }
            let faded = otherAreas.compactMap { view in
                sequence(first: view as NSView, next: \.superview).first { $0.alphaValue == 0 }
            }
            for view in faded { view.alphaValue = 1 }
            log.fadeDelayedAreas = Set(
                otherAreas.filter { !Self.isFadedOut($0) }.compactMap(\.identifier?.rawValue))
            Task { @MainActor in
                try? await Task.sleep(for: lag)
                for view in faded { view.alphaValue = 0 }
            }
        }
    }

    /// Whether the view or one around it is fully transparent, as kept areas that are not shown.
    private static func isFadedOut(_ view: NSView) -> Bool {
        sequence(first: view, next: \.superview).contains { $0.alphaValue == 0 }
    }

    /// Lays the window out until `condition` holds, and fails the test if the `TurnWait` gives up
    /// first: other tests can hold the main actor for seconds.
    func wait(
        for expectation: String, sourceLocation: SourceLocation = #_sourceLocation,
        until condition: () -> Bool
    ) async throws {
        try await TurnWait.require(
            expectation, layingOut: window, sourceLocation: sourceLocation, until: condition)
    }

    private static func textViews(in view: NSView) -> [NSTextView] {
        if let textView = view as? NSTextView { return [textView] }
        return view.subviews.flatMap { textViews(in: $0) }
    }
}

@MainActor
@Suite("Kept areas", .serialized)
struct KeptAreasViewTests {
    @Test func theActionRunsAfterTheCurrentUpdateNotInside() async throws {
        let log = ProbeLog()
        AfterNextCommit.run { log.selected = .notes }
        #expect(log.selected == .clipboard)

        let wait = try await TurnWait.run {
            try await Task.sleep(for: .milliseconds(10))
            return log.selected != .clipboard
        }
        #expect(log.selected == .notes, "The action did not run in \(wait)")
    }

    @Test func aVisitedAreaIsCreatedOnce() async throws {
        let hosted = try await HostedKeptAreas()
        try await hosted.select(.notes)
        try await hosted.select(.clipboard)
        #expect(hosted.log.creations == [.clipboard: 1, .notes: 1])
    }

    @Test func theToolbarFollowsTheContent() async throws {
        let hosted = try await HostedKeptAreas()
        try await hosted.select(.notes)
        try await hosted.wait(for: "the notes to show their toolbar") {
            hosted.log.showsToolbar[.notes] == true
        }
        #expect(hosted.log.showsToolbar == [.clipboard: false, .notes: true])
        #expect(hosted.log.presences == [.clipboard: .hidden, .notes: .settled])
    }

    @Test func leavingAnAreaReleasesItsKeyboardFocus() async throws {
        let hosted = try await HostedKeptAreas()
        let clipboard = try #require(hosted.textView(AppArea.clipboard.rawValue))
        try #require(hosted.window.makeFirstResponder(clipboard))

        try await hosted.select(.notes)
        #expect(hosted.window.firstResponder !== clipboard)
    }

    @Test func focusOutsideTheAreasStays() async throws {
        let hosted = try await HostedKeptAreas()
        let sibling = try #require(hosted.textView("sibling"))
        try #require(hosted.window.makeFirstResponder(sibling))

        try await hosted.select(.notes)
        #expect(hosted.window.firstResponder === sibling)
    }

    @Test func aClickReachesTheShownAreaOnly() async throws {
        let hosted = try await HostedKeptAreas()
        try await hosted.select(.notes)
        try await hosted.select(.clipboard)
        let clipboard = try #require(hosted.textView(AppArea.clipboard.rawValue))
        let content = try #require(hosted.window.contentView)
        let centre = clipboard.convert(
            NSPoint(x: clipboard.bounds.midX, y: clipboard.bounds.midY), to: nil)
        let hit = content.hitTest(content.superview?.convert(centre, from: nil) ?? centre)
        #expect(hit === clipboard)
    }

    /// The Tab key guard hides the views it finds fully transparent, so the test may press Tab
    /// only once AppKit has taken on the fade, not as soon as SwiftUI reports the area settled.
    ///
    /// A CI run once focused the templates (forwards), which fits a fade taken on after that
    /// report: the test waited for `.settled` alone and then pressed. Later CI runs (macOS 15) saw
    /// that order: the area shown before was still opaque at the report. On macOS 27 the other
    /// areas have always been transparent by then, whether a layout or the run loop drove the
    /// update, also with a loaded CPU, a held main thread or a flooded main queue. The cases with
    /// a lag set that order up by hand. They fail with the former wait for `.settled` and a fixed sleep, with
    /// the templates focused as in CI, and pass because `select` waits for the fade itself.
    @Test(arguments: [false, true], [0, 300])
    func theTabKeyNeverReachesAHiddenArea(backwards: Bool, fadeLagMilliseconds: Int) async throws {
        let hosted = try await HostedKeptAreas()
        try await hosted.select(.notes)
        try await hosted.select(.templates)
        if fadeLagMilliseconds > 0 {
            hosted.delayFade(by: .milliseconds(fadeLagMilliseconds), onceSettledOn: .notes)
        }
        try await hosted.select(.notes)
        if fadeLagMilliseconds > 0 {
            // Without the lag taking effect this case would only repeat the one without it.
            #expect(
                hosted.log.fadeDelayedAreas
                    == [AppArea.clipboard.rawValue, AppArea.templates.rawValue])
        }
        let shown = try #require(hosted.textView(AppArea.notes.rawValue))
        hosted.window.recalculateKeyViewLoop()
        try #require(hosted.window.makeFirstResponder(shown))

        var focused: Set<String> = []
        var current: NSView = shown
        for _ in 0..<8 {
            let press = try await hosted.tab(from: current, backwards: backwards)
            #expect(press.hidden == [AppArea.clipboard.rawValue, AppArea.templates.rawValue])
            focused.insert(press.focused ?? "none")
            current = try #require(hosted.window.firstResponder as? NSView)
        }

        #expect(focused == ["sibling", AppArea.notes.rawValue])
        // The views are out of the way for the key press only.
        for area in [AppArea.clipboard, .templates, .notes] {
            let view = try #require(hosted.textView(area.rawValue))
            #expect(!view.isHiddenOrHasHiddenAncestor)
        }
    }

    /// On macOS 15, an area can be reported settled before AppKit has faded out the one before it.
    @Test func theFadeLagCoversAnAreaThatIsNotFadedYet() async throws {
        let hosted = try await HostedKeptAreas()
        try await hosted.select(.notes)
        try await hosted.select(.templates)
        hosted.delayFade(by: .milliseconds(300), onceSettledOn: .notes)
        // The report comes while the window still shows the templates and has faded the notes.
        hosted.log.settled?(.notes)
        #expect(
            hosted.log.fadeDelayedAreas
                == [AppArea.clipboard.rawValue, AppArea.templates.rawValue])

        let start = ContinuousClock.now
        try await hosted.select(.notes)
        #expect(ContinuousClock.now - start >= .milliseconds(250))
    }

    @Test func aSwitchedOffAreaIsRemoved() async throws {
        let hosted = try await HostedKeptAreas()
        try await hosted.select(.notes)
        try await hosted.select(.clipboard)
        #expect(hosted.textView(AppArea.notes.rawValue) != nil)

        hosted.log.available = AppArea.allCases.filter { $0 != .notes }
        try await hosted.wait(for: "the notes to be removed") {
            hosted.textView(AppArea.notes.rawValue) == nil
        }
        #expect(hosted.textView(AppArea.clipboard.rawValue) != nil)
    }
}
