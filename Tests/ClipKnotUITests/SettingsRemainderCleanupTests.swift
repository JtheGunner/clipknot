import ClipKnotCore
import Foundation
import Testing

@testable import ClipKnotUI

@MainActor
@Suite struct SettingsRemainderCleanupTests {
    private static let leftOver = "DB_PASSWORD=\"<VALUE> correct horse\" ./run.sh"
    private static let unclear = "X_TOKEN=<TOKEN> battery horses’ ./other --flag"
    private static let stray = "echo “never closed\nY_TOKEN=<TOKEN> before all” ls"

    @MainActor private struct Fixture {
        let directory: URL
        let snippets: SnippetStore
        let model: SettingsModel

        init(texts: [String]) throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("SettingsRemainderCleanupTests-\(UUID().uuidString)")
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let database = try Database(
                path: directory.appendingPathComponent("db").path,
                key: Data(repeating: 7, count: 32))
            try Schema.migrator.migrate(database)
            snippets = SnippetStore(database: database)
            for text in texts {
                _ = try snippets.add(text: text, language: .shell, origin: .auto, appName: nil)
            }
            model = SettingsModel(
                services: SettingsServices(
                    snippets: snippets,
                    defaults: UserDefaults(
                        suiteName: "SettingsRemainderCleanupTests-\(UUID().uuidString)")!))
        }

        func texts() throws -> [String] {
            try snippets.list(limit: 10).map(\.text)
        }

        func check() async {
            model.startRemainderCheck()
            await model.remainderTask?.value
        }

        func confirm() async {
            model.confirmRemainderCleanup()
            await model.remainderTask?.value
        }

        func apply() async {
            model.applyRemainderReview()
            await model.remainderTask?.value
        }

