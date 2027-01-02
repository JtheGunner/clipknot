import ClipKnotCore
import Foundation
import Observation
import os

/// The state of the export of all data and of the import of a backup. Both run off the main
/// thread: a large clipboard would freeze the window.
@MainActor @Observable
public final class DataTransferModel {
    nonisolated static let logger = Logger(subsystem: "li.wuermli.clipknot", category: "transfer")

    private let exporter: DataExporter
    private let importer: BackupImporter
    private let retention: ClipboardRetention
    /// The backup read for an import that waits for the user.
    private var pendingDocument: ExportDocument?
    /// The export that waits for the user, with its target folder.
    private var pendingExport: (prepared: PreparedExport, directory: URL)?
    /// The running export or backup import; tests wait for it.
    var currentTask: Task<Void, Never>?

    /// True while a run is under way, also while an export or import waits for the user.
    public private(set) var isWorking = false
    /// Set while a backup import waits for `confirmExpiringImport()`.
    public private(set) var retentionPrompt: ImportRetentionPrompt?
    /// Set while an export waits for `confirmSecretsExport()`.
    public private(set) var exportPrompt: ExportSecretsPrompt?
    /// What the last run did, or why it failed; empty before the first run.
    public private(set) var note = ""
    /// How `note` is shown.
    private(set) var noteTone = AreaTone.info
    public var noteIsError: Bool { noteTone == .failure }
    /// Called with the written file or folder after a successful export.
    public var onExported: (URL) -> Void = { _ in }

    /// - Parameter isException: whether the user declared a text "not a secret"; such a text is
    ///   exported and imported although the detector flags it.
    public init(
        database: Database, retention: ClipboardRetention,
        isException: @escaping @Sendable (String) -> Bool = { _ in false }
    ) {
        exporter = DataExporter(database: database, isException: isException)
        importer = BackupImporter(database: database, isException: isException)
        self.retention = retention
    }

