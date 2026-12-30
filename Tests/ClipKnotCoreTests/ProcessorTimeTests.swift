import Testing

@Suite("Rounds of the growth check")
struct ProcessorTimeTests {
    /// Measures the given rounds in order and repeats the last one when they run out.
    private func measure(_ rounds: [(single: Int, double: Int)]) -> ProcessorTime {
        var time = ProcessorTime()
        while time.needsAnotherRound {
            let round = rounds[min(time.rounds, rounds.count - 1)]
            time.add(single: .milliseconds(round.single), double: .milliseconds(round.double))
        }
        return time
    }

    @Test func linearWorkStopsAfterTheFirstRounds() {
        let time = measure([(100, 200)])
        #expect(time.isLinear)
        #expect(time.rounds == 3)
    }

    @Test func roundsSlowedByOtherWorkAreMeasuredAgain() {
        let time = measure([(100, 332), (110, 350), (120, 400), (100, 340), (105, 210)])
        #expect(time.isLinear)
        #expect(time.rounds == 5)
    }

    @Test func quadraticWorkFailsAfterTheLastRound() {
        let time = measure([(100, 400)])
        #expect(!time.isLinear)
        #expect(time.rounds == 25)
    }

    @Test func oneSlowRoundOfTheShortTextDoesNotHideQuadraticWork() {
        let time = measure([(300, 400), (100, 400)])
        #expect(!time.isLinear)
        #expect(time.rounds == 25)
    }

    @Test func aRatioAtTheLimitIsNotLinear() {
        #expect(!measure([(100, 300)]).isLinear)
        #expect(measure([(100, 299)]).isLinear)
    }

    @Test func workBelowTheNoiseIsNotCompared() {
        let time = measure([(1, 20)])
        #expect(time.isLinear)
        #expect(time.rounds == 3)
    }

    @Test func aHangIsNotMeasuredAgain() {
        let time = measure([(1_500, 6_000)])
        #expect(!time.isLinear)
        #expect(time.rounds == 3)
    }
}
