import ClipKnotCore
import Foundation
import Observation
import os

/// One step being edited. `kind` is a built-in filter's raw value or one of the parameterised
/// step names, so a picker can bind to it.
public struct FilterStepDraft: Identifiable, Equatable, Sendable {
    public static let prefixKind = "prefix"
    public static let suffixKind = "suffix"
    public static let replaceKind = "replace"
    public static let parameterisedKinds = [prefixKind, suffixKind, replaceKind]

    public let id = UUID()
    public var kind: String
    /// The text of a prefix or suffix, or the text to find.
    public var first = ""
    /// The replacement.
    public var second = ""

    public init(kind: String, first: String = "", second: String = "") {
        self.kind = kind
        self.first = first
        self.second = second
    }

    public init(_ step: FilterStep) {
        switch step {
        case .builtIn(let filter): self.init(kind: filter.rawValue)
        case .prefix(let value): self.init(kind: Self.prefixKind, first: value)
        case .suffix(let value): self.init(kind: Self.suffixKind, first: value)
        case .replace(let find, let replacement):
            self.init(kind: Self.replaceKind, first: find, second: replacement)
        }
    }

    public var step: FilterStep {
        switch kind {
        case Self.prefixKind: .prefix(first)
        case Self.suffixKind: .suffix(first)
        case Self.replaceKind: .replace(find: first, with: second)
        default: .builtIn(TextFilter(rawValue: kind) ?? .trimWhitespace)
        }
    }

    public var hasParameters: Bool { Self.parameterisedKinds.contains(kind) }
}

/// A row of the filter list.
public enum FilterListEntry: Hashable, Identifiable, Sendable {
    case builtIn(TextFilter)
    case custom(UUID)

    public var id: Self { self }
}

/// The state of the filter editor: the list with groups and search, the filter being edited, the
/// before/after preview and the shortcut conflicts. The rules live in `CustomFilterLibrary`.
@MainActor @Observable
public final class FilterEditorModel {
    private nonisolated static let logger = Logger(
        subsystem: "li.wuermli.clipknot", category: "filter-editor")

    public static let builtInGroupName = String(localized: "Built-in")
    public static let sampleText = String(localized: "  Hello world\nsecond line with  spaces  ")
    public static let loadFailedText =
        String(
            localized:
                "The filters could not be loaded. Saving, deleting, importing and exporting are blocked so the stored filters are kept."
        )

    public private(set) var library = CustomFilterLibrary()
    public private(set) var selection: FilterListEntry?
    public var search = ""
    public var name = ""
    public var group = CustomFilter.defaultGroup
    public var shortcut = ""
    public var steps: [FilterStepDraft] = [
        FilterStepDraft(kind: TextFilter.trimWhitespace.rawValue)
    ]
    /// The text the preview runs on ("Before").
    public var sample = FilterEditorModel.sampleText
    /// The last problem or confirmation, in words for the user.
    public private(set) var message: String?
    public private(set) var messageIsError = false
    /// True while the stored filters could not be read. Nothing is written or exported then, so
    /// the stored data is not replaced by the empty library.
    public private(set) var loadFailed = false

    private let store: CustomFilterStore

    public init(store: CustomFilterStore) {
        self.store = store
    }

    // MARK: - List

