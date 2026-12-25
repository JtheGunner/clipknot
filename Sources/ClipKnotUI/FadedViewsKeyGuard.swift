import AppKit

/// Keeps the Tab key out of the transparent views in the region this view covers.
///
/// Kept areas are only transparent, and AppKit's key view loop passes over hidden views, not
/// transparent ones. SwiftUI hosts every AppKit view of an area on its own, so there is no
/// container to hide, and a view hidden for good would have to be shown again in step with
/// SwiftUI's updates. So the transparent views are hidden while a Tab press is handled, and only
/// then.
final class FadedViewsKeyGuard: NSView {
    private static let tabKeyCode: UInt16 = 48

    private var monitor: Any?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard newWindow != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isTab = event.keyCode == Self.tabKeyCode
            let windowNumber = event.windowNumber
            if isTab {
                MainActor.assumeIsolated { self?.hideFadedViews(forWindow: windowNumber) }
            }
            return event
        }
    }

    private func hideFadedViews(forWindow windowNumber: Int) {
        guard let window, window.windowNumber == windowNumber, let content = window.contentView
        else { return }
        let hidden = fadedViews(in: content, region: convert(bounds, to: nil))
        for view in hidden { view.isHidden = true }
        // The key press is handled before the next turn of the main queue.
        DispatchQueue.main.async {
            for view in hidden { view.isHidden = false }
        }
    }

    /// The outermost transparent views in `region` that are not hidden already.
    private func fadedViews(in view: NSView, region: NSRect) -> [NSView] {
        guard !view.isHidden else { return [] }
        if view.alphaValue == 0 {
            let frame = view.convert(view.bounds, to: nil)
            return region.contains(NSPoint(x: frame.midX, y: frame.midY)) ? [view] : []
        }
        return view.subviews.flatMap { fadedViews(in: $0, region: region) }
    }
}
