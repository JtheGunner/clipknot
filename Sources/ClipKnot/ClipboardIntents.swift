import AppIntents
import ClipKnotCore
import ClipKnotWire

// The actions of the Shortcuts app. They only translate parameters and results; `ScriptActions`
// holds the rules. `scripts/bundle-app.sh` extracts their metadata from this module and checks
// the bundle for each of these type names.

/// A search hit, passed to the next action of a shortcut.
struct ClipboardEntryEntity: TransientAppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        "Clipboard entry"
    }

    @Property(title: "ID") var entryID: Int
    @Property(title: "Kind") var kind: String
    @Property(title: "Copied on") var copiedAt: Date
    @Property(title: "Preview") var preview: String

    init() {}

    init(_ entry: ScriptEntry) {
        entryID = Int(entry.id)
        kind = entry.kind
        copiedAt = entry.copiedAt
        preview = entry.preview
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(preview)", subtitle: "\(kind) · \(entryID)")
    }
}

extension ScriptActionError: CustomLocalizedStringResourceConvertible {
    public var localizedStringResource: LocalizedStringResource { "\(message)" }
}

struct SearchEntriesIntent: AppIntent {
    static let title: LocalizedStringResource = "Search the clipboard"
    static let description = IntentDescription(
        "Searches the clipboard history of ClipKnot.")
    static let openAppWhenRun = false

    @Parameter(title: "Search text")
    var query: String

    @Parameter(title: "Maximum count", default: 20, inclusiveRange: (1, 100))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Search the clipboard for \(\.$query)") {
            \.$limit
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[ClipboardEntryEntity]> {
        let entries = try await ScriptActions.shared.search(query, limit: limit)
        return .result(value: entries.map(ClipboardEntryEntity.init))
    }
}

struct ReadEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "Read entry"
    static let description = IntentDescription(
        "Returns the text of an entry in the clipboard history.")
    static let openAppWhenRun = false

    @Parameter(title: "ID")
    var entryID: Int

    @Parameter(title: "Filter")
    var filter: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Read entry \(\.$entryID)") {
            \.$filter
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let text = try await ScriptActions.shared.text(id: Int64(entryID), filter: filter)
        return .result(value: text)
    }
}

struct AddTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Add entry"
    static let description = IntentDescription(
        "Stores a text in the clipboard history and returns its ID.")
    static let openAppWhenRun = false

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to ClipKnot")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        let id = try await ScriptActions.shared.add(text)
        return .result(value: Int(id))
    }
}

struct CopyEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "Copy entry"
    static let description = IntentDescription(
        "Puts the text of an entry on the clipboard.")
    static let openAppWhenRun = false

    @Parameter(title: "ID")
    var entryID: Int

    @Parameter(title: "Filter")
    var filter: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Copy entry \(\.$entryID)") {
            \.$filter
        }
    }

    func perform() async throws -> some IntentResult {
        try await ScriptActions.shared.copy(id: Int64(entryID), filter: filter)
        return .result()
    }
}
