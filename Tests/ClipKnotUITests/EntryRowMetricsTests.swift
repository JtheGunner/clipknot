import Testing

@testable import ClipKnotUI

@Suite("Entry row metrics")
struct EntryRowMetricsTests {
    @Test func iconColumnFitsAnImageThumbnail() {
        #expect(EntryRowMetrics.iconSide == 32)
    }

    @Test func theIconColumnFollowsTheRoomyTableStyle() {
        #expect(EntryRowMetrics.iconSide == AreaTableStyle.roomy.leadingSide)
    }
}

@Suite("Entry row button")
@MainActor
struct EntryRowButtonTests {
    @Test func theHoverFillShowsOnlyWhileThePointerIsOver() {
        #expect(EntryRowButton.hoverFillOpacity(isHovered: false) == 0)
        #expect(EntryRowButton.hoverFillOpacity(isHovered: true) > 0)
    }

    @Test func theHoverFillFitsTheRoundedSquareOfTheButton() {
        #expect(EntryRowButton.hitSide >= 22)
        #expect(EntryRowButton.hitSide <= AreaTableStyle.compact.rowHeight)
    }
}