    /// Exports all data in `variant` into `directory`. If notes, templates or pasteboards hold a
    /// secret, nothing is written until `confirmSecretsExport()`.
    public func export(_ variant: ExportVariant, to directory: URL) {
        guard !isWorking else { return }
        begin(String(localized: "Exporting …"))
        let exporter = exporter
        currentTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try exporter.prepare(variant) }
            }.value
            switch result {
            case .success(let prepared): await self?.checkSecrets(of: prepared, for: directory)
            case .failure(let error): self?.finishExport(.failure(error))
            }
        }
    }

    public func confirmSecretsExport() {
        guard let pending = pendingExport else { return }
        exportPrompt = nil
        pendingExport = nil
        begin(String(localized: "Exporting …"))
        currentTask = Task { [weak self] in
            await self?.write(pending.prepared, to: pending.directory)
        }
    }

    /// Drops the prepared export without writing it.
    public func cancelSecretsExport() {
        guard pendingExport != nil else { return }
        exportPrompt = nil
        pendingExport = nil
        isWorking = false
        note = String(localized: "Export cancelled. Nothing was exported.")
    }

    private func checkSecrets(of prepared: PreparedExport, for directory: URL) async {
        guard prepared.containsSecrets else { return await write(prepared, to: directory) }
        pendingExport = (prepared, directory)
        exportPrompt = ExportSecretsPrompt(
            notes: prepared.notesWithSecrets, templates: prepared.templatesWithSecrets,
            pasteboards: prepared.pasteboardsWithSecrets)
        note = String(localized: "The export is waiting for your confirmation.")
    }

    private func write(_ prepared: PreparedExport, to directory: URL) async {
        let exporter = exporter
        let result = await Task.detached(priority: .userInitiated) {
            Result { try exporter.write(prepared, to: directory) }
        }.value
        finishExport(result)
    }

    /// Imports a backup file, merging it into the stored data. With a retention period, entries
    /// older than it are counted once the file is read; if there are any, nothing is written
    /// until `confirmExpiringImport()`.
    public func importBackup(_ url: URL) {
        guard !isWorking else { return }
        begin(String(localized: "Importing …"))
        currentTask = Task { [weak self] in
            let read = await Task.detached(priority: .userInitiated) {
                Result { try BackupImporter.read(url) }
            }.value
            switch read {
            case .success(let document): await self?.checkRetention(of: document)
            case .failure(let error): self?.finishImport(.failure(error))
            }
        }
    }

    public func confirmExpiringImport() {
        guard retentionPrompt != nil, let document = pendingDocument else { return }
        retentionPrompt = nil
        pendingDocument = nil
        begin(String(localized: "Importing …"))
        currentTask = Task { [weak self] in await self?.write(document) }
    }

    /// Drops the read backup without importing it.
    public func cancelExpiringImport() {
        guard retentionPrompt != nil else { return }
        retentionPrompt = nil
        pendingDocument = nil
        isWorking = false
        note = String(localized: "Import cancelled. Nothing was imported.")
    }

    private func checkRetention(of document: ExportDocument) async {
        let period = retention.period
        guard let days = period.days else { return await write(document) }
        let importer = importer
        let now = Date()
        let result = await Task.detached(priority: .userInitiated) {
            Result { try importer.expiringCount(of: document, olderThanDays: days, now: now) }
        }.value
        switch result {
        case .success(0):
            await write(document)
        case .success(let affected):
            pendingDocument = document
            retentionPrompt = ImportRetentionPrompt(period: period, affected: affected)
            note = String(localized: "The import is waiting for your confirmation.")
        case .failure(let error):
            Self.logger.error(
                "Counting expiring entries failed: \(String(describing: error), privacy: .public)")
            isWorking = false
            note = ImportRetentionPrompt.countFailedMessage
            noteTone = .failure
        }
    }

    private func write(_ document: ExportDocument) async {
        let importer = importer
        let result = await Task.detached(priority: .userInitiated) {
            Result { try importer.run(document) }
        }.value
        finishImport(result)
    }

    func finishExport(_ result: Result<ExportResult, Error>) {
        isWorking = false
        switch result {
        case .success(let exported):
            let entries = String(localized: "\(exported.entryCount) entries")
            let withheld =
                exported.withheldSecrets > 0
                ? String(localized: ", \(exported.withheldSecrets) secrets not exported") : ""
            note = String(
                localized:
                    "Exported to “\(exported.url.lastPathComponent)” (\(entries)\(withheld)).")
            if exported.exceedsImportLimit {
                note += String(
                    localized:
                        " Warning: the file is too large, this version of ClipKnot cannot import it again."
                )
            }
            noteTone = exported.exceedsImportLimit ? .warning : .info
            onExported(exported.url)
        case .failure(let error):
            Self.logger.error("Export failed: \(String(describing: error), privacy: .public)")
            note = String(localized: "Export failed: \(error.localizedDescription)")
            noteTone = .failure
        }
    }

    func finishImport(_ result: Result<BackupImportReport, Error>) {
        isWorking = false
        switch result {
        case .success(let report):
            note = Self.summary(of: report)
            noteTone = report.snippetsWithUnclearRemainders > 0 ? .warning : .info
        case .failure(let error):
            Self.logger.error(
                "Backup import failed: \(String(describing: error), privacy: .public)")
            note = Self.message(for: error)
            noteTone = .failure
        }
    }

    static func summary(of report: BackupImportReport) -> String {
        guard report.total > 0 else {
            return String(localized: "Nothing imported: everything in the backup already exists.")
        }
        let parts = [
            (report.clipboardEntries, String(localized: "Clipboard")),
            (report.snippets, "Snippets"),
            (report.notes, String(localized: "Notes")), (report.pasteboards, "Pasteboards"),
            (report.templates, "Templates"),
        ]
        .filter { $0.0 > 0 }
        .map { "\($0.0) \($0.1)" }
        var sentences = [
            String(localized: "Imported: ") + parts.joined(separator: ", ") + "."
        ]
        if report.abbreviationsNotImported > 0 {
            sentences.append(
                String(
                    localized:
                        "Abbreviations not imported (already taken or not allowed): \(report.abbreviationsNotImported)."
                ))
        }
        if report.snippetsWithUnclearRemainders > 0 {
            sentences.append(
                String(
                    localized:
                        "Snippets with possible password remnants: \(report.snippetsWithUnclearRemainders). They were imported unchanged; check them under Settings > Snippets with “Clean up password remnants …”."
                ))
        }
        return sentences.joined(separator: " ")
    }

    static func message(for error: Error) -> String {
        switch error as? BackupImportError {
        case .notABackup:
            String(
                localized:
                    "This is not a ClipKnot backup. Only the “Backup” variant can be imported.")
        case .newerVersion:
            String(localized: "The backup comes from a newer version of ClipKnot.")
        case .tooLarge:
            String(localized: "The backup is too large.")
        case nil:
            String(localized: "Import failed: \(error.localizedDescription)")
        }
    }

    private func begin(_ message: String) {
        isWorking = true
        note = message
        noteTone = .info
    }
}
