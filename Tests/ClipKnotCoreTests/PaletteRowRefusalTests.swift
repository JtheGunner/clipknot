import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct PaletteRowRefusalTests {
    private static let nonTemplateModes = PaletteMode.allCases.filter { $0 != .templates }

    private let textRow = Self.row(of: .text)
    private let imageRow = Self.row(of: .image)
    private let templateRow = PaletteRow(
        template: Template(
            id: 1, name: "Greeting", body: "Hello {{name}}", createdAt: Date(), updatedAt: Date()))

    @Test(arguments: nonTemplateModes)
    func aTextRowTakesFiltersAndGoesIntoTheQueue(mode: PaletteMode) {
        #expect(mode.filterRefusal(for: textRow) == nil)
        #expect(mode.queueRefusal(for: textRow) == nil)
    }

    @Test(arguments: nonTemplateModes)
    func anImageRowIsRefused(mode: PaletteMode) {
        #expect(mode.filterRefusal(for: imageRow) == "Filters do not apply to images.")
        #expect(mode.queueRefusal(for: imageRow) == "Images cannot be added to the queue.")
    }

    @Test func aTemplateRowIsRefused() {
        #expect(
            PaletteMode.templates.filterRefusal(for: templateRow)
                == "Filters do not apply to templates.")
        #expect(
            PaletteMode.templates.queueRefusal(for: templateRow)
                == "Templates cannot be added to the queue.")
    }

    private static func row(of kind: ContentKind) -> PaletteRow {
        PaletteRow(
            hit: SearchHit(
                contentID: 1, text: "entry", kind: kind.rawValue, lastCopiedAt: Date(),
                occurrenceCount: 1, lastAppName: nil, lastWindowTitle: nil, lastURL: nil))
    }
}
