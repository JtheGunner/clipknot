import AppKit
import Foundation
import Testing

@testable import ClipKnotCore

/// Notes and templates are exported as they are; the export counts those that hold a secret so the
/// app can warn before it writes a file.
@Suite struct ExportSecretWarningTests {
    // Built at runtime so no secret-shaped literal sits in the source.
    private let secret = "gh" + "p_" + "aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xYzAB"

    private func addNote(_ text: String, to database: Database) throws {
        let rtf = try #require(
            NSAttributedString(string: text).rtf(
                from: NSRange(location: 0, length: (text as NSString).length),
                documentAttributes: [:]))
        _ = try NoteStore(database: database).create(color: .green, rtf: rtf)
    }

    @Test(arguments: ExportVariant.allCases)
    func notesAndTemplatesWithSecretsAreCountedAndStillExported(_ variant: ExportVariant) throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        try addNote("key \(secret)", to: database)
        try addNote("harmless", to: database)
        let templates = TemplateStore(database: database)
        _ = try templates.add(name: "In the body", body: "token \(secret)")
        _ = try templates.add(name: "Name \(secret)", body: "Hello")
        _ = try templates.add(name: "Harmless", body: "Hello")

        let exporter = DataExporter(database: database)
        let prepared = try exporter.prepare(variant)
        #expect(prepared.notesWithSecrets == 1)
        #expect(prepared.templatesWithSecrets == 2)
        #expect(prepared.containsSecrets)

        let result = try exporter.write(prepared, to: temp.directory)
        #expect(result.entryCount == 5)
        #expect(result.withheldSecrets == 0)
        let files =
            variant == .csv
            ? ["notes.csv", "templates.csv"].map { result.url.appendingPathComponent($0) }
            : [result.url]
        for file in files {
            #expect(try String(decoding: Data(contentsOf: file), as: UTF8.self).contains(secret))
        }
    }

    @Test func harmlessAndExceptedTextsAreNotCounted() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        // An exception is usually stored trimmed; notes and templates keep their line breaks.
        try addNote("\(secret)\n", to: database)
        try addNote("harmless", to: database)
        let templates = TemplateStore(database: database)
        _ = try templates.add(name: "Key", body: secret)
        _ = try templates.add(name: "Key with a line break", body: "\(secret)\n")

        let secret = secret
        let prepared = try DataExporter(database: database, isException: { $0 == secret })
            .prepare(.backup)

        #expect(!prepared.containsSecrets)
    }

    /// With trimming switched off, a captured text becomes an exception with its line break.
    @Test func anExceptionWithALineBreakIsRespected() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let excepted = "\(secret)\n"
        try addNote(excepted, to: database)
        _ = try TemplateStore(database: database).add(name: "Key", body: excepted)

        let prepared = try DataExporter(database: database, isException: { $0 == excepted })
            .prepare(.backup)

        #expect(!prepared.containsSecrets)
    }

    /// Only the backup carries the formatted text, and with it the targets of links.
    @Test func aSecretInALinkTargetCountsForTheBackupOnly() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let url = try #require(URL(string: "https://example.com/?token=\(secret)"))
        let text = NSAttributedString(string: "click here", attributes: [.link: url])
        let rtf = try #require(
            text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:]))
        _ = try NoteStore(database: database).create(color: .green, rtf: rtf)
        let exporter = DataExporter(database: database)

        #expect(try exporter.prepare(.backup).notesWithSecrets == 1)
        #expect(try exporter.prepare(.json).notesWithSecrets == 0)
        #expect(try exporter.prepare(.csv).notesWithSecrets == 0)
    }

    /// The backup writes the data of a note as it is, so one that cannot be checked counts.
    @Test func anUnreadableNoteCountsForTheBackupAndAnEmptyOneDoesNot() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let notes = NoteStore(database: database)
        _ = try notes.create(color: .green)
        _ = try notes.create(color: .green, rtf: Data("no rtf \(secret)".utf8))
        let exporter = DataExporter(database: database)

        #expect(try exporter.prepare(.backup).notesWithSecrets == 1)
        #expect(try exporter.prepare(.json).notesWithSecrets == 0)
    }

    @Test func secretsLeftOutOfTheClipboardDoNotCount() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        _ = try ContentStore(database: database, sessions: nil).record(text: secret)

        let prepared = try DataExporter(database: database).prepare(.json)

        #expect(!prepared.containsSecrets)
        #expect(prepared.document.withheldSecrets == 1)
    }
}
