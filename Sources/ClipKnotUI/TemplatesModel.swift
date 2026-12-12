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
    /// The last problem, in words for the user; nil when there is none.
    public private(set) var message: String?

    /// The unsaved drafts of the targets that are not in the editor; nil is the new template.
    private var drafts: [Int64?: Draft] = [:]
    private let store: TemplateStore

    private struct Draft: Equatable {
        var name = ""
        var body = ""
    }

    private let list: () throws -> [Template]

    public convenience init(store: TemplateStore) {
        self.init(store: store) { try store.list() }
    }

    /// - Parameter list: reads every template of `store`; apart so a failing read can be tested.
    init(store: TemplateStore, list: @escaping () throws -> [Template]) {
        self.store = store
        self.list = list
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
        Draft(name: name, body: body) != storedDraft(of: editingID)
    }

    /// How many templates, a new one included, have text that is not saved.
    public var unsavedDraftCount: Int { drafts.count + (hasUnsavedDraft ? 1 : 0) }

    /// The secondary line of a template's row; nil while its text is saved.
    public func subtitle(of id: Int64) -> String? {
        let isUnsaved = id == editingID ? hasUnsavedDraft : drafts[id] != nil
        return isUnsaved ? String(localized: "Not saved") : nil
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

    /// Saves the draft. A new template clears the search, so it is visible and selected.
    public func save() {
        do {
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

    private func storedDraft(of target: Int64?) -> Draft {
        templates.first { $0.id == target }.map { Draft(name: $0.name, body: $0.body) } ?? Draft()
    }

    private func keepDraft() {
        if hasUnsavedDraft { drafts[editingID] = Draft(name: name, body: body) }
    }

    /// Fills the editor with the kept draft of `target`, else with what is stored. The target in
    /// the editor has no entry in `drafts`.
    private func show(_ target: Int64?) {
        let draft = drafts.removeValue(forKey: target) ?? storedDraft(of: target)
        editingID = target
        name = draft.name
        body = draft.body
        message = nil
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