        func remove() {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @Test func theCheckAsksAndChangesNothing() async throws {
        let fixture = try Fixture(texts: [Self.leftOver, "ls -la /tmp"])
        defer { fixture.remove() }

        await fixture.check()

        #expect(fixture.model.remainderPrompt == 1)
        #expect(try fixture.texts().contains(Self.leftOver))
    }

    @Test func cancellingLeavesEverythingAsItWas() async throws {
        let fixture = try Fixture(texts: [Self.leftOver])
        defer { fixture.remove() }
        await fixture.check()

        fixture.model.cancelRemainderCleanup()
        fixture.model.confirmRemainderCleanup()
        await fixture.model.remainderTask?.value

        #expect(fixture.model.remainderPrompt == nil)
        #expect(try fixture.texts() == [Self.leftOver])
    }

    @Test func confirmingCleansAndReports() async throws {
        let fixture = try Fixture(texts: [Self.leftOver])
        defer { fixture.remove() }
        await fixture.check()

        fixture.model.confirmRemainderCleanup()
        await fixture.model.remainderTask?.value

        #expect(try fixture.texts() == ["DB_PASSWORD=\"<VALUE>\" ./run.sh"])
        #expect(fixture.model.remainderCleanup == .finished("Cleaned snippets: 1."))
    }

    @Test func nothingToCleanIsReportedWithoutAsking() async throws {
        let fixture = try Fixture(texts: ["ls -la /tmp"])
        defer { fixture.remove() }

        await fixture.check()

        #expect(fixture.model.remainderPrompt == nil)
        #expect(fixture.model.remainderCleanup == .finished("No remnants found."))
    }

    // MARK: - Unclear places

    @Test func onlyUnclearPlacesOpenTheReviewAtOnce() async throws {
        let fixture = try Fixture(texts: [Self.unclear, Self.stray, "ls -la /tmp"])
        defer { fixture.remove() }

        await fixture.check()

        #expect(fixture.model.remainderPrompt == nil)
        #expect(fixture.model.remainderCleanup == .idle)
        let review = try #require(fixture.model.remainderReview)
        #expect(review.places.map(\.removedText) == [" battery horses’", " before all”"])
        #expect(review.cleanedIDs.isEmpty)
        #expect(Set(try fixture.texts()).isSuperset(of: [Self.unclear, Self.stray]))
    }

    @Test func theReviewFollowsTheConfirmedCleaning() async throws {
        let fixture = try Fixture(texts: [Self.leftOver, Self.unclear])
        defer { fixture.remove() }
        await fixture.check()
        #expect(fixture.model.remainderPrompt == 1)
        #expect(fixture.model.remainderReview == nil)

        await fixture.confirm()

        let review = try #require(fixture.model.remainderReview)
        #expect(review.places.map(\.removedText) == [" battery horses’"])
        review.setCleans(true, review.places[0].id)
        await fixture.apply()

        #expect(fixture.model.remainderReview == nil)
        #expect(
            Set(try fixture.texts())
                == ["DB_PASSWORD=\"<VALUE>\" ./run.sh", "X_TOKEN=<TOKEN> ./other --flag"])
        #expect(
            fixture.model.remainderCleanup
                == .finished("Cleaned snippets: 1. Unclear places: 1 cleaned, 0 open."))
    }

    @Test func cancellingTheFirstDialogEndsTheFlow() async throws {
        let fixture = try Fixture(texts: [Self.leftOver, Self.unclear])
        defer { fixture.remove() }
        await fixture.check()

        fixture.model.cancelRemainderCleanup()
        await fixture.confirm()

        #expect(fixture.model.remainderReview == nil)
        #expect(Set(try fixture.texts()) == [Self.leftOver, Self.unclear])
    }

    @Test func eachPlaceIsCleanedOrKeptOnItsOwnAndKeptOnesReturn() async throws {
        let fixture = try Fixture(texts: [Self.unclear, Self.stray])
        defer { fixture.remove() }
        await fixture.check()
        let review = try #require(fixture.model.remainderReview)
        review.setCleans(true, review.places[0].id)
        review.setCleans(true, review.places[1].id)
        review.setCleans(false, review.places[0].id)

        await fixture.apply()

        #expect(
            Set(try fixture.texts())
                == [Self.unclear, "echo “never closed\nY_TOKEN=<TOKEN> ls"])
        #expect(
            fixture.model.remainderCleanup == .finished("Unclear places: 1 cleaned, 1 open."))
        await fixture.check()
        #expect(
            fixture.model.remainderReview?.places.map(\.removedText) == [" battery horses’"])
    }

    @Test func cancellingTheReviewChangesNothing() async throws {
        let fixture = try Fixture(texts: [Self.unclear])
        defer { fixture.remove() }
        await fixture.check()
        let review = try #require(fixture.model.remainderReview)
        review.setCleans(true, review.places[0].id)

        fixture.model.cancelRemainderReview()
        await fixture.apply()

        #expect(fixture.model.remainderReview == nil)
        #expect(try fixture.texts() == [Self.unclear])
        #expect(
            fixture.model.remainderCleanup == .finished("Unclear places: 0 cleaned, 1 open."))
    }

    @Test func aSnippetThatChangedDuringTheReviewStaysOpen() async throws {
        let fixture = try Fixture(texts: [Self.unclear])
        defer { fixture.remove() }
        await fixture.check()
        let review = try #require(fixture.model.remainderReview)
        review.setCleans(true, review.places[0].id)
        let id = try #require(try fixture.snippets.list(limit: 1).first).id
        let variant = try #require(try fixture.snippets.variants(of: id).first)
        let edited = "X_TOKEN=<TOKEN> new horses’ ./other --flag"
        _ = try SnippetCreator(store: fixture.snippets).editText(ofVariant: variant.id, to: edited)

        await fixture.apply()

        #expect(try fixture.texts() == [edited])
        #expect(
            fixture.model.remainderCleanup == .finished("Unclear places: 0 cleaned, 1 open."))
    }

    /// Leaving the area must not bring up a dialog or sheet later, or keep the places in memory.
    @Test func leavingTheAreaEndsTheFlow() async throws {
        let fixture = try Fixture(texts: [Self.unclear])
        defer { fixture.remove() }
        await fixture.check()
        fixture.model.leaveRemainderCleanup()
        #expect(fixture.model.remainderReview == nil)
        #expect(
            fixture.model.remainderCleanup == .finished("Unclear places: 0 cleaned, 1 open."))

        fixture.model.startRemainderCheck()
        fixture.model.leaveRemainderCleanup()
        await fixture.model.remainderTask?.value

        #expect(fixture.model.remainderReview == nil)
        #expect(
            fixture.model.remainderCleanup == .finished("Unclear places: 0 cleaned, 1 open."))
        await fixture.check()
        #expect(fixture.model.remainderReview != nil)
    }

    @Test func leavingDuringTheFirstCheckAsksNothing() async throws {
        let fixture = try Fixture(texts: [Self.leftOver])
        defer { fixture.remove() }
        fixture.model.startRemainderCheck()
        fixture.model.leaveRemainderCleanup()
        await fixture.model.remainderTask?.value

        #expect(fixture.model.remainderPrompt == nil)
        #expect(fixture.model.remainderCleanup == .idle)
    }

    @Test func unclearPlacesWithATextConflictAreNamed() {
        let report = UnclearRemainderReport(cleaned: 2, open: 3, needingReview: 1)

        #expect(
            SettingsModel.describe(report)
                == "Unclear places: 2 cleaned, 3 open. To check manually: 1 (cleaned, the text would exist twice)."
        )
    }

    @Test func theCheckNeedsAStore() {
        let model = SettingsModel(services: SettingsServices())

        model.startRemainderCheck()

        #expect(!model.canCleanRemainders)
        #expect(model.remainderCleanup == .idle)
    }

    @Test func textsThatNeedReviewAreNamed() {
        let report = SnippetRemainderReport(cleaned: 2, needingReview: 1)

        #expect(
            SettingsModel.describe(report)
                == "Cleaned snippets: 2. To check manually: 1 (cleaned, the text would exist twice)."
        )
    }
}
