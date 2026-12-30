import AppKit
import SwiftUI

/// Whether the search field of an area is open, and what its popover points at.
///
/// The search button is no reliable anchor: once the toolbar has moved it into the overflow menu,
/// its view is in no window, and a popover attached to it can close again at once. The popover
/// then hangs on the content of the area, below the overflow button.
@MainActor @Observable final class ToolbarSearchPresentation {
    enum Anchor {
        /// The search button in the toolbar.
        case button
        /// The top trailing corner of the area.
        case content
    }

    /// What the open popover points at; nil while it is closed.
    private(set) var anchor: Anchor?
    /// A view behind the search button that tells whether the button is in the window.
    @ObservationIgnored weak var buttonMarker: NSView?

    /// Opens the field, or closes it if it is open.
    func toggle() {
        switch anchor {
        case .content:
            // The area stays in the window, so the field is open wherever the button is by now.
            close()
        case .button where isButtonShown:
            close()
        case .button, nil:
            // A popover closes together with a button that leaves the window.
            anchor = isButtonShown ? .button : .content
        }
    }

    func close() { anchor = nil }

    func isPresented(at place: Anchor) -> Binding<Bool> {
        Binding(
            get: { self.anchor == place },
            set: { isPresented in
                if !isPresented, self.anchor == place { self.close() }
            })
    }

    private var isButtonShown: Bool {
        guard let buttonMarker else { return false }
        return buttonMarker.window != nil && !buttonMarker.isHiddenOrHasHiddenAncestor
    }
}

/// An empty view behind the search button that the presentation looks up.
struct ToolbarSearchButtonMarker: NSViewRepresentable {
    let presentation: ToolbarSearchPresentation

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        presentation.buttonMarker = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        presentation.buttonMarker = view
    }
}
