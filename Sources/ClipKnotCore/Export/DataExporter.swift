import AppKit
import Foundation

/// The ways to export all data.
public enum ExportVariant: String, CaseIterable, Sendable {
    /// One file ClipKnot can import again: all data including images and formatted notes.
    case backup
    /// One readable JSON file without binary data.
    case json
    /// One CSV file per module, in a folder.
    case csv

    public var title: String {
        switch self {
        case .backup: String(localized: "Backup (can be imported again)")
        case .json: "JSON"
        case .csv: "CSV"
        }
    }

    /// What the variant is good for, shown next to its button.
    public var detail: String {
        switch self {
        case .backup:
            String(
                localized: """
                    Clipboard, snippets, notes, pasteboards and templates in one file, with \
                    images and formatted notes. The formatting (RTF, HTML) of copied text is \
                    not included.
                    """)
        case .json:
            String(localized: "Readable, for other programs. Without images, cannot be imported.")
        case .csv: String(localized: "One table per area, for Excel or Numbers. Without images.")
        }
    }
}

/// What an export wrote.
public struct ExportResult: Sendable, Equatable {
    /// The file, or the folder for CSV.
    public let url: URL
    public let entryCount: Int
    /// Entries left out because they hold or stand for a secret.
    public let withheldSecrets: Int
    /// The backup was written but is larger than what `BackupImporter` reads.
    public let exceedsImportLimit: Bool
}

/// What an export will write, read and checked but not written yet.
public struct PreparedExport: Sendable {
    let variant: ExportVariant
    let document: ExportDocument
    /// Notes, templates and pasteboards the detector flags. They are part of the export, so the
    /// user is asked before it is written.
    public let notesWithSecrets: Int
    public let templatesWithSecrets: Int
    /// Pasteboards with a secret in their name or in the shortcut of an entry.
    public let pasteboardsWithSecrets: Int

    public var containsSecrets: Bool {
        notesWithSecrets + templatesWithSecrets + pasteboardsWithSecrets > 0
    }
}

/// Reads everything the user stored and writes it as a backup, JSON or CSV. Of the clipboard and
/// the snippets no secret leaves the app: parked secrets, entries of the secret kind and any copied
/// text or source the detector flags are left out and only counted. Notes, templates
/// and the names and shortcuts of pasteboards are written by the user and exported as they are,
/// secrets included, so that a restored backup is complete; `prepare` counts those with a secret
/// for a warning. Deleted entries are not exported.
public struct DataExporter: Sendable {
    private let database: Database
    private let detector: SecretDetector
    private let isException: @Sendable (String) -> Bool
    private let maximumBackupBytes: Int

    /// - Parameters:
    ///   - isException: whether the user declared a text "not a secret"; the detector's verdict
    ///     does not hold back such a text.
    ///   - maximumBackupBytes: the size above which a backup is reported as not importable.
    public init(
        database: Database, detector: SecretDetector = SecretDetector(),
        isException: @escaping @Sendable (String) -> Bool = { _ in false },
        maximumBackupBytes: Int = BackupImporter.maximumFileBytes
    ) {
        self.database = database
        self.detector = detector
        self.isException = isException
        self.maximumBackupBytes = maximumBackupBytes
    }

    /// Collects the data. `includesBinary` adds images and formatted notes (the backup).
    public func document(includesBinary: Bool, now: Date = Date()) throws -> ExportDocument {
        var withheld = 0
        let clipboard = try readClipboard(includesBinary: includesBinary, withheld: &withheld)
        let allowedHashes = Set(clipboard.map(\.hash))
        return ExportDocument(
            exportedAt: now, withheldSecrets: 0,
            clipboard: clipboard,
            snippets: try readSnippets(withheld: &withheld),
            notes: try readNotes(includesBinary: includesBinary),
            pasteboards: try readPasteboards(allowedHashes: allowedHashes),
            templates: try readTemplates()
        ).withheld(withheld)
    }

    /// Prepares and writes the export without asking about secrets the user wrote.
    public func export(
        _ variant: ExportVariant, to directory: URL, now: Date = Date()
    ) throws -> ExportResult {
        try write(prepare(variant, now: now), to: directory, now: now)
    }

    /// Reads the data and counts what the user wrote that holds a secret. Writes nothing.
    public func prepare(_ variant: ExportVariant, now: Date = Date()) throws -> PreparedExport {
        let document = try document(includesBinary: variant == .backup, now: now)
        return PreparedExport(
            variant: variant, document: document,
            notesWithSecrets: document.notes.count(where: holdsSecret),
            templatesWithSecrets: document.templates.count {
                writtenTextIsFlagged($0.name) || writtenTextIsFlagged($0.body)
            },
            pasteboardsWithSecrets: document.pasteboards.count {
                // The CSV has a line per entry, so an empty pasteboard is not in it.
                (variant != .csv || !$0.entries.isEmpty) && holdsSecret($0)
            })
    }

