import Foundation
import Testing

@testable import ClipKnotCore
@testable import ClipKnotUI

@MainActor
@Suite struct DataTransferModelTests {
    private func finishedExport(exceedsImportLimit: Bool) throws -> DataTransferModel {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DataTransferModelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try Database(
            path: directory.appendingPathComponent("db").path, key: Data(repeating: 7, count: 32))
        let model = DataTransferModel(
            database: database, retention: ClipboardRetention(period: .forever))
        model.finishExport(
            .success(
                ExportResult(
                    url: directory.appendingPathComponent("a.clipknot-backup"), entryCount: 2,
                    withheldSecrets: 0, exceedsImportLimit: exceedsImportLimit)))
        return model
    }

    @Test func anExportThatCannotBeImportedAgainWarns() throws {
        let model = try finishedExport(exceedsImportLimit: true)
        #expect(model.noteTone == .warning)
        #expect(!model.noteIsError)
        #expect(
            model.note
                == "Exported to “a.clipknot-backup” (2 entries). Warning: the file is too "
                + "large, this version of ClipKnot cannot import it again.")
    }

    @Test func anExportWithinTheLimitDoesNotWarn() throws {
        let model = try finishedExport(exceedsImportLimit: false)
        #expect(model.noteTone == .info)
        #expect(model.note == "Exported to “a.clipknot-backup” (2 entries).")
    }

    @Test func theSummaryNamesWhatWasImported() {
        var report = BackupImportReport()
        report.clipboardEntries = 3
        report.notes = 1
        #expect(DataTransferModel.summary(of: report) == "Imported: 3 Clipboard, 1 Notes.")
    }

    @Test func theSummaryNamesTheAbbreviationsNotTakenOver() {
        var report = BackupImportReport()
        report.snippets = 2
        report.abbreviationsNotImported = 1
        #expect(
            DataTransferModel.summary(of: report)
                == "Imported: 2 Snippets. Abbreviations not imported (already taken or not allowed): 1."
        )
    }

    @Test func anImportWithUnclearPlacesWarnsAndPointsToTheCleaning() throws {
        let model = try finishedExport(exceedsImportLimit: false)
        var report = BackupImportReport()
        report.snippets = 3
        report.snippetsWithUnclearRemainders = 2

        model.finishImport(.success(report))

        #expect(model.noteTone == .warning)
        #expect(!model.noteIsError)
        #expect(
            model.note
                == "Imported: 3 Snippets. Snippets with possible password remnants: 2. They were "
                + "imported unchanged; check them under Settings > Snippets with “Clean up "
                + "password remnants …”.")
        report.snippetsWithUnclearRemainders = 0
        model.finishImport(.success(report))
        #expect(model.noteTone == .info)
        #expect(model.note == "Imported: 3 Snippets.")
    }

    @Test func anImportOfKnownDataSaysSo() {
        #expect(
            DataTransferModel.summary(of: BackupImportReport()).hasPrefix("Nothing imported"))
    }

    @Test func eachImportErrorHasItsOwnMessage() {
        let notABackup = DataTransferModel.message(for: BackupImportError.notABackup)
        let newer = DataTransferModel.message(for: BackupImportError.newerVersion(9))
        #expect(notABackup.contains("not a ClipKnot backup"))
        #expect(newer.contains("newer version"))
        #expect(notABackup != newer)
    }
}
