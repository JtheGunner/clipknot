import ClipKnotCore
import Foundation
import Observation
import os

/// Stops a running preview or import from another thread.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

/// The state of the import area: choose a text file, check how it is cut and what would happen
/// (preview), then import in the background with progress. The same area lists the imported
/// files and removes one, with an undo.
@MainActor @Observable
public final class ImportModel {
    nonisolated static let logger = Logger(subsystem: "li.wuermli.clipknot", category: "import")

    public enum Phase: Equatable, Sendable {
        /// No file chosen.
        case idle
        /// The file is being read.
        case reading
        /// The preview is computed or shown; `canImport` says whether there is something to import.
        case ready
        /// The entries the retention would delete are counted, or the user is asked about them.
        case confirming
        case importing
        /// The import ended, completed or cancelled, or failed.
        case finished
    }

    public static let modes: [(mode: SplitMode, title: String)] = [
        (.automatic, String(localized: "Automatic")),
        (.separatorLines, String(localized: "Separator lines (---, ===)")),
        (.blankLines, String(localized: "Blank lines")),
        (.everyLine, String(localized: "Every line")),
    ]

    private let importer: TextImporter
    private let remover: ImportRemover
    private let retention: ClipboardRetention

    public private(set) var phase = Phase.idle
    /// Set while an import waits for `confirmExpiringImport()`.
    public private(set) var retentionPrompt: ImportRetentionPrompt?
    /// Why the last start did not import; empty otherwise.
    public private(set) var retentionError = ""
    public private(set) var fileName = ""
    public private(set) var mode = SplitMode.automatic
    public private(set) var summary = ""
    public private(set) var sample = ""
    public private(set) var progress = 0.0
    public private(set) var canImport = false

    public private(set) var imports: [ImportedSource] = []
    public private(set) var importsNote = ""
    public private(set) var lastRemoved: [Int64] = []

    private var text = ""
    private var fileDate = Date()
    private var previewGeneration = 0
    /// Tells a read or count that finished late whether the file is still the one chosen.
    private var loadGeneration = 0
    /// Stops the running preview or retention count.
    private var previewCancel: CancelFlag?
    private var importCancel: CancelFlag?
    /// The running read, preview, count or import; tests wait for it.
    var currentTask: Task<Void, Never>?

    public init(importer: TextImporter, remover: ImportRemover, retention: ClipboardRetention) {
        self.importer = importer
        self.remover = remover
        self.retention = retention
    }

    public var isImporting: Bool { phase == .importing }

    // MARK: - Choosing a file

