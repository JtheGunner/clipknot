import AppKit
import ClipKnotCore
import os

/// Pastes the previous clipboard history entry, or the current one through the filter used last, into the
/// app in front when its shortcut is pressed.
@MainActor
final class QuickPasteController {
    private nonisolated static let logger = Logger(
        subsystem: AppInfo.bundleIdentifier, category: "quick-paste")

    private let source: QuickPasteSource
    private let lastFilter: LastFilterStore
    private let customFilters: () -> [CustomFilter]
    private let pasteControl: PasteControl
    private let loadImage: (Int64) throws -> PasteboardImage?
    private let loadFlavours: (Int64) throws -> [String: Data]
    private let coordinator: PasteCoordinator
    private let notice = NoticeHUD()

    init(
        source: QuickPasteSource, lastFilter: LastFilterStore,
        customFilters: @escaping () -> [CustomFilter] = { [] }, pasteControl: PasteControl,
        loadImage: @escaping (Int64) throws -> PasteboardImage?,
        loadFlavours: @escaping (Int64) throws -> [String: Data],
        coordinator: PasteCoordinator
    ) {
        self.source = source
        self.lastFilter = lastFilter
        self.customFilters = customFilters
        self.pasteControl = pasteControl
        self.loadImage = loadImage
        self.loadFlavours = loadFlavours
        self.coordinator = coordinator
    }

    /// The entry copied before the newest one, with its formatting or image.
    func pastePrevious() {
        guard let hit = lookUp({ try source.previous() }) else {
            notice.show(String(localized: "There is no previous item."))
            return
        }
        guard let content = content(of: hit) else { return }
        paste(content)
    }

    /// The newest entry as text, changed by the filter the palette used last.
    func pasteWithLastFilter() {
        guard let filter = lastFilter.filter else {
            notice.show(String(localized: "No filter used yet – pick one with ⌥↩ in the palette."))
            return
        }
        guard
            let transform = filter.transform(using: CustomFilterLibrary(filters: customFilters()))
        else {
            notice.show(String(localized: "The last used filter no longer exists."))
            return
        }
        guard let hit = lookUp({ try source.current() }) else {
            notice.show(String(localized: "There is no entry yet."))
            return
        }
        guard hit.kind != ContentKind.image.rawValue else {
            notice.show(String(localized: "Filters do not apply to images."))
            return
        }
        do {
            paste(.text(try transform(hit.text)))
        } catch {
            notice.show(
                error as? CustomFilterError == .inputTooLarge
                    ? String(localized: "Filter cancelled: the text is too large (over 4 MB).")
                    : String(localized: "Filter cancelled: the result is too large."))
        }
    }

    private func lookUp(_ query: () throws -> SearchHit?) -> SearchHit? {
        do {
            return try query()
        } catch {
            Self.logger.error(
                "Reading the clipboard history failed: \(String(describing: error), privacy: .public)"
            )
            return nil
        }
    }

    /// Nil, after telling the user, when a stored image cannot be read.
    private func content(of hit: SearchHit) -> PasteContent? {
        if hit.kind == ContentKind.image.rawValue {
            do {
                if let image = try loadImage(hit.contentID) { return .image(image) }
            } catch {
                Self.logger.error(
                    "Reading the image failed: \(String(describing: error), privacy: .public)")
            }
            notice.show(String(localized: "The image is no longer available."))
            return nil
        }
        do {
            let flavours = try loadFlavours(hit.contentID)
            return flavours.isEmpty ? .text(hit.text) : .richText(hit.text, flavours)
        } catch {
            Self.logger.error(
                "Reading the formatting failed: \(String(describing: error), privacy: .public)")
            return .text(hit.text)
        }
    }

    private func paste(_ content: PasteContent) {
        // The shortcut is global and does not take the focus away from the app in front.
        let target = PaletteController.frontmostForeignTarget()
        let restorePrevious = pasteControl.restoresClipboard
        Task { [coordinator, notice] in
            let outcome = await coordinator.paste(
                content, into: target, restorePrevious: restorePrevious)
            if let message = PaletteController.notice(for: outcome) { notice.show(message) }
        }
    }
}
