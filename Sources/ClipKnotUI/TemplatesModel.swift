import ClipKnotCore
import Foundation
import Observation
import os

/// The state of the templates area: the stored templates and the one being written or edited.
/// Unsaved text is kept per template (and for a new one) while the app runs; the stored
/// templates change only through `save()`.
@MainActor @Observable
public final class TemplatesModel {
    private nonisolated static let logger = Logger(
        subsystem: "li.wuermli.clipknot", category: "templates")

    public private(set) var templates: [Template] = []
    /// What the list is filtered by; not stored. Survives `reload()`.
    public var searchText = ""
    /// The template being edited; nil while a new one is being written.
    public private(set) var editingID: Int64?
    public var name = ""
    public var body = ""
    /// The abbreviation of the draft; blank for none.
    public var abbreviation = ""
    /// The abbreviation of each template that has one, as last read.
    public private(set) var abbreviations: [Int64: String] = [:]
    /// The last problem, in words for the user; nil when there is none.
    public private(set) var message: String?

    /// The unsaved drafts of the targets that are not in the editor; nil is the new template.
    private var drafts: [Int64?: Draft] = [:]
    private let store: TemplateStore
    private let expansions: TextExpansionStore?

    private struct Draft: Equatable {
        var name = ""
        var body = ""
        var abbreviation = ""
    }

    private let list: () throws -> [Template]
    private let listAbbreviations: () throws -> [ExpansionOwner: String]

    public convenience init(store: TemplateStore, expansions: TextExpansionStore? = nil) {
        self.init(
            store: store, expansions: expansions, list: { try store.list() },
            listAbbreviations: { try expansions?.abbreviations() ?? [:] })
    }

    /// - Parameters:
    ///   - list: reads every template of `store`; apart so a failing read can be tested.
    ///   - listAbbreviations: reads every abbreviation of `expansions`, for the same reason.
    init(
        store: TemplateStore, expansions: TextExpansionStore? = nil,
        list: @escaping () throws -> [Template],
        listAbbreviations: @escaping () throws -> [ExpansionOwner: String] = { [:] }
    ) {
        self.store = store
        self.expansions = expansions
        self.list = list
        self.listAbbreviations = listAbbreviations
    }

    /// The templates whose name or text match the search, in list order.
    public var visibleTemplates: [Template] {
        let terms = SearchTerms(searchText)
        guard !terms.isEmpty else { return templates }
        return templates.filter { terms.matches($0.name + " " + $0.body) }
    }

    /// The template being edited, unless the search hides it. Deleting acts on this one only.
    public var editingVisibleTemplate: Template? {
        visibleTemplates.first { $0.id == editingID }
    }

    /// Whether the editor differs from the stored template, or a new one has been typed into.
    public var hasUnsavedDraft: Bool {
        draftInEditor != storedDraft(of: editingID)
    }

    /// How many templates, a new one included, have text that is not saved.
    public var unsavedDraftCount: Int { drafts.count + (hasUnsavedDraft ? 1 : 0) }

