import Testing

@Suite("Rounds of the growth check")
struct PerformanceBudgetTests {
    private typealias Growth = PerformanceBudget.Growth

    /// Measures the given rounds in order and repeats the last one when they run out.
    private func measure(
        _ rounds: [(single: Int, double: Int)]
    ) -> (growth: Growth, roundsUsed: Int) {
        var used = 0
        let growth = Growth.measured(hangLimit: .seconds(5)) {
            let round = rounds[min(used, rounds.count - 1)]
            used += 1
            return (.milliseconds(round.single), .milliseconds(round.double))
        }
        return (growth, used)
    }

    @Test func linearWorkStopsAfterTheFirstRounds() {
        let (growth, used) = measure([(100, 200)])
        #expect(growth.isLinear)
        #expect(used == 3)
    }

    @Test func roundsSlowedByOtherWorkAreMeasuredAgain() {
        let (growth, used) = measure([(100, 332), (110, 350), (120, 400), (100, 340), (105, 210)])
        #expect(growth.isLinear)
        #expect(used == 5)
    }

    @Test func quadraticWorkFailsAfterTheLastRound() {
        let (growth, used) = measure([(100, 400)])
        #expect(!growth.isLinear)
        #expect(used == 25)
    }

    @Test func oneSlowRoundOfTheShortTextDoesNotHideQuadraticWork() {
        let (growth, used) = measure([(300, 400), (100, 400)])
        #expect(!growth.isLinear)
        #expect(used == 25)
    }

    @Test func aRatioAtTheLimitIsNotLinear() {
        #expect(!Growth(single: .milliseconds(100), double: .milliseconds(300)).isLinear)
        #expect(Growth(single: .milliseconds(100), double: .milliseconds(299)).isLinear)
    }

    @Test func workBelowTheNoiseIsNotCompared() {
        let (growth, used) = measure([(1, 20)])
        #expect(growth.isLinear)
        #expect(used == 3)
    }

    @Test func aHangIsNotMeasuredAgain() {
        let (growth, used) = measure([(1_500, 6_000)])
        #expect(!growth.isLinear)
        #expect(used == 3)
    }
}
