import ClipKnotCore
import SwiftUI

/// The sheet that shows every place that may be a password remnant or ordinary text, with the text
/// that would be removed, and asks for each whether to keep or clean it.
struct RemainderReviewSheet: View {
    let review: RemainderReview
    let apply: () -> Void
    let cancel: () -> Void

    @State private var selection: UnclearRemainder.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Unclear password remnants").font(AreaFont.heading)
            Text(
                "ClipKnot cannot tell whether the marked text is the rest of a password or ordinary text. Decide for each place. Removed text cannot be restored; places you keep are shown again next time."
            )
            .font(AreaFont.note)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            table
            HStack {
                Text("Selected for cleanup: \(review.cleanedIDs.count) of \(review.places.count)")
                    .font(AreaFont.detail)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Apply", action: apply)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 700, height: 440)
    }

    private var table: some View {
        AreaTable(
            area: "remainder-review", rows: review.places, selection: $selection,
            // Never seen: the sheet only opens with places.
            empty: AreaEmptyState(
                title: String(localized: "No remnants found."), systemImage: "checkmark.circle",
                description: ""),
            onOpen: { _ in }, menu: { _ in EmptyView() },
            columns: {
                TableColumn("Unclear place") { (place: UnclearRemainder) in
                    RemainderPlaceCell(place: place)
                }
                .width(min: 300, ideal: 420)
                .customizationID("place")
                TableColumn("Action") { (place: UnclearRemainder) in
                    RemainderChoicePicker(
                        cleans: Binding(
                            get: { review.cleans(place.id) },
                            set: { review.setCleans($0, place.id) }))
                }
                .width(.choice)
                .customizationID("action")
            })
    }
}

/// Keep or clean one place.
struct RemainderChoicePicker: View {
    @Binding var cleans: Bool

    var body: some View {
        Picker("Action", selection: $cleans) {
            Text("Keep").tag(false)
            Text("Clean up").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

/// The snippet, where in it the place is, and the text around the place. The text to remove is
/// marked and never cut, however many lines it needs.
struct RemainderPlaceCell: View {
    let place: UnclearRemainder

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AreaPrimaryCell(
                title: PaletteRow.title(of: place.snippetText), subtitle: Self.location(of: place),
                titleStyle: .code, fullText: place.snippetText)
            Text(Self.marked(place.excerpt))
                .font(AreaFont.code)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(
                    String(
                        localized:
                            "Would be removed: \(place.removedText). Before it: \(place.excerpt.before)"
                    ))
        }
        .padding(.bottom, 4)
    }

    static func location(of place: UnclearRemainder) -> String {
        switch place.field {
        case .variant:
            place.variantCount > 1
                ? String(localized: "In the text of one of \(place.variantCount) variants")
                : String(localized: "In the text")
        case .comment: String(localized: "In the comment")
        case .topic: String(localized: "In the topic")
        }
    }

    /// Underlined as well as coloured, so the mark does not depend on telling colours apart.
    static func marked(_ excerpt: UnclearRemainder.Excerpt) -> AttributedString {
        var before = AttributedString(excerpt.before)
        before.foregroundColor = .secondary
        var removed = AttributedString(excerpt.removed)
        removed.backgroundColor = AreaTone.failure.color.opacity(0.25)
        removed.underlineStyle = .single
        var after = AttributedString(excerpt.after)
        after.foregroundColor = .secondary
        return before + removed + after
    }
}
