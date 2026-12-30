import Foundation

extension PasteContent {
    /// The text of a clipboard history entry with the formatting it was copied with. The plain
    /// text when there is none, or when it cannot be read; `onError` gets that failure.
    public static func withFormatting(
        _ text: String, loadFlavours: () throws -> [String: Data], onError: (any Error) -> Void
    ) -> PasteContent {
        do {
            let flavours = try loadFlavours()
            return flavours.isEmpty ? .text(text) : .richText(text, flavours)
        } catch {
            onError(error)
            return .text(text)
        }
    }
}

extension PaletteMode {
    /// Whether a row is pasted with its stored formatting. Rows of the snippet, template and queue
    /// modes carry ids that must never be looked up as entries, and a filter changes the text, so
    /// formatting would no longer match it.
    public func keepsFormatting(isFiltered: Bool) -> Bool {
        showsClipboardEntries && !isFiltered
    }
}