    public var sections: [(name: String, entries: [FilterListEntry])] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ title: String, _ shortcut: String?) -> Bool {
            query.isEmpty || title.localizedCaseInsensitiveContains(query)
                || (shortcut?.localizedCaseInsensitiveContains(query) ?? false)
        }
        var result: [(name: String, entries: [FilterListEntry])] = []
        let builtIn = TextFilter.allCases.filter { matches($0.title, nil) }
        if !builtIn.isEmpty {
            result.append((Self.builtInGroupName, builtIn.map { .builtIn($0) }))
        }
        for group in library.groups {
            let entries = group.filters.filter { matches($0.name, $0.shortcut) }
            if !entries.isEmpty { result.append((group.name, entries.map { .custom($0.id) })) }
        }
        return result
    }

    public func title(of entry: FilterListEntry) -> String {
        switch entry {
        case .builtIn(let filter): filter.title
        case .custom(let id): library.filters.first { $0.id == id }?.name ?? ""
        }
    }

    public func shortcut(of entry: FilterListEntry) -> String? {
        guard case .custom(let id) = entry else { return nil }
        return library.filters.first { $0.id == id }?.shortcut
    }

    public func reload() {
        do {
            library = try store.load()
            loadFailed = false
        } catch {
            Self.logger.error(
                "Loading filters failed: \(String(describing: error), privacy: .public)")
            library = CustomFilterLibrary()
            loadFailed = true
            message = nil
        }
        if case .custom(let id) = selection, !library.filters.contains(where: { $0.id == id }) {
            startNew()
        }
    }

    // MARK: - Editing

    /// True while a built-in filter is shown; it cannot be changed, only copied.
    public var isReadOnly: Bool {
        if case .builtIn = selection { return true }
        return false
    }

    public var canDelete: Bool {
        if case .custom = selection { return true }
        return false
    }

    public func select(_ entry: FilterListEntry?) {
        guard let entry else { return startNew() }
        selection = entry
        message = nil
        switch entry {
        case .builtIn(let filter):
            name = filter.title
            group = Self.builtInGroupName
            shortcut = filter.rawValue
            steps = [FilterStepDraft(.builtIn(filter))]
        case .custom(let id):
            guard let filter = library.filters.first(where: { $0.id == id }) else {
                return startNew()
            }
            name = filter.name
            group = filter.group
            shortcut = filter.shortcut ?? ""
            steps = filter.steps.map(FilterStepDraft.init)
        }
    }

    public func startNew() {
        selection = nil
        message = nil
        name = ""
        group = CustomFilter.defaultGroup
        shortcut = ""
        steps = [FilterStepDraft(kind: TextFilter.trimWhitespace.rawValue)]
    }

    /// Starts a new filter from the shown one, so a built-in can be extended.
    public func duplicate() {
        let copiedName = name.isEmpty ? "" : name + String(localized: " (copy)")
        let copiedSteps = steps
        startNew()
        name = copiedName
        steps = copiedSteps.map {
            FilterStepDraft(kind: $0.kind, first: $0.first, second: $0.second)
        }
    }

    public func addStep() {
        steps.append(FilterStepDraft(kind: TextFilter.trimWhitespace.rawValue))
    }

    public func removeStep(id: UUID) {
        steps.removeAll { $0.id == id }
    }

    public func moveStep(id: UUID, by offset: Int) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard steps.indices.contains(target) else { return }
        steps.swapAt(index, target)
    }

    private var draft: CustomFilter {
        var id = UUID()
        if case .custom(let selected) = selection { id = selected }
        return CustomFilter(
            id: id, name: name, group: group, shortcut: shortcut, steps: steps.map(\.step))
    }

    /// The longest part of the sample the preview runs on; it is recomputed on every keystroke on
    /// the main thread, so a pasted megabyte must not reach the filter.
    public static let maximumPreviewCharacters = 20_000

    /// The "After" text and what went wrong.
    public struct Preview: Equatable, Sendable {
        /// The sample run through the steps as they stand now; empty when `error` is set.
        public let text: String
        /// "Result too large" when the steps blow the sample up beyond the size cap.
        public let error: String?
        /// The sample was cut to `maximumPreviewCharacters` for the preview.
        public let isTruncated: Bool
    }

    /// Runs the filter once. Read it once per redraw rather than `preview` and `previewError`
    /// separately.
    public var previewResult: Preview {
        let isTruncated = sample.count > Self.maximumPreviewCharacters
        let input = isTruncated ? String(sample.prefix(Self.maximumPreviewCharacters)) : sample
        do {
            return Preview(
                text: try previewFilter.apply(to: input), error: nil, isTruncated: isTruncated)
        } catch {
            return Preview(
                text: "", error: Self.message(for: .outputTooLarge), isTruncated: isTruncated)
        }
    }

    public var preview: String { previewResult.text }
    public var previewError: String? { previewResult.error }

    private var previewFilter: CustomFilter {
        CustomFilter(name: "", steps: steps.map(\.step))
    }

    /// The shortcut conflict of the draft, shown while typing; nil when there is none.
    public var shortcutConflict: String? {
        guard !isReadOnly else { return nil }
        do {
            guard let normalized = try CustomFilterLibrary.normalizedShortcut(shortcut) else {
                return nil
            }
            guard let holder = library.holder(of: normalized, excluding: draft.id) else {
                return nil
            }
            return String(
                localized: "The abbreviation “\(normalized)” already belongs to “\(holder)”.")
        } catch {
            return Self.message(for: .invalidShortcut)
        }
    }

    public func save() {
        guard !isReadOnly, !loadFailed else { return }
        var updated = library
        do {
            let saved = try updated.save(draft)
            try store.save(updated)
            library = updated
            selection = .custom(saved.id)
            name = saved.name
            group = saved.group
            shortcut = saved.shortcut ?? ""
            report(String(localized: "Saved."), isError: false)
        } catch let error as CustomFilterError {
            report(Self.message(for: error), isError: true)
        } catch {
            Self.logger.error(
                "Saving a filter failed: \(String(describing: error), privacy: .public)")
            report(String(localized: "The filter could not be saved."), isError: true)
        }
    }

    public func delete() {
        guard !loadFailed, case .custom(let id) = selection else { return }
        var updated = library
        do {
            try updated.delete(id: id)
            try store.save(updated)
        } catch {
            Self.logger.error(
                "Deleting a filter failed: \(String(describing: error), privacy: .public)")
            report(String(localized: "The filter could not be deleted."), isError: true)
            return
        }
        library = updated
        startNew()
    }

    // MARK: - Export and import

    /// The file content for all custom filters, or nil with a message when there are none. Nil
    /// without a message after a failed load, which is already shown.
    public func exportData() -> Data? {
        guard !loadFailed else { return nil }
        guard !library.filters.isEmpty else {
            report(String(localized: "There are no custom filters to export."), isError: true)
            return nil
        }
        do {
            return try library.exportData()
        } catch {
            Self.logger.error(
                "Exporting filters failed: \(String(describing: error), privacy: .public)")
            report(String(localized: "The filters could not be exported."), isError: true)
            return nil
        }
    }

    /// Adds the filters of a file; a file that does not pass the checks adds nothing.
    public func importData(_ data: Data) {
        guard !loadFailed else { return }
        var updated = library
        do {
            let added = try updated.importData(data)
            try store.save(updated)
            library = updated
            report(
                String(localized: "\(added.count) filters imported."), isError: false)
        } catch let error as FilterImportError {
            report(Self.message(for: error), isError: true)
        } catch {
            Self.logger.error(
                "Importing filters failed: \(String(describing: error), privacy: .public)")
            report(String(localized: "The filters could not be saved."), isError: true)
        }
    }

    public func reportFileProblem(_ text: String) {
        report(text, isError: true)
    }

    private func report(_ text: String, isError: Bool) {
        message = text
        messageIsError = isError
    }

    // MARK: - Messages

    static func message(for error: CustomFilterError) -> String {
        switch error {
        case .emptyName: String(localized: "The name is empty.")
        case .nameTooLong: String(localized: "The name is too long (at most 100 characters).")
        case .groupTooLong:
            String(localized: "The group name is too long (at most 100 characters).")
        case .noSteps: String(localized: "The filter needs at least one step.")
        case .tooManySteps: String(localized: "The filter has too many steps (at most 20).")
        case .emptyFindText: String(localized: "“Replace” is missing the text to find.")
        case .parameterTooLong:
            String(localized: "A text in a step is too long (at most 1000 characters).")
        case .invalidShortcut:
            String(
                localized:
                    "An abbreviation is a single word of letters, digits, - or _ (at most 32 characters)."
            )
        case .shortcutTaken(let shortcut, let holder):
            String(localized: "The abbreviation “\(shortcut)” already belongs to “\(holder)”.")
        case .notFound: String(localized: "The filter no longer exists.")
        case .outputTooLarge: String(localized: "Result too large")
        case .inputTooLarge: String(localized: "The text is too large")
        }
    }

    static func message(for error: FilterImportError) -> String {
        switch error {
        case .tooLarge: String(localized: "Import rejected: the file is too large.")
        case .notJSON: String(localized: "Import rejected: the file is not JSON.")
        case .wrongFormat: String(localized: "Import rejected: this is not a ClipKnot filter file.")
        case .unsupportedVersion(let version):
            String(
                localized:
                    "Import rejected: version \(version) of the filter file is not supported.")
        case .tooManyFilters:
            String(localized: "Import rejected: there would be too many filters (at most 500).")
        case .invalidFilter(let position, let reason):
            String(
                localized: "Import rejected: filter \(position) is invalid. \(message(for: reason))"
            )
        case .duplicateName(let name):
            String(localized: "Import rejected: the name “\(name)” appears twice in the file.")
        }
    }
}
