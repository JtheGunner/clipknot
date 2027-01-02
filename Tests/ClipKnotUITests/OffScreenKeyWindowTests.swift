import AppKit
import Testing

@MainActor
@Suite("Off-screen key window")
struct OffScreenKeyWindowTests {
    @Test func aShownWindowTouchesNoScreen() {
        let window = OffScreenKeyWindow(contentSize: NSSize(width: 500, height: 300))
        defer { window.close() }

        window.showOffScreen()

        #expect(window.isVisible)
        #expect(window.frame.origin == OffScreenKeyWindow.offScreenOrigin)
        #expect(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })
    }
}