    /// Reads the file off the main thread, then shows the preview.
    public func load(_ url: URL) {
        guard phase != .importing, phase != .reading else { return }
        previewCancel?.cancel()
        fileName = url.lastPathComponent
        fileDate =
            (try? url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? Date()
        mode = .automatic
        progress = 0
        canImport = false
        summary = String(localized: "Reading the file …")
        sample = ""
        text = ""
        retentionPrompt = nil
        retentionError = ""
        phase = .reading
        loadGeneration += 1
        let generation = loadGeneration
        currentTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                return Result { try TextImporter.read(url) }
            }.value
            self?.didRead(result, generation: generation)
        }
    }

    private func didRead(_ result: Result<String, Error>, generation: Int) {
        // The area was left or another file chosen while this one was read; drop the text.
        guard generation == loadGeneration, phase == .reading else { return }
        switch result {
        case .success(let loaded):
            text = loaded
            phase = .ready
            refreshPreview()
        case .failure(let error):
            Self.logger.error("Reading failed: \(String(describing: error), privacy: .public)")
            summary = String(
                localized: "The file could not be read: not a text file or larger than 200 MB.")
            phase = .finished
        }
    }

    /// The text can hold years of private notes; it is not kept longer than needed.
    private func forgetText() {
        text = ""
        previewCancel?.cancel()
    }

    /// Leaves the chosen file: forgets its text and returns to the start. A running import goes on.
    public func reset() {
        guard phase != .importing else { return }
        forgetText()
        previewGeneration += 1
        loadGeneration += 1
        phase = .idle
        fileName = ""
        summary = ""
        sample = ""
        progress = 0
        canImport = false
        retentionPrompt = nil
        retentionError = ""
    }

    // MARK: - Preview

    public func setMode(_ newMode: SplitMode) {
        guard phase == .ready, newMode != mode else { return }
        mode = newMode
        retentionError = ""
        refreshPreview()
    }

    private func refreshPreview() {
        previewGeneration += 1
        let generation = previewGeneration
        let importer = importer
        let text = text
        let mode = mode
        canImport = false
        summary = String(localized: "Calculating the preview …")
        sample = ""
        previewCancel?.cancel()
        let cancel = CancelFlag()
        previewCancel = cancel
        currentTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try importer.preview(
                        text: text, mode: mode, isCancelled: { cancel.isCancelled })
                }
            }.value
            self?.showPreview(result, generation: generation)
        }
    }

    private func showPreview(_ result: Result<ImportPreview, Error>, generation: Int) {
        // A newer preview was asked for while this one was computed.
        guard generation == previewGeneration, phase == .ready else { return }
        if case .failure(let error) = result, error is CancellationError { return }
        switch result {
        case .success(let preview):
            let importable = Self.importableCount(of: preview)
            summary = Self.previewLines(preview).joined(separator: "\n")
            sample = preview.samples.joined(separator: "\n──────\n")
            canImport = importable + preview.secretCount > 0
        case .failure(let error):
            Self.logger.error("Preview failed: \(String(describing: error), privacy: .public)")
            summary = String(localized: "The preview failed.")
        }
    }

    static func importableCount(of preview: ImportPreview) -> Int {
        max(
            preview.entryCount - preview.secretCount - preview.alreadyStoredCount
                - preview.tooShortCount - preview.tooLongCount, 0)
    }

    static func previewLines(_ preview: ImportPreview) -> [String] {
        var lines = [
            String(
                localized:
                    "\(preview.entryCount) entries recognised, of which new: \(importableCount(of: preview))"
            )
        ]
        lines.append(
            preview.headingCount > 0
                ? String(
                    localized:
                        "\(preview.headingCount) date headings recognised: entries get the respective date"
                )
                : String(localized: "No date headings: every block becomes its own session"))
        if preview.alreadyStoredCount > 0 {
            lines.append(
                String(localized: "\(preview.alreadyStoredCount) already present (skipped)"))
        }
        if preview.secretCount > 0 {
            lines.append(
                String(localized: "\(preview.secretCount) possible secrets: secured, not imported"))
        }
        if preview.warnsAboutSecretBlocks {
            let percent = Int((preview.secretShare * 100).rounded())
            lines.append(
                String(
                    localized:
                        "⚠︎ The \(preview.secretCount) secret entries make up \(percent) % of the text and are dropped entirely. A different split mode (for example blank lines) cuts smaller blocks."
                )
            )
        }
        let skipped = preview.tooShortCount + preview.tooLongCount
        if skipped > 0 {
            lines.append(String(localized: "\(skipped) too short or too long (skipped)"))
        }
        return lines
    }

    // MARK: - Importing

    /// Imports the previewed file. With a retention period, entries older than it are counted
    /// first; if there are any, nothing is written until `confirmExpiringImport()`.
    public func startImport() {
        guard phase == .ready, canImport else { return }
        previewCancel?.cancel()
        retentionError = ""
        let period = retention.period
        guard let days = period.days else { return runImport() }
        phase = .confirming
        let cancel = CancelFlag()
        previewCancel = cancel
        let generation = loadGeneration
        let importer = importer
        let text = text
        let mode = mode
        let date = fileDate
        let now = Date()
        currentTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try importer.expiringCount(
                        text: text, mode: mode, endingAt: date, olderThanDays: days, now: now,
                        isCancelled: { cancel.isCancelled })
                }
            }.value
            self?.didCount(result, period: period, generation: generation)
        }
    }

    public func confirmExpiringImport() {
        guard retentionPrompt != nil, phase == .confirming else { return }
        retentionPrompt = nil
        runImport()
    }

    /// Goes back to the preview without importing.
    public func cancelExpiringImport() {
        guard retentionPrompt != nil else { return }
        retentionPrompt = nil
        phase = .ready
    }

    private func didCount(_ result: Result<Int, Error>, period: RetentionPeriod, generation: Int) {
        // The area was left or another file chosen while this one was counted.
        guard generation == loadGeneration, phase == .confirming else { return }
        switch result {
        case .success(0):
            runImport()
        case .success(let affected):
            retentionPrompt = ImportRetentionPrompt(period: period, affected: affected)
        case .failure(let error):
            Self.logger.error(
                "Counting expiring entries failed: \(String(describing: error), privacy: .public)")
            retentionError = ImportRetentionPrompt.countFailedMessage
            phase = .ready
        }
    }

    private func runImport() {
        phase = .importing
        canImport = false
        summary = String(localized: "Importing …")
        progress = 0
        let flag = CancelFlag()
        importCancel = flag
        let importer = importer
        let text = text
        let mode = mode
        let source = fileName
        let date = fileDate
        let report: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in self?.update(done, of: total) }
        }
        currentTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                Result {
                    try importer.run(
                        text: text, mode: mode, source: source, endingAt: date,
                        progress: report, isCancelled: { flag.isCancelled })
                }
            }.value
            self?.finish(result)
        }
    }

    /// Stops a running import after the entry it is on; what was imported stays.
    public func cancelImport() {
        importCancel?.cancel()
    }

    private func update(_ done: Int, of total: Int) {
        guard phase == .importing else { return }
        progress = total > 0 ? Double(done) / Double(total) : 1
        summary = String(localized: "Importing … \(done) of \(total)")
    }

    private func finish(_ result: Result<ImportReport, Error>) {
        importCancel = nil
        forgetText()
        phase = .finished
        switch result {
        case .success(let report):
            progress = 1
            summary = Self.reportLines(report).joined(separator: "\n")
            sample = ""
        case .failure(let error):
            Self.logger.error("Import failed: \(String(describing: error), privacy: .public)")
            summary = String(
                localized: "The import failed. Entries that were already imported are kept.")
        }
        reloadImports()
    }

    static func reportLines(_ report: ImportReport) -> [String] {
        var lines = [
            report.wasCancelled ? String(localized: "Cancelled.") : String(localized: "Done."),
            String(localized: "\(report.imported) imported, \(report.duplicates) already present"),
        ]
        if report.secrets > 0 {
            lines.append(String(localized: "\(report.secrets) secrets secured, not imported"))
        }
        if report.secretsFailed > 0 {
            lines.append(
                String(
                    localized:
                        "⚠︎ \(report.secretsFailed) secrets could not be secured and were discarded")
            )
        }
        if report.skipped > 0 { lines.append(String(localized: "\(report.skipped) skipped")) }
        return lines
    }

    // MARK: - Removing an import

    /// Lists the imported files.
    public func reloadImports() {
        do {
            imports = try remover.imports()
        } catch {
            Self.logger.error(
                "Listing imports failed: \(String(describing: error), privacy: .public)")
            imports = []
            importsNote = String(localized: "The imports could not be loaded.")
        }
    }

    /// Deletes the entries that came only from this import; entries that existed before stay.
    /// They can be restored with `undoRemoval()` until the next removal.
    public func remove(_ item: ImportedSource) {
        do {
            let removed = try remover.remove(source: item.source)
            lastRemoved = removed
            importsNote = String(localized: "\(removed.count) entries deleted")
        } catch {
            Self.logger.error(
                "Removing an import failed: \(String(describing: error), privacy: .public)")
            lastRemoved = []
            importsNote = String(localized: "The import could not be deleted.")
        }
        reloadImports()
    }

    public func undoRemoval() {
        let ids = lastRemoved
        guard !ids.isEmpty else { return }
        do {
            try remover.restore(ids)
            importsNote = String(localized: "\(ids.count) entries restored")
            lastRemoved = []
        } catch {
            Self.logger.error(
                "Restoring an import failed: \(String(describing: error), privacy: .public)")
            importsNote = String(localized: "The entries could not be restored.")
        }
        reloadImports()
    }

    /// "3 entries" or "1 entry".
    public static func entryCountText(_ count: Int) -> String {
        String(localized: "\(count) entries")
    }
}
