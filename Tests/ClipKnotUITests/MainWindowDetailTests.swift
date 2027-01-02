import Testing

@testable import ClipKnotUI

@Suite struct MainWindowDetailTests {
    private static let closed: [AppServicesModel.Status] = [.starting, .unavailable("broken")]

    @Test(arguments: closed)
    func theAboutPaneDoesNotNeedTheDatabase(status: AppServicesModel.Status) {
        #expect(MainWindowDetail(status: status, area: .settings, pane: .about) == .about)
    }

    @Test func everythingElseWaitsForTheDatabase() {
        #expect(MainWindowDetail(status: .starting, area: .settings, pane: .general) == .opening)
        #expect(MainWindowDetail(status: .starting, area: .clipboard, pane: .about) == .opening)
        #expect(
            MainWindowDetail(status: .unavailable("broken"), area: .notes, pane: .about)
                == .unavailable("broken"))
    }

    @Test(arguments: AppArea.allCases)
    func withTheDatabaseOpenTheAreasAreShown(area: AppArea) {
        #expect(MainWindowDetail(status: .ready, area: area, pane: .about) == .areas)
    }
}
