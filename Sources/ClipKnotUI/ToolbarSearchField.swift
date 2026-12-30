import SwiftUI

/// The search entry of an `AreaToolbar`: a button that opens a popover with the search field.
///
/// A custom text field has no menu representation, so it vanished in the toolbar's overflow menu
/// while still holding the focus. A titled button becomes a normal menu entry there, and
/// `toolbarSearchPopover(_:)` on the area shows the field for it. The symbol is filled while a
/// search term is active, so the term stays recognisable with the field hidden.
struct ToolbarSearchField: View {
    let search: AreaToolbarSearch

    /// Symbol of the toolbar button: filled while a search term is active.
    static func symbolName(for text: String) -> String {
        text.isEmpty ? "magnifyingglass" : "magnifyingglass.circle.fill"
    }

    var body: some View {
        let text = search.text.wrappedValue
        Button {
            search.presentation.toggle()
        } label: {
            Label("Find", systemImage: Self.symbolName(for: text))
        }
        .help(text.isEmpty ? search.prompt : "\(search.prompt): \(text)")
        // ⌘F opens the field like it does for the system search field, also from the overflow menu.
        .keyboardShortcut("f")
        .background(ToolbarSearchButtonMarker(presentation: search.presentation))
        .searchPopover(search, at: .button)
    }
}

extension View {
    /// Shows the search field of an area while its search button is in the overflow menu of the
    /// toolbar. Every area that passes a `search` to its `AreaToolbar` needs it.
    func toolbarSearchPopover(_ search: AreaToolbarSearch) -> some View {
        overlay(alignment: .topTrailing) {
            // As wide as the overflow button above it, so the popover points there.
            Color.clear
                .frame(width: 36, height: 1)
                .padding(.trailing, 8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .searchPopover(search, at: .content)
        }
        .onAreaVisit(leave: { search.presentation.close() })
    }

    fileprivate func searchPopover(
        _ search: AreaToolbarSearch, at anchor: ToolbarSearchPresentation.Anchor
    ) -> some View {
        popover(isPresented: search.presentation.isPresented(at: anchor), arrowEdge: .bottom) {
            SearchPopoverContent(search: search)
        }
    }
}

private struct SearchPopoverContent: View {
    let search: AreaToolbarSearch
    @FocusState private var isFocused: Bool

    var body: some View {
        InputField(
            text: search.text, prompt: search.prompt, systemImage: "magnifyingglass",
            showsClearButton: true, clearTitle: String(localized: "Clear search"),
            focus: $isFocused
        )
        .frame(width: 240)
        .padding(10)
        .onAppear { isFocused = true }
        .onSubmit { search.presentation.close() }
    }
}
