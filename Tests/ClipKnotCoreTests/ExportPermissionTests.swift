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

    /// `ls -le` of a file or folder: the permissions with an entry per line of its access list.
    private func listing(_ url: URL) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ls")
        process.arguments = ["-lde", url.path]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private func passOnReadAccess(from folder: URL) throws {
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = [
            "+a", "everyone allow read,list,search,file_inherit,directory_inherit", folder.path,
        ]
        try chmod.run()
        chmod.waitUntilExit()
        #expect(chmod.terminationStatus == 0)
    }

    /// A shared folder can pass on an access list that lets others read in spite of the mode.
    @Test(arguments: ExportVariant.allCases)
    func anExportTakesNoAccessListFromItsFolder(_ variant: ExportVariant) throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let folder = try sharedFolder(in: temp)
        try passOnReadAccess(from: folder)
        let control = folder.appendingPathComponent("control")
        try Data().write(to: control)
        #expect(try listing(control).contains("everyone"))

        let result = try DataExporter(database: try temp.open())
            .export(variant, to: folder, now: now)

        #expect(try !listing(result.url).contains("everyone"))
        if variant == .csv {
            for file in try names(in: result.url) {
                let url = result.url.appendingPathComponent(file)
                #expect(try !listing(url).contains("everyone"), "\(file)")
            }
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

        var staging: URL?
        #expect(throws: Stop.self) {
            try PrivateFiles.writeFolder(to: target) { partial in
                #expect(try mode(partial) == 0o700)
                #expect(try mode(partial.deletingLastPathComponent()) == 0o700)
                #expect(try names(in: folder).isEmpty)
                staging = partial.deletingLastPathComponent()
                try PrivateFiles.create(
                    Data("half".utf8), at: partial.appendingPathComponent("a.csv"))
                #expect(!FileManager.default.fileExists(atPath: target.path))
                throw Stop()
            }
        }

        #expect(try names(in: folder).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: try #require(staging).path))
    }

    /// The access list is gone before the first file is created: a file that inherited it could be
    /// opened by others while it is still empty and read later.
    @Test func aFileInheritsNoAccessListWhileItIsCreated() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let folder = try sharedFolder(in: temp)
        try passOnReadAccess(from: folder)

        try PrivateFiles.writeFolder(to: folder.appendingPathComponent("export")) { staging in
            try #expect(!listing(staging).contains("everyone"))
            let file = staging.appendingPathComponent("a.csv")
            #expect(FileManager.default.createFile(atPath: file.path, contents: nil))
            try #expect(!listing(file).contains("everyone"))
        }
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

    // MARK: - Markdown

    private let markdown = MarkdownDocument(
        fileName: "day.md", text: "# new", entryCount: 1, withheldSecrets: 0)

    @Test func aMarkdownExportTakesNoAccessListFromItsFolder() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let folder = try sharedFolder(in: temp)
        try passOnReadAccess(from: folder)

        let file = try MarkdownExporter.write(markdown, to: folder)

        #expect(try !listing(file).contains("everyone"))
        #expect(try mode(file) == 0o600)
        #expect(try names(in: folder) == ["day.md"])
    }

    /// Whatever has the name already stays as it is: a file, a folder or a link to nothing.
    @Test func aMarkdownExportTakesTheFirstFreeName() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let folder = try sharedFolder(in: temp)
        let missing = folder.appendingPathComponent("missing")
        try Data("before".utf8).write(to: folder.appendingPathComponent("day.md"))
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("day-2.md"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("day-3.md"), withDestinationURL: missing)

        let file = try MarkdownExporter.write(markdown, to: folder)

        #expect(file.lastPathComponent == "day-4.md")
        #expect(try String(contentsOf: file, encoding: .utf8) == "# new")
        let first = folder.appendingPathComponent("day.md")
        #expect(try String(contentsOf: first, encoding: .utf8) == "before")
        #expect(try names(in: folder).sorted() == ["day-2.md", "day-3.md", "day-4.md", "day.md"])
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    @Test func aFailedMarkdownExportLeavesNothingBehind() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let folder = try sharedFolder(in: temp)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o555], ofItemAtPath: folder.path)

        #expect(throws: (any Error).self) { try MarkdownExporter.write(markdown, to: folder) }

        #expect(try names(in: folder).isEmpty)
    }

    /// The way for volumes such as exFAT, which cannot move a file without replacing another.
    @Test func aReservedNameIsNeverOneThatIsTaken() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let folder = try sharedFolder(in: temp)
        let source = temp.directory.appendingPathComponent("source")
        let taken = folder.appendingPathComponent("taken")
        let free = folder.appendingPathComponent("free")
        try Data("new".utf8).write(to: source)
        try Data("before".utf8).write(to: taken)

        #expect(try !PrivateFiles.moveReservingName(source, to: taken))
        #expect(try Data(contentsOf: taken) == Data("before".utf8))
        #expect(try PrivateFiles.moveReservingName(source, to: free))
        #expect(try Data(contentsOf: free) == Data("new".utf8))

        #expect(throws: POSIXError.self) {
            try PrivateFiles.moveReservingName(source, to: folder.appendingPathComponent("gone"))
        }
        #expect(try names(in: folder).sorted() == ["free", "taken"])
    }
}