    /// Writes the export into `directory` and returns where it went. The names carry the date. Only
    /// the user can read the files.
    public func write(
        _ prepared: PreparedExport, to directory: URL, now: Date = Date()
    ) throws -> ExportResult {
        let document = prepared.document
        let stamp = Self.fileStamp(now)
        let count =
            document.clipboard.count + document.snippets.count + document.notes.count
            + document.pasteboards.count + document.templates.count
        let target: URL
        var exceedsImportLimit = false
        switch prepared.variant {
        case .backup:
            target = directory.appendingPathComponent("clipknot-backup-\(stamp).clipknot-backup")
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            let data = try encoder.encode(document)
            try PrivateFiles.write(data, to: target)
            exceedsImportLimit = data.count > maximumBackupBytes
        case .json:
            target = directory.appendingPathComponent("clipknot-export-\(stamp).json")
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try PrivateFiles.write(encoder.encode(document), to: target)
        case .csv:
            target = directory.appendingPathComponent("clipknot-csv-\(stamp)")
            try CSVWriter.write(document, to: target)
        }
        return ExportResult(
            url: target, entryCount: count, withheldSecrets: document.withheldSecrets,
            exceedsImportLimit: exceedsImportLimit)
    }

    static func fileStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: date)
    }

    // MARK: - Reading

    /// Whether what the export writes of a note holds a secret: its text and, in the backup, the
    /// targets of its links. Formatted text that cannot be read counts, as nobody can check it.
    private func holdsSecret(_ note: ExportDocument.Note) -> Bool {
        if writtenTextIsFlagged(note.text) { return true }
        guard let rtf = note.rtf, !rtf.isEmpty else { return false }
        guard let formatted = NSAttributedString(rtf: rtf, documentAttributes: nil) else {
            return true
        }
        var found = false
        formatted.enumerateAttribute(
            .link, in: NSRange(location: 0, length: formatted.length)
        ) { target, _, stop in
            found = flagged((target as? URL)?.absoluteString ?? target as? String)
            stop.pointee = ObjCBool(found)
        }
        return found
    }

    private func holdsSecret(_ pasteboard: ExportDocument.Pasteboard) -> Bool {
        writtenTextIsFlagged(pasteboard.name)
            || pasteboard.entries.contains { $0.shortcut.map(writtenTextIsFlagged) ?? false }
    }

    /// `flagged` for a text the user wrote. It can have surrounding whitespace that the exception
    /// for the same text lacks.
    private func writtenTextIsFlagged(_ text: String) -> Bool {
        flagged(text) && !isException(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func flagged(_ texts: String?...) -> Bool {
        texts.contains { text in
            guard let text, detector.containsSecret(in: text) else { return false }
            return !isException(text)
        }
    }

    private func readClipboard(
        includesBinary: Bool, withheld: inout Int
    ) throws -> [ExportDocument.Entry] {
        struct Raw {
            let id: Int64
            var entry: ExportDocument.Entry
        }
        let parked = try database.read { connection in
            Set(
                try connection.query(
                    "SELECT content_id FROM parked_secrets WHERE content_id IS NOT NULL"
                ) { $0.int(0) })
        }
        let rows = try database.read { connection in
            try connection.query(
                """
                SELECT id, hash, text, kind, pinned, starred, image_data
                FROM contents WHERE deleted_at IS NULL ORDER BY first_seen_at, id
                """
            ) { row in
                Raw(
                    id: row.int(0),
                    entry: ExportDocument.Entry(
                        hash: row.text(1), text: row.text(2), kind: row.text(3),
                        pinned: row.int(4) != 0, starred: row.int(5) != 0, copies: [],
                        imageData: includesBinary ? row.optionalBlob(6) : nil))
            }
        }
        let copies = try database.read { connection in
            try connection.query(
                """
                SELECT content_id, copied_at, app_bundle_id, app_name, window_title, url
                FROM copy_events ORDER BY copied_at, id
                """
            ) { row in
                (
                    row.int(0),
                    ExportDocument.Copy(
                        copiedAt: Date(timeIntervalSince1970: row.double(1)),
                        appBundleID: row.optionalText(2), appName: row.optionalText(3),
                        windowTitle: row.optionalText(4), url: row.optionalText(5))
                )
            }
        }
        let copiesByContent = Dictionary(grouping: copies, by: { $0.0 })
        var result: [ExportDocument.Entry] = []
        for var raw in rows {
            let isImage = raw.entry.kind == ContentKind.image.rawValue
            let sources = copiesByContent[raw.id] ?? []
            let isSecret =
                parked.contains(raw.id) || raw.entry.kind == ContentKind.secret.rawValue
                || (!isImage && flagged(raw.entry.text))
                || sources.contains { flagged($0.1.windowTitle, $0.1.url) }
            if isSecret {
                withheld += 1
                continue
            }
            raw.entry.copies = sources.map(\.1)
            result.append(raw.entry)
        }
        return result
    }

    private func readSnippets(withheld: inout Int) throws -> [ExportDocument.Snippet] {
        let snippets = try database.read { connection in
            try connection.query(
                """
                SELECT id, language, origin, app_name, comment, created_at, topic_override
                FROM snippets ORDER BY id
                """
            ) { row in
                (
                    row.int(0),
                    ExportDocument.Snippet(
                        language: row.text(1), origin: row.text(2),
                        appName: row.optionalText(3), comment: row.optionalText(4),
                        topic: row.optionalText(6),
                        createdAt: Date(timeIntervalSince1970: row.double(5)), variants: [])
                )
            }
        }
        let variants = try database.read { connection in
            try connection.query(
                """
                SELECT snippet_id, text, origin, app_name, created_at, last_copied_at, copy_count
                FROM snippet_variants ORDER BY id
                """
            ) { row in
                (
                    row.int(0),
                    ExportDocument.Variant(
                        text: row.text(1), origin: row.text(2), appName: row.optionalText(3),
                        createdAt: Date(timeIntervalSince1970: row.double(4)),
                        lastCopiedAt: Date(timeIntervalSince1970: row.double(5)),
                        copyCount: Int(row.int(6)))
                )
            }
        }
        let byID = Dictionary(grouping: variants, by: { $0.0 })
        var result: [ExportDocument.Snippet] = []
        let abbreviations = try TextExpansionStore(database: database).abbreviations()
        for (id, var snippet) in snippets {
            let own = (byID[id] ?? []).map(\.1)
            let safe = own.filter { !flagged($0.text) }
            withheld += own.count - safe.count
            if flagged(snippet.comment) || flagged(snippet.topic) {
                withheld += 1
                continue
            }
            guard !safe.isEmpty else { continue }
            snippet.variants = safe
            snippet.abbreviation = exportable(abbreviations[.snippet(id)])
            result.append(snippet)
        }
        return result
    }

    /// A colour the user created is defined on this Mac only, and its number could mean another
    /// colour on the Mac that imports the file, so such a note is exported as yellow.
    static func exportedColor(of color: NoteColor) -> Int {
        color.isCustom ? NoteColor.yellow.rawValue : color.rawValue
    }

    private func readNotes(includesBinary: Bool) throws -> [ExportDocument.Note] {
        let notes = try NoteStore(database: database).all()
        var result: [ExportDocument.Note] = []
        for note in notes {
            let text = NSAttributedString(rtf: note.rtf, documentAttributes: nil)?.string ?? ""
            result.append(
                ExportDocument.Note(
                    text: text, color: Self.exportedColor(of: note.color), isOpen: note.isOpen,
                    x: note.frame.x, y: note.frame.y, width: note.frame.width,
                    height: note.frame.height, createdAt: note.createdAt,
                    updatedAt: note.updatedAt, rtf: includesBinary ? note.rtf : nil))
        }
        return result
    }

    private func readPasteboards(allowedHashes: Set<String>) throws -> [ExportDocument.Pasteboard] {
        let boards = try database.read { connection in
            try connection.query("SELECT id, name, created_at FROM pasteboards ORDER BY id") {
                ($0.int(0), $0.text(1), Date(timeIntervalSince1970: $0.double(2)))
            }
        }
        let items = try database.read { connection in
            try connection.query(
                """
                SELECT p.pasteboard_id, c.hash, p.shortcut, p.added_at
                FROM pasteboard_items p JOIN contents c ON c.id = p.content_id
                WHERE c.deleted_at IS NULL ORDER BY p.added_at, p.content_id
                """
            ) { row in
                (
                    row.int(0),
                    ExportDocument.PasteboardEntry(
                        hash: row.text(1), shortcut: row.optionalText(2),
                        addedAt: Date(timeIntervalSince1970: row.double(3)))
                )
            }
        }
        let byBoard = Dictionary(grouping: items, by: { $0.0 })
        return boards.map { id, name, createdAt in
            ExportDocument.Pasteboard(
                name: name, createdAt: createdAt,
                entries: (byBoard[id] ?? []).map(\.1).filter { allowedHashes.contains($0.hash) })
        }
    }

    private func readTemplates() throws -> [ExportDocument.Template] {
        let abbreviations = try TextExpansionStore(database: database).abbreviations()
        return try TemplateStore(database: database).list(limit: 100_000).map {
            ExportDocument.Template(
                name: $0.name, body: $0.body, createdAt: $0.createdAt, updatedAt: $0.updatedAt,
                abbreviation: exportable(abbreviations[.template($0.id)]))
        }
    }

    /// The abbreviation, unless it looks like a secret.
    private func exportable(_ abbreviation: String?) -> String? {
        flagged(abbreviation) ? nil : abbreviation
    }
}

extension ExportDocument {
    fileprivate func withheld(_ count: Int) -> ExportDocument {
        var copy = self
        copy.withheldSecrets = count
        return copy
    }
}
