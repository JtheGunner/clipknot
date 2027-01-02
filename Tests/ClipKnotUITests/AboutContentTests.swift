import ClipKnotCore
import Foundation
import Testing

@testable import ClipKnotUI

@Suite struct AboutContentTests {
    @Test func theProjectLinksPointAtTheRepository() {
        let repository = "https://github.com/JtheGunner/clipknot"
        #expect(
            ProjectLink.allCases.map(\.url.absoluteString) == [
                repository,
                "\(repository)/releases",
                "\(repository)#readme",
                "\(repository)/issues/new",
                "https://github.com/sponsors/JtheGunner",
            ])
    }

    @Test func theProjectLinksHaveTheirOwnTitles() {
        let titles = ProjectLink.allCases.map(\.title)
        #expect(
            titles == [
                "GitHub", "What’s new", "Documentation", "Report a problem",
                "Support development",
            ])
    }

    @Test func aLicenseIsReadFromTheBundledResources() throws {
        let resources = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: resources) }
        let folder = resources.appendingPathComponent("Licenses")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "MIT text".write(
            to: folder.appendingPathComponent("ClipKnot.txt"), atomically: true, encoding: .utf8)

        #expect(LicenseDocument.clipKnot.text(in: resources) == "MIT text")
        #expect(LicenseDocument.sqlCipher.text(in: resources) == nil)
    }

    @Test func aBuildWithoutResourcesHasNoLicenseText() {
        for document in LicenseDocument.allCases {
            #expect(document.text(in: nil) == nil)
        }
    }

    @Test func theBundleScriptShipsEveryLicense() throws {
        let script = try String(
            contentsOf: LocalizationCatalog.repositoryRoot
                .appendingPathComponent("scripts/bundle-app.sh"), encoding: .utf8)
        for document in LicenseDocument.allCases {
            #expect(script.contains(document.fileName), "\(document.fileName)")
        }
    }
}
