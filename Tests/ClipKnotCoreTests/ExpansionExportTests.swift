import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct ExpansionExportTests {
    private struct Fixture {
        let temp: TemporaryDatabase
        let database: Database
        let expansions: TextExpansionStore
        let snippets: SnippetStore
        let templates: TemplateStore

        init() throws {
            temp = try TemporaryDatabase()
            database = try temp.open()
            expansions = TextExpansionStore(database: database)
            snippets = SnippetStore(database: database)
            templates = TemplateStore(database: database)
        }

        @discardableResult
        func addSnippet(_ text: String, abbreviation: String? = nil) throws -> Int64 {
            guard
                case .inserted(let id) = try snippets.add(
                    text: text, language: .shell, origin: .manual, appName: nil)
            else { throw TemplateError.notFound }
            if let abbreviation { try expansions.set(abbreviation, for: .snippet(id)) }
            return id
        }

        @discardableResult
        func addTemplate(_ name: String, abbreviation: String? = nil) throws -> Int64 {
            let id = try templates.add(name: name, body: "body of \(name)").id
            if let abbreviation { try expansions.set(abbreviation, for: .template(id)) }
            return id
        }

        func document() throws -> ExportDocument {
            try DataExporter(database: database).document(includesBinary: true)
        }

        @discardableResult
        func importing(_ document: ExportDocument) throws -> BackupImportReport {
            try BackupImporter(database: database).run(document)
        }

        func abbreviations() throws -> [String] {
            try expansions.all().map(\.abbreviation).sorted()
        }
    }

    @Test func abbreviationsTravelThroughAnExportAndImport() throws {
        let source = try Fixture()
        let target = try Fixture()
        defer {
            source.temp.remove()
            target.temp.remove()
        }
        try source.addSnippet("docker ps", abbreviation: ";dp")
        try source.addTemplate("Gruss", abbreviation: ";gr")
        let data = try JSONEncoder().encode(source.document())

        let report = try target.importing(try JSONDecoder().decode(ExportDocument.self, from: data))

        #expect(report.abbreviationsNotImported == 0)

        #expect(try target.abbreviations() == [";dp", ";gr"])
        #expect(try target.expansions.content(for: ";dp") == .snippet(text: "docker ps"))
        #expect(try source.document().version == 1)
    }

    @Test func aDocumentWithoutTheFieldStillDecodes() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try fixture.addSnippet("docker ps")
        try fixture.addTemplate("Gruss")

        let data = try JSONEncoder().encode(fixture.document())
        let json = String(decoding: data, as: UTF8.self)

        #expect(!json.contains("abbreviation"))
        #expect(try JSONDecoder().decode(ExportDocument.self, from: data).templates.count == 1)
    }

    @Test func aCollidingAbbreviationIsDroppedAndTheElementImportedWithoutIt() throws {
        let source = try Fixture()
        let target = try Fixture()
        defer {
            source.temp.remove()
            target.temp.remove()
        }
        try source.addSnippet("docker ps", abbreviation: ";dp")
        try source.addTemplate("Gruss", abbreviation: ";gr")
        try target.addTemplate("Vorhanden", abbreviation: ";dpx")

        let report = try target.importing(source.document())

        #expect(report.abbreviationsNotImported == 1)

        #expect(try target.snippets.count() == 1)
        #expect(try target.templates.list().count == 2)
        #expect(try target.abbreviations() == [";dpx", ";gr"])
    }

    @Test func anElementKeepsTheAbbreviationItAlreadyHas() throws {
        let source = try Fixture()
        let target = try Fixture()
        defer {
            source.temp.remove()
            target.temp.remove()
        }
        try source.addSnippet("ls -la /a/", abbreviation: ";new")
        try target.addSnippet("ls -la /b/", abbreviation: ";old")

        try target.importing(source.document())

        #expect(try target.abbreviations() == [";old"])
    }

    /// A file snippet with a stored variant and a new one: the new variant becomes a snippet of its
    /// own, which takes the abbreviation unless it collides with the stored snippet's.
    @Test(arguments: [(";new", 0, [";old", ";new"]), (";old", 1, [";old"])])
    func theNewSnippetOfAPartlyStoredOneTakesTheAbbreviation(
        imported: String, notImported: Int, stored expected: [String]
    ) throws {
        let source = try Fixture()
        let target = try Fixture()
        defer {
            source.temp.remove()
            target.temp.remove()
        }
        try source.addSnippet("docker ps")
        try target.addSnippet("ls -la", abbreviation: ";old")
        var document = try source.document()
        var stored = try #require(try target.document().snippets.first?.variants.first)
        stored.createdAt = Date()
        document.snippets[0].variants.append(stored)
        document.snippets[0].abbreviation = imported

        let report = try target.importing(document)

        #expect(report.snippets == 1)
        #expect(report.abbreviationsNotImported == notImported)
        #expect(try Set(target.abbreviations()) == Set(expected))
    }

    @Test func anInvalidAbbreviationInAnEditedFileIsDropped() throws {
        let source = try Fixture()
        let target = try Fixture()
        defer {
            source.temp.remove()
            target.temp.remove()
        }
        try source.addTemplate("Gruss")
        var document = try source.document()
        document.templates[0].abbreviation = "has space"

        let report = try target.importing(document)

        #expect(report.abbreviationsNotImported == 1)

        #expect(try target.templates.list().count == 1)
        #expect(try target.abbreviations().isEmpty)
    }

    @Test func anAbbreviationThatLooksLikeASecretIsNeitherExportedNorImported() throws {
        let source = try Fixture()
        let target = try Fixture()
        defer {
            source.temp.remove()
            target.temp.remove()
        }
        // The documented AWS example key, built from parts so no secret scanner trips on it.
        let secret = "AKIA" + "IOSFODNN7EXAMPLE"
        try source.addTemplate("Gruss", abbreviation: secret)

        #expect(try source.document().templates.first?.abbreviation == nil)

        var document = try source.document()
        document.templates[0].abbreviation = secret
        let report = try target.importing(document)

        #expect(report.abbreviationsNotImported == 1)
        #expect(try target.abbreviations().isEmpty)
    }

    @Test func theCSVExportIsUnchanged() throws {
        let fixture = try Fixture()
        defer { fixture.temp.remove() }
        try fixture.addSnippet("docker ps", abbreviation: ";zz9")
        try fixture.addTemplate("Gruss", abbreviation: ";yy8")

        let result = try DataExporter(database: fixture.database).export(
            .csv, to: fixture.temp.directory)

        for file in try FileManager.default.contentsOfDirectory(atPath: result.url.path) {
            let text = try String(
                contentsOf: result.url.appendingPathComponent(file), encoding: .utf8)
            #expect(!text.contains(";zz9"))
            #expect(!text.contains(";yy8"))
        }
    }
}
