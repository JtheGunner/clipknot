import Foundation
import Testing

@testable import ClipKnotCore
@testable import ClipKnotUI

/// The warning before an export writes notes, templates or pasteboards that hold a secret.
@MainActor
@Suite struct ExportSecretsPromptTests {
    // Built at runtime so no secret-shaped literal sits in the source.
    private let secret = "gh" + "p_" + "aB3dE5fG7hJ9kL1mN2pQ4rS6tU8vW0xYzAB"

    @MainActor private final class Fixture {
        let directory: URL
        let output: URL
        let database: Database
        let model: DataTransferModel
        var exported: [URL] = []

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("ExportSecretsPromptTests-\(UUID().uuidString)")
            output = directory.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            database = try Database(
                path: directory.appendingPathComponent("db").path,
                key: Data(repeating: 7, count: 32))
            try Schema.migrator.migrate(database)
            model = DataTransferModel(
                database: database, retention: ClipboardRetention(period: .forever))
            model.onExported = { [weak self] in self?.exported.append($0) }
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        func addTemplate(_ body: String) throws {
            _ = try TemplateStore(database: database).add(name: "T", body: body)
        }

        func export(_ variant: ExportVariant) async {
            model.export(variant, to: output)
            await model.currentTask?.value
        }

        var files: [String] {
            get throws { try FileManager.default.contentsOfDirectory(atPath: output.path) }
        }
    }

    @Test func thePromptNamesTheNumbersAndTheConsequence() {
        let prompt = ExportSecretsPrompt(notes: 2, templates: 1, pasteboards: 3)
        #expect(prompt.title == "Export secrets as plain text?")
        #expect(prompt.message.contains("notes (2), templates (1) and pasteboards (3)"))
        #expect(prompt.message.contains("Anyone who can open the export can read them."))
    }

    @Test func anExportWithoutSecretsDoesNotAsk() async throws {
        let fixture = try Fixture()
        try fixture.addTemplate("Hello")
        await fixture.export(.json)
        #expect(fixture.model.exportPrompt == nil)
        #expect(!fixture.model.isWorking)
        #expect(fixture.exported.count == 1)
    }

    @Test(arguments: ExportVariant.allCases)
    func aSecretAsksBeforeAnythingIsWritten(_ variant: ExportVariant) async throws {
        let fixture = try Fixture()
        try fixture.addTemplate(secret)
        await fixture.export(variant)
        #expect(
            fixture.model.exportPrompt
                == ExportSecretsPrompt(notes: 0, templates: 1, pasteboards: 0))
        #expect(fixture.model.isWorking)
        #expect(fixture.model.note == "The export is waiting for your confirmation.")
        #expect(try fixture.files.isEmpty)
        #expect(fixture.exported.isEmpty)
    }

    @Test func aSecretInTheNameOfAPasteboardAsksToo() async throws {
        let fixture = try Fixture()
        _ = try PasteboardStore(database: fixture.database).create(name: secret)
        await fixture.export(.json)
        #expect(
            fixture.model.exportPrompt
                == ExportSecretsPrompt(notes: 0, templates: 0, pasteboards: 1))
        #expect(try fixture.files.isEmpty)
    }

    @Test func cancellingWritesNothingAndFreesTheModel() async throws {
        let fixture = try Fixture()
        try fixture.addTemplate(secret)
        await fixture.export(.backup)
        fixture.model.cancelSecretsExport()
        #expect(fixture.model.exportPrompt == nil)
        #expect(!fixture.model.isWorking)
        #expect(fixture.model.note == "Export cancelled. Nothing was exported.")
        fixture.model.confirmSecretsExport()
        await fixture.model.currentTask?.value
        #expect(!fixture.model.isWorking)
        #expect(try fixture.files.isEmpty)
    }

    @Test func confirmingWritesTheCheckedState() async throws {
        let fixture = try Fixture()
        try fixture.addTemplate(secret)
        await fixture.export(.json)
        try fixture.addTemplate("added while the dialog was open")
        fixture.model.confirmSecretsExport()
        #expect(fixture.model.exportPrompt == nil)
        #expect(fixture.model.isWorking)
        await fixture.model.currentTask?.value
        #expect(!fixture.model.isWorking)
        #expect(!fixture.model.noteIsError)
        let url = try #require(fixture.exported.first)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains(secret))
        #expect(!text.contains("added while the dialog was open"))
    }

    @Test func aFailedCheckWritesNothing() async throws {
        let fixture = try Fixture()
        try fixture.database.write { try $0.execute("DROP TABLE templates") }
        await fixture.export(.json)
        #expect(fixture.model.exportPrompt == nil)
        #expect(!fixture.model.isWorking)
        #expect(fixture.model.noteIsError)
        #expect(try fixture.files.isEmpty)
    }
}
