import Foundation

/// Safe paste as ClipKnot's own pastes use it: what they write goes to the pasteboard only in the
/// version the target may get.
public protocol PasteProtecting: AnyObject, Sendable {
    var isActive: Bool { get }
    /// The user's clip, also while placeholders stand in for it; nil when it cannot be read.
    func setAside() async -> SafePasteClipboard.SetAside?
    /// Writes `content` in the version for the target. Returns what tells the content apart from
    /// a later copy, or nil when it could not be written.
    ///
    /// - Parameter setAside: the clip that `putBack` will bring back.
    func place(
        _ content: SafePasteClip, for target: PasteTarget,
        setAside: SafePasteClipboard.SetAside?
    ) async -> Int?
    /// Nothing comes back after the content of `place`: it was copied, not pasted.
    func keepPlaced(_ id: Int) async
    /// Looks once more at what is in front, right before Command+V. False when the paste must not
    /// happen.
    func confirmPaste() async -> Bool
    /// Puts the user's clip back unless something was copied after `place`.
    func putBack(_ setAside: SafePasteClipboard.SetAside, after id: Int) async
}

extension PasteContent {
    /// The same flavours and marker as `OwnCopyWriter` writes.
    var safePasteClip: SafePasteClip {
        var flavours: [SafePasteClip.Flavour]
        switch self {
        case .text(let text):
            flavours = SafePasteClip.Item.plain(text).flavours
        case .richText(let text, let rich):
            flavours = SafePasteClip.Item.plain(text).flavours
            flavours += rich.sorted { $0.key < $1.key }.map { .init(type: $0.key, data: $0.value) }
        case .image(let image):
            let type = image.format == .png ? "public.png" : "public.tiff"
            flavours = [.init(type: type, data: image.data)]
        }
        flavours.append(.init(type: OwnCopyWriter.markerType, data: Data()))
        return SafePasteClip(items: [.init(flavours: flavours)])
    }
}
