import ClipKnotCore
import Foundation
import Testing

@testable import ClipKnotUI

@MainActor
private func makeDatabase() throws -> Database {
    let path = FileManager.default.temporaryDirectory
        .appendingPathComponent("ExpansionModelTests-\(UUID().uuidString).db").path
    let database = try Database(path: path, key: Data(repeating: 7, count: 32))
    try Schema.migrator.migrate(database)
    return database
}

@MainActor
@Suite struct ExpansionAreaModelTests {
    @MainActor
    private struct Areas {
        let snippets: SnippetsModel
        let templates: TemplatesModel
        let expansions: TextExpansionStore
        let templateStore: TemplateStore
        let snippetID: Int64

        init() throws {
            let database = try makeDatabase()
            let snippetStore = SnippetStore(database: database)
            templateStore = TemplateStore(database: database)
            expansions = TextExpansionStore(database: database)
            guard
                case .inserted(let id) = try snippetStore.add(
                    text: "docker ps", language: .shell, origin: .manual, appName: nil)
            else { throw TemplateError.notFound }
            snippetID = id
            snippets = SnippetsModel(store: snippetStore, expansions: expansions)
            templates = TemplatesModel(store: templateStore, expansions: expansions)
            snippets.reload()
            templates.reload()
        }
    }

    @Test func aSnippetAbbreviationIsShownUnderItsTitle() throws {
        let areas = try Areas()

        #expect(areas.snippets.setAbbreviation(";dp", ofSnippet: areas.snippetID))

        let snippet = try #require(areas.snippets.shown.first)
        #expect(areas.snippets.abbreviation(of: snippet) == ";dp")
        #expect(areas.snippets.subtitle(of: snippet)?.hasPrefix("Abbreviation ;dp") == true)
        #expect(areas.snippets.abbreviationProblem == nil)
    }

    @Test func aConflictIsRefusedAndNamesTheOwner() throws {
        let areas = try Areas()
        let template = try areas.templateStore.add(name: "Gruss", body: "Hallo")
        try areas.expansions.set(";dp", for: .template(template.id))

        #expect(!areas.snippets.setAbbreviation(";dpx", ofSnippet: areas.snippetID))

        let problem = try #require(areas.snippets.abbreviationProblem)
        #expect(problem.contains("Gruss"))
        #expect(problem.contains("“;dp”"))
        #expect(try areas.expansions.abbreviation(for: .snippet(areas.snippetID)) == nil)
    }

    @Test func anInvalidSnippetAbbreviationIsExplained() throws {
        let areas = try Areas()

        #expect(!areas.snippets.setAbbreviation("a", ofSnippet: areas.snippetID))

        #expect(areas.snippets.abbreviationProblem?.contains("2") == true)
    }

    @Test func savingATemplateStoresItsAbbreviation() throws {
        let areas = try Areas()
        areas.templates.name = "Gruss"
        areas.templates.body = "Hallo"
        areas.templates.abbreviation = ";gr"

        areas.templates.save()

        let template = try #require(areas.templates.templates.first)
        #expect(areas.templates.subtitle(of: template.id) == "Abbreviation ;gr")
        areas.templates.startNew()
        #expect(areas.templates.abbreviation.isEmpty)
        areas.templates.select(template.id)
        #expect(areas.templates.abbreviation == ";gr")
    }

    private struct ReadFailure: Error {}

    @Test func aFailedReadDoesNotLetSavingASnippetRemoveItsAbbreviation() throws {
        let database = try makeDatabase()
        let snippetStore = SnippetStore(database: database)
        let expansions = TextExpansionStore(database: database)
        guard
            case .inserted(let id) = try snippetStore.add(
                text: "docker ps", language: .shell, origin: .manual, appName: nil)
        else { throw TemplateError.notFound }
        try expansions.set(";dp", for: .snippet(id))
        let model = SnippetsModel(store: snippetStore, expansions: expansions)
        model.listAbbreviations = { throw ReadFailure() }
        model.reload()
        #expect(model.abbreviations[id] == nil)

        // The sheet starts empty, and saving it unchanged keeps the stored abbreviation.
        #expect(model.setAbbreviation("", ofSnippet: id))

        #expect(try expansions.abbreviation(for: .snippet(id)) == ";dp")
    }

    @Test func aFailedReadKeepsTheSnippetAbbreviationsAsLastRead() throws {
        let areas = try Areas()
        #expect(areas.snippets.setAbbreviation(";dp", ofSnippet: areas.snippetID))
        areas.snippets.listAbbreviations = { throw ReadFailure() }

        areas.snippets.reload()

        #expect(areas.snippets.abbreviations[areas.snippetID] == ";dp")
        #expect(areas.snippets.setAbbreviation(" ;dp ", ofSnippet: areas.snippetID))
        #expect(try areas.expansions.abbreviation(for: .snippet(areas.snippetID)) == ";dp")
    }

    @Test func aFailedReadDoesNotLetSavingATemplateRemoveItsAbbreviation() throws {
        let database = try makeDatabase()
        let store = TemplateStore(database: database)
        let expansions = TextExpansionStore(database: database)
        let template = try store.add(name: "Gruss", body: "Hallo")
        try expansions.set(";gr", for: .template(template.id))
        let model = TemplatesModel(
            store: store, expansions: expansions, list: { try store.list() },
            listAbbreviations: { throw ReadFailure() })
        model.reload()
        model.select(template.id)
        #expect(model.abbreviation.isEmpty)
        model.body = "Hallo Welt"

        model.save()

        #expect(model.message == nil)
        #expect(try store.list().first?.body == "Hallo Welt")
        #expect(try expansions.abbreviation(for: .template(template.id)) == ";gr")
    }

