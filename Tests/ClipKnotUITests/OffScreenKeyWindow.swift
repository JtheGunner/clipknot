import AppKit

/// A window that is ordered in but lies off every screen, for tests of keyboard focus and typing.
///
/// SwiftUI focus moves only in an ordered key window, and a test process never has a key window.
final class OffScreenKeyWindow: NSWindow {
    static let offScreenOrigin = NSPoint(x: -20_000, y: -20_000)

    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }

    convenience init(contentSize: NSSize) {
        self.init(
            contentRect: NSRect(origin: .zero, size: contentSize), styleMask: [.titled],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
    }

    /// Leaves the window where it is. AppKit moves a titled window back onto the nearest screen when
    /// it is ordered in.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    /// Orders the window in without anyone seeing it.
    func showOffScreen() {
        setFrameOrigin(Self.offScreenOrigin)
        orderFrontRegardless()
    }
}
