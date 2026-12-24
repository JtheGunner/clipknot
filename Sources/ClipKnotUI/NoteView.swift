import ClipKnotCore
import SwiftUI

/// One note: a small toolbar and the text on coloured paper. The same view fills a floating note
/// panel and the notes area. The text is always dark, whatever the system appearance.
public struct NoteView: View {
    let model: NoteEditorModel
    /// Room kept free at the leading edge for the window buttons of a floating panel, whose
    /// content reaches under its transparent title bar.
    let leadingInset: CGFloat
    @State private var confirmsDeletion = false

    /// - Parameter leadingInset: for the floating panel, the width of its window buttons (close,
    ///   minimise, zoom) plus a margin: the toolbar then starts after them instead of under them.
    public init(model: NoteEditorModel, leadingInset: CGFloat = 0) {
        self.model = model
        self.leadingInset = leadingInset
    }

    /// The room for the three window buttons of a panel when their frames cannot be measured.
    public static let fallbackWindowButtonsWidth: CGFloat = 72

    public var body: some View {
        VStack(spacing: 2) {
            toolbar
                .padding(.top, 4)
                .padding(.leading, 6 + leadingInset)
                .padding(.trailing, 6)
                .frame(height: 28)
            NoteEditorView(model: model)
            if let problem = model.saveProblem {
                ToneLabel(tone: .failure, text: problem)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
            }
        }
        // The paper stays inside the view. In the notes area the safe area reaches under the
        // translucent sidebar, so a background that ignored it would tint the sidebar; the
        // floating panel ignores the safe area itself.
        .background(Color(nsColor: model.color.paperColor), ignoresSafeAreaEdges: [])
        .environment(\.colorScheme, .light)
        .confirmationDialog("Delete note?", isPresented: $confirmsDeletion) {
            Button("Delete", role: .destructive) { model.delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The note will be deleted for good.")
        }
        .onAreaVisit(leave: { confirmsDeletion = false })
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            symbolButton("bold", String(localized: "Bold")) { model.toggleBold() }
            symbolButton("italic", String(localized: "Italic")) { model.toggleItalic() }
            symbolButton("list.bullet", String(localized: "List")) { model.toggleBullets() }
            symbolButton("checklist", String(localized: "Checklist")) { model.toggleChecklist() }
            Menu {
                ForEach(Array(NoteEditorModel.tableSizeTitles.enumerated()), id: \.offset) {
                    index, title in
                    Button(title) { model.insertTable(sizeIndex: index) }
                }
            } label: {
                Image(systemName: "tablecells")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Insert table")
            .accessibilityLabel(String(localized: "Insert table"))
            Spacer()
            Menu {
                ForEach(NoteColorPalette.shared.choices, id: \.self) { color in
                    Toggle(
                        color.displayName,
                        isOn: Binding(
                            get: { model.color == color }, set: { _ in model.setColor(color) }))
                }
            } label: {
                Image(systemName: "paintpalette")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Colour")
            .accessibilityLabel(String(localized: "Colour"))
            symbolButton("trash", String(localized: "Delete note …")) {
                if model.isEmpty { model.delete() } else { confirmsDeletion = true }
            }
        }
        .foregroundStyle(.black)
    }

    private func symbolButton(
        _ symbol: String, _ label: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}
