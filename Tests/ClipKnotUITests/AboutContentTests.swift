import AppKit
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

    @MainActor @Test func theCopiedDiagnosticsAreMarkedAsClipKnotsOwn() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let version = AppVersion(infoDictionary: ["CFBundleShortVersionString": "0.7.1"])

        #expect(OwnCopyWriter(pasteboard: pasteboard).copyDiagnostics(of: version))

        #expect(pasteboard.string(forType: .string)?.hasPrefix("ClipKnot 0.7.1\nmacOS ") == true)
        #expect(pasteboard.types?.contains(.init(OwnCopyWriter.markerType)) == true)
    }

    @Test func eachLicenseButtonNamesItsLicense() {
        #expect(
            LicenseDocument.allCases.map(\.showLabel) == [
                "Show the ClipKnot license", "Show the SQLCipher and SQLite license",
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

    @Test func theLicenseScriptCopiesEveryLicense() throws {
        let sandbox = try LicenseScriptSandbox(sqlCipherLicense: "SQLCipher text")
        defer { sandbox.remove() }

        #expect(try sandbox.run() == 0)
        #expect(LicenseDocument.sqlCipher.text(in: sandbox.resources) == "SQLCipher text")
        #expect(LicenseDocument.clipKnot.text(in: sandbox.resources)?.contains("MIT") == true)
    }

    /// SwiftPM checks its dependencies out read-only. A copy that kept this mode could not be
    /// replaced by a second run, and `xattr -dr` on the downloaded app would fail on it.
    @Test func theShippedLicensesAreWritableForTheirOwner() throws {
        let sandbox = try LicenseScriptSandbox(sqlCipherLicense: "SQLCipher text", isReadOnly: true)
        defer { sandbox.remove() }

        #expect(try sandbox.run() == 0)
        #expect(try sandbox.run() == 0)
        for document in LicenseDocument.allCases {
            let file = sandbox.resources.appendingPathComponent("Licenses/\(document.fileName)")
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            #expect(attributes[.posixPermissions] as? Int == 0o644, "\(document.fileName)")
        }
    }

    @Test(arguments: [nil, ""])
    func theLicenseScriptFailsWithoutALicense(sqlCipherLicense: String?) throws {
        let sandbox = try LicenseScriptSandbox(sqlCipherLicense: sqlCipherLicense)
        defer { sandbox.remove() }

        #expect(try sandbox.run() != 0)
    }

    @Test func theBundleScriptShipsTheLicenses() throws {
        let script = try String(
            contentsOf: LocalizationCatalog.repositoryRoot
                .appendingPathComponent("scripts/bundle-app.sh"), encoding: .utf8)
        #expect(script.contains("./scripts/bundle-licenses.sh \"$resources\""))
    }
}

/// A checkout directory and a resources directory for one run of `scripts/bundle-licenses.sh`.
private struct LicenseScriptSandbox {
    private let root: URL
    var resources: URL { root.appendingPathComponent("Resources") }

    /// `sqlCipherLicense` is the license file of the checkout; nil leaves it out.
    init(sqlCipherLicense: String?, isReadOnly: Bool = false) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let checkout = root.appendingPathComponent("checkouts/SQLCipher.swift")
        try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)
        let license = checkout.appendingPathComponent("LICENSE.md")
        try sqlCipherLicense?.write(to: license, atomically: true, encoding: .utf8)
        if isReadOnly {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o444], ofItemAtPath: license.path)
        }
    }

    func run() throws -> Int32 {
        let process = Process()
        process.executableURL = LocalizationCatalog.repositoryRoot
            .appendingPathComponent("scripts/bundle-licenses.sh")
        process.arguments = [resources.path, root.appendingPathComponent("checkouts").path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
