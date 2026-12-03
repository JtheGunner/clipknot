import ClipKnotCore
import Foundation
import Observation
import os

/// The state of the templates area: the stored templates and the one being written or edited.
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
    /// The abbreviation of each template that has one.
    public private(set) var abbreviations: [Int64: String] = [:]
    /// The last problem, in words for the user; nil when there is none.
    public private(set) var message: String?

    private let store: TemplateStore
    private let expansions: TextExpansionStore?

    public init(store: TemplateStore, expansions: TextExpansionStore? = nil) {
        self.store = store
        self.expansions = expansions
    }

    /// The line under the name of a template: its abbreviation.
    public func subtitle(of template: Template) -> String? {
        abbreviations[template.id].map(ExpansionMessages.label)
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

    /// Reads the templates again. The template being edited stays selected while it exists.
    public func reload() {
        do {
            templates = try store.list()
        } catch {
            Self.logger.error(
                "Loading templates failed: \(String(describing: error), privacy: .public)")
            templates = []
            message = "Die Templates konnten nicht geladen werden."
        }
        loadAbbreviations()
        if let editingID, !templates.contains(where: { $0.id == editingID }) {
            startNew()
        }
    }

    public func startNew() {
        editingID = nil
        name = ""
        body = ""
        abbreviation = ""
        message = nil
    }

    /// Selects a template for editing; nil starts a new one.
    public func select(_ id: Int64?) {
        guard let id, let template = templates.first(where: { $0.id == id }) else {
            startNew()
            return
        }
        editingID = template.id
        name = template.name
        body = template.body
        abbreviation = abbreviations[id] ?? ""
        message = nil
    }

    /// The list's selection setter. The list writes nil when the edited template drops out of
    /// the filtered rows; that must not start a new draft and drop the unsaved edits. A nil with no
    /// visible edited template is ignored for the same reason: there is nothing to deselect.
    public func selectFromList(_ id: Int64?) {
        if id == nil, editingVisibleTemplate == nil { return }
        select(id)
    }

    /// Saves the draft. A new template clears the search, so it is visible and selected. A
    /// refused abbreviation saves nothing, so the draft stays as typed.
    public func save() {
        do {
            if let problem = try abbreviationProblem() {
                message = problem
                return
            }
            let saved: Template
            if let editingID {
                saved = try store.update(id: editingID, name: name, body: body)
            } else {
                saved = try store.add(name: name, body: body)
                searchText = ""
            }
            editingID = saved.id
            message = try expansions.flatMap {
                ExpansionMessages.problem(of: try $0.set(abbreviation, for: .template(saved.id)))
            }
            if message == nil { abbreviation = Abbreviation.normalised(abbreviation) }
            reload()
        } catch let error as TemplateError {
            message = Self.message(for: error)
        } catch {
            Self.logger.error(
                "Saving a template failed: \(String(describing: error), privacy: .public)")
            message = "Das Template konnte nicht gespeichert werden."
        }
    }

    /// Deletes a template by id without selecting it first: selecting overwrites the unsaved
    /// name and text of the editor, so deleting another row must not go through it. Deleting the
    /// template being edited resets the editor to a new draft.
    public func delete(id: Int64) {
        do {
            try store.delete(id: id)
        } catch {
            Self.logger.error(
                "Deleting a template failed: \(String(describing: error), privacy: .public)")
            message = "Das Template konnte nicht gelöscht werden."
            return
        }
        if editingID == id { startNew() }
        reload()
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

    private func loadAbbreviations() {
        do {
            let all = try expansions?.abbreviations() ?? [:]
            abbreviations = all.reduce(into: [:]) { result, entry in
                if case .template(let id) = entry.key { result[id] = entry.value }
            }
        } catch {
            Self.logger.error(
                "Loading abbreviations failed: \(String(describing: error), privacy: .public)")
            abbreviations = [:]
        }
    }

    private static func message(for error: TemplateError) -> String {
        switch error {
        case .emptyName: "Der Name ist leer."
        case .nameTooLong: "Der Name ist zu lang."
        case .emptyBody: "Der Text ist leer."
        case .bodyTooLong: "Der Text ist zu lang."
        case .notFound: "Das Template existiert nicht mehr."
        }
    }
}
