import AppKit
import SwiftUI
import Testing

@testable import ClipKnotUI

private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

@MainActor @Observable private final class Draft {
    var text = ""
    var isShown = true
}

private struct DraftView: View {
    @Bindable var draft: Draft

    var body: some View {
        VStack {
            Text(draft.text)
            if draft.isShown {
                InputTextArea(text: $draft.text, accessibilityTitle: "Text")
            }
        }
    }
}

/// Code typed into a multi-line field has to stay as typed, whatever macOS would replace.
extension KeyboardFocusTests {
    @MainActor
    @Suite("Input text area typing", .serialized)
    struct InputTextAreaTypingTests {
        private static let typed = "DB_PASSWORD=\"Fake0 pass phrase\" 'q r' --long a... b  c "

        @Test func typedCodeStaysAsTyped() async throws {
            let draft = Draft()
            let window = try await Self.window(showing: draft)
            defer { window.close() }
            let textView = try #require(Self.textView(in: window.contentView))
            window.makeFirstResponder(textView)

            for character in Self.typed {
                let key = String(character)
                let event = try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, characters: key,
                        charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))
                textView.interpretKeyEvents([event])
            }
            try await TurnWait.settle(window, for: .milliseconds(500))

            #expect(draft.text == Self.typed)
            #expect(textView.enabledTextCheckingTypes == 0)
        }

        @Test func aFieldShownAgainReplacesNothing() async throws {
            let draft = Draft()
            let window = try await Self.window(showing: draft)
            defer { window.close() }
            draft.isShown = false
            try await TurnWait.settle(window, for: .milliseconds(150))
            draft.isShown = true
            try await TurnWait.settle(window, for: .milliseconds(150))

            let textView = try #require(Self.textView(in: window.contentView))
            #expect(textView.enabledTextCheckingTypes == 0)
        }

        @Test func twoFieldsInOneWindowAreBothCovered() async throws {
            let window = try await Self.window(
                VStack {
                    InputTextArea(text: .constant("a"), accessibilityTitle: "A")
                    InputTextArea(text: .constant("b"), accessibilityTitle: "B")
                })
            defer { window.close() }
            let views = Self.textViews(in: window.contentView)
            #expect(views.count == 2)
            #expect(views.allSatisfy { $0.enabledTextCheckingTypes == 0 })
        }

        private static func window(showing draft: Draft) async throws -> NSWindow {
            try await window(DraftView(draft: draft))
        }

        private static func window(_ root: some View) async throws -> NSWindow {
            let window = KeyWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.titled],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: root)
            // Otherwise the window shrinks to nothing while no field is shown.
            host.sizingOptions = []
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            window.orderFrontRegardless()
            try await TurnWait.settle(window, for: .milliseconds(150))
            return window
        }

        private static func textView(in view: NSView?) -> NSTextView? { textViews(in: view).first }

        private static func textViews(in view: NSView?) -> [NSTextView] {
            guard let view else { return [] }
            if let textView = view as? NSTextView { return [textView] }
            return view.subviews.flatMap(textViews)
        }
    }
}