    @Test func aChangedTemplateAbbreviationIsSavedEvenAfterAFailedRead() throws {
        let database = try makeDatabase()
        let store = TemplateStore(database: database)
        let expansions = TextExpansionStore(database: database)
        let template = try store.add(name: "Gruss", body: "Hallo")
        try expansions.set(";gr", for: .template(template.id))
        let model = TemplatesModel(
            store: store, expansions: expansions, list: { try store.list() },
            listAbbreviations: { throw ReadFailure() })
        model.reload()
        model.select(template.id)
        model.abbreviation = ";hi"

        model.save()

        #expect(try expansions.abbreviation(for: .template(template.id)) == ";hi")
        #expect(model.subtitle(of: template.id) == "Abbreviation ;hi")
    }

    @Test func anAbbreviationAloneMakesATemplateDraftUnsavedAndStaysWithIt() throws {
        let areas = try Areas()
        let first = try areas.templateStore.add(name: "A", body: "eins")
        let second = try areas.templateStore.add(name: "B", body: "zwei")
        areas.templates.reload()
        areas.templates.select(first.id)

        areas.templates.abbreviation = ";aa"
        #expect(areas.templates.hasUnsavedDraft)
        areas.templates.select(second.id)
        #expect(areas.templates.abbreviation.isEmpty)
        #expect(areas.templates.subtitle(of: first.id) == "Not saved")
        areas.templates.select(first.id)

        #expect(areas.templates.abbreviation == ";aa")
        areas.templates.save()
        #expect(areas.templates.subtitle(of: first.id) == "Abbreviation ;aa")
    }

    @Test func aTemplateWithAConflictingAbbreviationIsNotSaved() throws {
        let areas = try Areas()
        #expect(areas.snippets.setAbbreviation(";dp", ofSnippet: areas.snippetID))
        areas.templates.name = "Gruss"
        areas.templates.body = "Hallo"
        areas.templates.abbreviation = ";dp"

        areas.templates.save()

        #expect(try areas.templateStore.list().isEmpty)
        #expect(areas.templates.message?.contains("docker ps") == true)
        #expect(areas.templates.name == "Gruss")
    }

    @Test func clearingTheFieldRemovesTheTemplateAbbreviation() throws {
        let areas = try Areas()
        areas.templates.name = "Gruss"
        areas.templates.body = "Hallo"
        areas.templates.abbreviation = ";gr"
        areas.templates.save()

        areas.templates.abbreviation = ""
        areas.templates.save()

        #expect(try areas.expansions.all().isEmpty)
    }
}

@MainActor
@Suite struct ExpansionSettingsModelTests {
    @MainActor
    private final class Permissions {
        var inputMonitoring = false
        var accessibility = false
        private(set) var requests: [String] = []

        func record(_ request: String) { requests.append(request) }
    }

    private func model(
        _ permissions: Permissions, control: ExpansionControl = ExpansionControl(),
        isSupported: Bool = true
    ) -> SettingsModel {
        SettingsModel(
            services: SettingsServices(
                expansion: control,
                expansionAccess: SettingsServices.ExpansionAccess(
                    isSupported: isSupported,
                    isInputMonitoringGranted: { permissions.inputMonitoring },
                    isAccessibilityGranted: { permissions.accessibility },
                    requestInputMonitoring: { permissions.record("input") },
                    requestAccessibility: { permissions.record("accessibility") },
                    openPrivacyPane: { permissions.record($0) })))
    }

    @Test func isOffAndAsksForNothingByDefault() {
        let permissions = Permissions()

        let model = model(permissions)

        #expect(!model.expandsAbbreviations)
        #expect(permissions.requests.isEmpty)
    }

    @Test func switchingOnAsksForTheMissingPermissions() {
        let permissions = Permissions()
        permissions.accessibility = true
        let model = model(permissions)

        model.setExpandsAbbreviations(true)

        #expect(model.expandsAbbreviations)
        #expect(permissions.requests == ["input"])
        #expect(!model.inputMonitoringGranted)
        #expect(model.expansionAccessibilityGranted)
    }

    @Test func aSecondRequestOpensTheSystemSettings() {
        let permissions = Permissions()
        let model = model(permissions)

        model.askForInputMonitoring()
        model.askForInputMonitoring()

        #expect(permissions.requests == ["input", "input", "Privacy_ListenEvent"])
    }

    @Test func nothingIsRequestedWhereUnsupported() {
        let permissions = Permissions()
        let model = model(permissions, isSupported: false)

        model.setExpandsAbbreviations(true)

        #expect(permissions.requests.isEmpty)
    }

    @Test func unreadableSettingsCannotBeSwitchedOn() throws {
        let settings = SettingsStore(database: try makeDatabase())
        try settings.set("{", for: "expansion.excludedApps")
        let permissions = Permissions()
        let model = model(
            permissions,
            control: ExpansionControl.loadOrDisabled(settings: settings) { _ in })

        model.setExpandsAbbreviations(true)

        #expect(!model.expandsAbbreviations)
        #expect(model.message?.contains("could not be read") == true)
        #expect(permissions.requests.isEmpty)
    }

    @Test func excludedAppsCanBeRemovedAndAdded() {
        let control = ExpansionControl(excludedApps: ["com.example.terminal"])
        let model = model(Permissions(), control: control)
        #expect(model.expansionExcludedApps.map(\.id) == ["com.example.terminal"])

        model.includeInExpansion("com.example.terminal")
        model.excludeFromExpansion("com.example.editor")

        #expect(model.expansionExcludedApps.map(\.id) == ["com.example.editor"])
    }
}
