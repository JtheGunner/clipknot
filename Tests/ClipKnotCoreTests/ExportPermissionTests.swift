import Foundation
import Testing

@testable import ClipKnotCore

/// An export holds the whole history in plain text, so only the user may read it.
@Suite struct ExportPermissionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func names(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path)
    }

    /// An empty folder that everybody can read, like a shared one.
    private func sharedFolder(in temp: TemporaryDatabase) throws -> URL {
        let folder = temp.directory.appendingPathComponent("shared")
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755])
        return folder
    }

    @Test(arguments: ExportVariant.allCases)
    func onlyTheUserCanReadAnExport(_ variant: ExportVariant) throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        _ = try ContentStore(database: database, sessions: nil).record(text: "a copied text")
        let folder = try sharedFolder(in: temp)

        let result = try DataExporter(database: database).export(variant, to: folder, now: now)

        #expect(try names(in: folder) == [result.url.lastPathComponent])
        guard variant == .csv else {
            #expect(try mode(result.url) == 0o600)
            return
        }
        #expect(try mode(result.url) == 0o700)
        let files = try names(in: result.url)
        #expect(files.count == 5)
        for file in files {
            #expect(try mode(result.url.appendingPathComponent(file)) == 0o600, "\(file)")
        }
    }

    /// Something in the way of the final name makes the last step fail.
    @Test(arguments: ExportVariant.allCases)
    func aFailedExportLeavesNothingBehind(_ variant: ExportVariant) throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let exporter = DataExporter(database: try temp.open())
        let name = try exporter.export(
            variant, to: try sharedFolder(in: temp), now: now
        ).url.lastPathComponent
        let folder = temp.directory.appendingPathComponent("blocked")
        let obstacle = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: obstacle, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: obstacle.appendingPathComponent("other"))

        #expect(throws: (any Error).self) {
            try exporter.export(variant, to: folder, now: now)
        }

        #expect(try names(in: folder) == [name])
        #expect(try names(in: obstacle) == ["other"])
    }

    @Test func theFolderIsPrivateWhileItIsFilledAndGoneWhenThatFails() throws {
        struct Stop: Error {}
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let folder = try sharedFolder(in: temp)
        let target = folder.appendingPathComponent("export")

        #expect(throws: Stop.self) {
            try PrivateFiles.writeFolder(to: target) { partial in
                #expect(try mode(partial) == 0o700)
                #expect(partial.lastPathComponent.hasPrefix("."))
                try PrivateFiles.create(
                    Data("half".utf8), at: partial.appendingPathComponent("a.csv"))
                #expect(!FileManager.default.fileExists(atPath: target.path))
                throw Stop()
            }
        }

        #expect(try names(in: folder).isEmpty)
    }

    /// Creating never opens what is already there, such as a link somebody else placed.
    @Test func anExistingFileIsNotOpenedWhenCreating() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let folder = try sharedFolder(in: temp)
        let file = folder.appendingPathComponent("a.csv")
        try Data("before".utf8).write(to: file)

        #expect(throws: POSIXError.self) {
            try PrivateFiles.create(Data("after".utf8), at: file)
        }

        #expect(try Data(contentsOf: file) == Data("before".utf8))
    }
}