    /// The secondary line of a template's row: its abbreviation, and whether its text is saved;
    /// nil when there is neither to say.
    public func subtitle(of id: Int64) -> String? {
        let isUnsaved = id == editingID ? hasUnsavedDraft : drafts[id] != nil
        let parts = [
            abbreviations[id].map(ExpansionMessages.label),
            isUnsaved ? String(localized: "Not saved") : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Reads the templates again. The template being edited stays selected while it exists; one
    /// that is gone takes its draft with it. A failed read changes only the message: the list
    /// stays as last read, so editor and drafts are still compared with what is stored.
    public func reload() {
        do {
            templates = try list()
        } catch {
            Self.logger.error(
                "Loading templates failed: \(String(describing: error), privacy: .public)")
            message = String(localized: "The templates could not be loaded.")
            return
        }
        loadAbbreviations()
        let existing = Set(templates.map(\.id))
        drafts = drafts.filter { target, _ in target.map(existing.contains) ?? true }
        if let editingID, !existing.contains(editingID) {
            show(nil)
        }
    }

    /// Turns to the new template, with what was typed into it before.
    public func startNew() {
        keepDraft()
        show(nil)
    }

    /// Selects a template for editing; nil starts a new one. Unsaved text stays with the
    /// template it was typed into.
    public func select(_ id: Int64?) {
        guard let id, templates.contains(where: { $0.id == id }) else {
            startNew()
            return
        }
        keepDraft()
        show(id)
    }

    /// Drops the unsaved text and shows the stored template again, or an empty new one.
    public func discardDraft() {
        show(editingID)
    }

    /// The list's selection setter. The list writes nil when the edited template drops out of
    /// the filtered rows; that must not turn the editor to a new template. A nil with no visible
    /// edited template is ignored for the same reason: there is nothing to deselect.
    public func selectFromList(_ id: Int64?) {
        if id == nil, editingVisibleTemplate == nil { return }
        select(id)
    }

    /// Saves the draft. A new template clears the search, so it is visible and selected. A
    /// refused abbreviation saves nothing, so the draft stays as typed. An abbreviation that was
    /// not changed is not written: after a failed read the editor does not know the stored one.
    public func save() {
        do {
            if let problem = try abbreviationProblem() {
                message = problem
                return
            }
            let abbreviationChanged =
                Abbreviation.normalised(abbreviation) != storedDraft(of: editingID).abbreviation
            let saved: Template
            if let editingID {
                saved = try store.update(id: editingID, name: name, body: body)
            } else {
                saved = try store.add(name: name, body: body)
                searchText = ""
            }
            // The list knows what is stored even if reading it again fails.
            if let index = templates.firstIndex(where: { $0.id == saved.id }) {
                templates[index] = saved
            } else {
                templates.append(saved)
            }
            editingID = saved.id
            // The store trims the name: the editor shows what was stored.
            name = saved.name
            body = saved.body
            message = nil
            if abbreviationChanged, let expansions {
                message = ExpansionMessages.problem(
                    of: try expansions.set(abbreviation, for: .template(saved.id)))
                if message == nil {
                    abbreviation = Abbreviation.normalised(abbreviation)
                    abbreviations[saved.id] = abbreviation.isEmpty ? nil : abbreviation
                }
            }
            reload()
        } catch let error as TemplateError {
            message = Self.message(for: error)
        } catch {
            Self.logger.error(
                "Saving a template failed: \(String(describing: error), privacy: .public)")
            message = String(localized: "The template could not be saved.")
        }
    }

    /// Deletes a template by id, with its draft, without selecting it first, so the editor stays
    /// where it is. Deleting the template being edited turns the editor to the new template.
    public func delete(id: Int64) {
        do {
            try store.delete(id: id)
        } catch {
            Self.logger.error(
                "Deleting a template failed: \(String(describing: error), privacy: .public)")
            message = String(localized: "The template could not be deleted.")
            return
        }
        templates.removeAll { $0.id == id }
        drafts[id] = nil
        if editingID == id { show(nil) }
        reload()
    }

    private var draftInEditor: Draft {
        Draft(name: name, body: body, abbreviation: Abbreviation.normalised(abbreviation))
    }

    private func storedDraft(of target: Int64?) -> Draft {
        guard let target, let template = templates.first(where: { $0.id == target }) else {
            return Draft()
        }
        return Draft(
            name: template.name, body: template.body, abbreviation: abbreviations[target] ?? "")
    }

    private func keepDraft() {
        if hasUnsavedDraft { drafts[editingID] = draftInEditor }
    }

    /// Fills the editor with the kept draft of `target`, else with what is stored. The target in
    /// the editor has no entry in `drafts`.
    private func show(_ target: Int64?) {
        let draft = drafts.removeValue(forKey: target) ?? storedDraft(of: target)
        editingID = target
        name = draft.name
        body = draft.body
        abbreviation = draft.abbreviation
        message = nil
    }

    /// Why the abbreviation of the draft cannot be saved; nil when it can.
    private func abbreviationProblem() throws -> String? {
        let text = Abbreviation.normalised(abbreviation)
        guard let expansions, !text.isEmpty else { return nil }
        if let error = Abbreviation.problem(in: text) { return ExpansionMessages.describe(error) }
        let conflict = try expansions.conflict(
            for: text, ignoring: editingID.map(ExpansionOwner.template))
        return conflict.map(ExpansionMessages.describe)
    }

    /// A failed read keeps the abbreviations as last read, like the list: an empty table would
    /// make every stored abbreviation look removed.
    private func loadAbbreviations() {
        do {
            abbreviations = try listAbbreviations().reduce(into: [:]) { result, entry in
                if case .template(let id) = entry.key { result[id] = entry.value }
            }
        } catch {
            Self.logger.error(
                "Loading abbreviations failed: \(String(describing: error), privacy: .public)")
        }
    }

    private static func message(for error: TemplateError) -> String {
        switch error {
        case .emptyName: String(localized: "The name is empty.")
        case .nameTooLong: String(localized: "The name is too long.")
        case .emptyBody: String(localized: "The text is empty.")
        case .bodyTooLong: String(localized: "The text is too long.")
        case .notFound: String(localized: "The template no longer exists.")
        }
    }
}
