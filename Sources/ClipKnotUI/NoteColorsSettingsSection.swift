import AppKit
import ClipKnotCore
import SwiftUI

/// The settings section for the colours of notes: the user adds colours of their own, names,
/// recolours and deletes them. They show up in the colour menu of every note.
struct NoteColorsSettingsSection: View {
    @State private var palette = NoteColorPalette.shared

    var body: some View {
        Section {
            ForEach(palette.customColors) { color in
                row(for: color)
            }
            Button("Add colour", systemImage: "plus") {
                palette.addColor(
                    name: "", paper: NSColor(srgbRed: 1.0, green: 0.86, blue: 0.64, alpha: 1))
            }
            .disabled(!palette.canAddColor)
            .help(
                palette.canAddColor
                    ? String(localized: "Create a custom note colour")
                    : String(
                        localized: "At most \(NoteColorLibrary.limit) custom colours are possible"))
        } header: {
            Text("Note colours")
        } footer: {
            Text(
                "Custom colours appear in the colour menu of every note, in addition to the five built-in ones. The text in notes stays dark. When a colour is deleted, its notes appear yellow."
            )
        }
    }

    private func row(for color: CustomNoteColor) -> some View {
        VStack(alignment: .leading, spacing: AreaSpacing.heading / 2) {
            HStack {
                ColorPicker(
                    String(localized: "Colour of \(color.name)"), selection: paper(of: color),
                    supportsOpacity: false
                )
                .labelsHidden()
                TextField(
                    "Name",
                    text: Binding(
                        get: { color.name },
                        set: { palette.renameColor(id: color.id, to: $0) }),
                    prompt: Text("Custom colour")
                )
                Button("Delete", systemImage: "trash", role: .destructive) {
                    palette.removeColor(id: color.id)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Delete this colour; its notes appear yellow")
            }
            if color.contrastWithNoteText < NoteColorLibrary.readableContrast {
                Text("Dark colour: the dark text in notes is hard to read on it.")
                    .font(AreaFont.detail)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func paper(of color: CustomNoteColor) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: palette.paperColor(of: color.noteColor)) },
            set: { palette.recolor(id: color.id, to: NSColor($0)) })
    }
}
