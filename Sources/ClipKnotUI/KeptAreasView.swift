import AppKit
import SwiftUI

/// Shows the selected area and keeps every visited one alive behind it, so that switching back
/// does not build the area again.
///
/// A newly selected area is drawn at once, but the previous area keeps the toolbar until the new
/// content has reached the screen; building the toolbar in the same update doubles the delay of
/// a switch. Hidden areas are transparent, take no clicks, are hidden from accessibility, lose
/// the keyboard focus and are passed over by the Tab key.
struct KeptAreasView<Content: View>: View {
    let selected: AppArea
    let available: [AppArea]
    @ViewBuilder let content: (AppArea) -> Content

    @State private var stack: AreaStack
    /// The selection as of the last change, read by work deferred past that change.
    @State private var latest: LatestSelection
    @State private var region = FocusRegion()

    init(
        selected: AppArea, available: [AppArea],
        @ViewBuilder content: @escaping (AppArea) -> Content
    ) {
        self.selected = selected
        self.available = available
        self.content = content
        _stack = State(initialValue: AreaStack(selected: selected))
        _latest = State(initialValue: LatestSelection(selected))
    }

    var body: some View {
        ZStack {
            ForEach(stack.kept(available: available, selected: selected), id: \.self) { area in
                let isSelected = area == selected
                content(area)
                    .environment(\.areaPresence, stack.presence(of: area, selected: selected))
                    .environment(\.showsAreaToolbar, stack.ownsToolbar(area))
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
                    .zIndex(isSelected ? 1 : 0)
            }
        }
        .background(FocusRegionMarker(region: region))
        .onChange(of: selected, initial: true) { previous, current in
            latest.area = current
            stack.visit(from: previous, to: current)
            // A module switched off moves the selection away from its area: drop that area only
            // after `visit`, which records the previous selection again.
            stack.keep(available: available, selected: current)
            region.releaseFocus()
            AfterNextCommit.run { [latest] in
                stack.settle(on: latest.area)
            }
        }
        .onChange(of: available) { _, available in
            stack.keep(available: available, selected: latest.area)
        }
    }
}

/// A reference to the current selection, for deferred work that must not act on a stale one.
@MainActor private final class LatestSelection {
    var area: AppArea

    init(_ area: AppArea) {
        self.area = area
    }
}

/// The window region the areas cover, used to take the keyboard focus away from a hidden area.
@MainActor private final class FocusRegion {
    weak var marker: NSView?

    /// Resigns the first responder if it lies inside the areas. Focus elsewhere, such as in the
    /// sidebar, stays so that the arrow keys keep moving through the areas.
    func releaseFocus() {
        guard let marker, let window = marker.window,
            let responder = window.firstResponder as? NSView, responder.window === window
        else { return }
        // A text view reports a visible rect wider than itself; only its own part counts.
        let visible = responder.bounds.intersection(responder.visibleRect)
        let shown = visible.isEmpty ? responder.bounds : visible
        let centre = responder.convert(NSPoint(x: shown.midX, y: shown.midY), to: nil)
        guard marker.convert(marker.bounds, to: nil).contains(centre) else { return }
        window.makeFirstResponder(nil)
    }
}

/// An empty view behind the areas that tells `FocusRegion` where they are.
private struct FocusRegionMarker: NSViewRepresentable {
    let region: FocusRegion

    func makeNSView(context: Context) -> NSView {
        let view = FadedViewsKeyGuard()
        region.marker = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        region.marker = view
    }
}
