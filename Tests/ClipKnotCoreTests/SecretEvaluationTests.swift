import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct SecretEvaluationTests {
    @Test func countsFindingsWithoutShowingAnyText() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let database = try temp.open()
        let store = ContentStore(database: database)
        let password = ["Ab3", "xyz", "9qLm"].joined()
        _ = try store.record(text: "db_password=\(password)")
        _ = try store.record(text: "Lunch at noon?")
        _ = try store.record(text: "[secret parked]", kind: .secret)

        let report = try SecretEvaluation.run(database: database)

        #expect(report.examined == 2)
        #expect(report.flagged == 1)
        #expect(report.singleValues == 1)
        #expect(report.kinds.values.reduce(0, +) == 1)
        #expect(report.rendered().contains("Entries with a finding: 1 (500.0 of 1,000)"))
        #expect(!report.rendered().contains(password))
        #expect(!report.rendered().contains("Lunch"))
    }

    @Test func anEmptyHistoryHasNoFindings() throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }

        let report = try SecretEvaluation.run(database: temp.open())

        #expect(report.examined == 0)
        #expect(report.rendered().contains("0 (0.0 of 1,000)"))
    }
}
