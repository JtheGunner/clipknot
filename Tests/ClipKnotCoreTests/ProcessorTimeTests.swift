import Foundation
import Testing

@Suite("Rounds of the growth check")
struct ProcessorTimeTests {
    /// Measures the given rounds in order and repeats the last one when they run out.
    private func measure(
        firstDouble: Int = 400, _ rounds: [(singleTwice: Int, double: Int)]
    ) -> ProcessorTime {
        var time = ProcessorTime(firstDouble: .milliseconds(firstDouble))
        while time.needsAnotherRound {
            let round = rounds[min(time.rounds, rounds.count - 1)]
            time.add(
                singleTwice: .milliseconds(round.singleTwice), double: .milliseconds(round.double))
        }
        return time
    }

    @Test func clearResultsStopAfterTheFirstRounds() {
        let linear = measure([(200, 200)])
        #expect(linear.isLinear)
        #expect(linear.rounds == 3)

        let square = measure([(200, 400)])
        #expect(!square.isLinear)
        #expect(square.rounds == 22)
    }

    @Test func onlyFlatRoundsEndSooner() {
        #expect(measure([(200, 229)]).rounds == 3)
        #expect(measure([(200, 231)]).rounds == 11)
        #expect(measure([(229, 200)]).rounds == 3)
        #expect(measure([(231, 200)]).rounds == 11)
        #expect(measure([(200, 200), (200, 200), (200, 250), (200, 200)]).rounds == 11)
        // Too few flat rounds at the start do not hide growth.
        #expect(!measure([(200, 200), (200, 200), (200, 400)]).isLinear)
    }

    @Test func roundsSlowedByOtherWorkAreMeasuredAgain() {
        let time = measure([(200, 400), (210, 390), (200, 410), (205, 400), (200, 205)])
        #expect(time.isLinear)
        #expect(time.rounds == 19)
    }

    @Test(arguments: [900, 4_000, 60_000], 1...10)
    func slowRoundsOfTheShortTextDoNotHideQuadraticWork(stall: Int, count: Int) {
        let stalls = Array(repeating: (singleTwice: stall, double: 400), count: count)
        #expect(!measure(stalls + [(200, 400)]).isLinear)
        #expect(!measure([(200, 400), (200, 400)] + stalls + [(200, 400)]).isLinear)
    }

    @Test(arguments: [900, 7_000, 60_000], 1...10)
    func slowRoundsOfTheLongTextDoNotInventGrowth(stall: Int, count: Int) {
        let stalls = Array(repeating: (singleTwice: 200, double: stall), count: count)
        #expect(measure(stalls + [(200, 200)]).isLinear)
        #expect(measure([(200, 200), (200, 200)] + stalls + [(200, 200)]).isLinear)
    }

    @Test func aRatioAtTheLimitIsNotLinear() {
        #expect(!measure([(200, 300)]).isLinear)
        #expect(measure([(200, 299)]).isLinear)
    }

    @Test func workBelowTheNoiseIsNotCompared() {
        let time = measure([(2, 20)])
        #expect(time.isLinear)
        #expect(time.rounds == 1)

        let first = measure(firstDouble: 20, [(2, 400)])
        #expect(first.isLinear)
        #expect(first.rounds == 0)
    }

    @Test func aHangIsMeasuredThreeTimes() {
        let time = measure(firstDouble: 5_000, [(2_500, 5_000)])
        #expect(!time.isLinear)
        #expect(time.rounds == 3)
    }

    @Test(arguments: [4_100, 60_000])
    func twoStallsDoNotHideAHang(stall: Int) {
        let time = measure(
            firstDouble: 6_000, [(stall, 6_000), (stall, 6_000), (3_000, 6_000)])
        #expect(!time.isLinear)
        #expect(time.rounds == 5)
    }

    @Test func aFewRunsThatStallAreNotAHang() {
        let time = measure(firstDouble: 6_000, [(200, 6_000), (200, 6_000), (200, 200)])
        #expect(time.isLinear)
        #expect(time.rounds == 15)
    }

    @Test func unclearResultsEndAtTheTimeLimit() {
        let unclear = (0..<20).map { round in
            (singleTwice: 1_000, double: round.isMultiple(of: 2) ? 1_400 : 1_600)
        }
        // 15 rounds of 1.4 seconds.
        #expect(measure(firstDouble: 1_400, unclear).rounds == 15)
    }

    @Test func aTieIsNotAResult() {
        // Four rounds of five seconds reach the time limit.
        let time = measure(
            firstDouble: 4_999,
            [(4_999, 4_999), (2_500, 5_000), (4_999, 4_999), (2_500, 5_000), (4_999, 4_999)])
        #expect(time.isLinear)
        #expect(time.rounds == 5)
    }

    @Test func bothSizesTakeTurnsInGoingFirst() {
        var order = ""
        var time = ProcessorTime(firstDouble: .seconds(1))
        for _ in 0..<3 { time.addRound(single: { order += "s" }, double: { order += "D" }) }
        #expect(order == "ssDDssssD")
    }

    /// A virtual machine that runs and stands still in turns, and books both as processor time.
    private struct PausedMachine {
        let running: Double
        let pause: Double
        /// The share of measurements that a stall of several seconds hits.
        let stalls: Double
        var random: SeededGenerator
        var untilPause: Double

        init(running: Double, pause: Double, stalls: Double, seed: UInt64) {
            self.running = running
            self.pause = pause
            self.stalls = stalls
            random = SeededGenerator(state: seed)
            untilPause = Double.random(in: 0...running, using: &random)
        }

        /// The processor time that work of the given milliseconds seems to take.
        mutating func time(of work: Double) -> Duration {
            var rest = work
            var total = work
            while rest > untilPause {
                rest -= untilPause
                total += pause * Double.random(in: 0.5...1.5, using: &random)
                untilPause = running * Double.random(in: 0.7...1.3, using: &random)
            }
            untilPause -= rest
            if Double.random(in: 0..<1, using: &random) < stalls {
                total += Double.random(in: 2_000...8_000, using: &random)
            }
            return .microseconds(Int64(total * 1_000))
        }

        mutating func measure(single: Double, growth: Double) -> ProcessorTime {
            var time = ProcessorTime(firstDouble: self.time(of: growth * single))
            while time.needsAnotherRound {
                if time.rounds.isMultiple(of: 2) {
                    let singleTwice = self.time(of: 2 * single)
                    time.add(singleTwice: singleTwice, double: self.time(of: growth * single))
                } else {
                    let double = self.time(of: growth * single)
                    time.add(singleTwice: self.time(of: 2 * single), double: double)
                }
            }
            return time
        }
    }

    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64

        /// SplitMix64.
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    /// Runs linear and quadratic work on a machine per seed and returns the wrong results.
    private func wrongResults(
        single: Double, running: Double, pause: Double, stalls: Double, seeds: Int
    ) -> (linear: Int, square: Int) {
        var wrong = (linear: 0, square: 0)
        for seed in 0..<seeds {
            var paused = PausedMachine(
                running: running, pause: pause, stalls: stalls, seed: UInt64(seed))
            if !paused.measure(single: single, growth: 2).isLinear { wrong.linear += 1 }
            if paused.measure(single: single, growth: 4).isLinear { wrong.square += 1 }
        }
        return wrong
    }

    /// In some of these cases the short text fits between two pauses and the long one does not. The
    /// fastest runs of each then show growth of more than three times for linear work.
    @Test(
        arguments: [
            (45.0, 60.0, 60.0), (45, 100, 100), (45, 50, 20),
            (75, 60, 60), (75, 100, 100), (75, 150, 150), (75, 50, 20),
            (150, 60, 60), (150, 100, 100), (150, 150, 150), (150, 50, 20),
        ], [0, 0.05])
    func pausesOfTheMachineDoNotChangeTheResult(
        work: (single: Double, running: Double, pause: Double), stalls: Double
    ) {
        let wrong = wrongResults(
            single: work.single, running: work.running, pause: work.pause, stalls: stalls,
            seeds: 1_000)
        #expect(wrong.linear == 0)
        #expect(wrong.square == 0)
    }

    /// A busy host pauses the machine for anything from nothing to many times the work. Linear work is
    /// then above the limit in about two of five rounds, and with the lead that is enough to pass it
    /// would often enough count as growth.
    @Test func pausesOfEveryLengthRarelyInventGrowth() {
        let seeds = 10_000
        var wrong = 0
        var wrongWithTheSmallerLead = 0
        for seed in 0..<seeds {
            var random = SeededGenerator(state: UInt64(seed))
            func side() -> Duration {
                let pauses = log(Double.random(in: 0..<1, using: &random).nextUp)
                return .microseconds(Int64((21 + 200 * pauses * pauses) * 1_000))
            }
            var time = ProcessorTime(firstDouble: side())
            var lead = 0
            var largestLead = 0
            while time.needsAnotherRound {
                let singleTwice = side()
                let double = side()
                time.add(singleTwice: singleTwice, double: double)
                lead += double < singleTwice * ProcessorTime.limit ? -1 : 1
                largestLead = max(largestLead, lead)
            }
            if !time.isLinear { wrong += 1 }
            if largestLead >= ProcessorTime.clearLead { wrongWithTheSmallerLead += 1 }
        }
        #expect(wrong <= seeds / 1_000)
        #expect(wrongWithTheSmallerLead >= seeds / 200)
    }

    /// Here the pauses hide the growth of quadratic work in more than a third of the rounds. The
    /// majority is rarely wrong, but not never. Longer pauses make it wrong more often, see
    /// `docs/ci-runner.md`.
    @Test(arguments: [0, 0.05])
    func longPausesRarelyChangeTheResultOfShortWork(stalls: Double) {
        let seeds = 2_000
        let wrong = wrongResults(
            single: 45, running: 150, pause: 150, stalls: stalls, seeds: seeds)
        #expect(wrong.linear < seeds / 100)
        #expect(wrong.square < seeds / 100)
    }

    /// The table in `docs/ci-runner.md`: the highest share of wrong results among these lengths of
    /// work, in tenths of a percent. Change both together.
    @Test(arguments: [
        (1_000.0, 200.0, 0, 0), (500, 150, 0, 0), (300, 150, 11, 0), (1_000, 500, 4, 13),
        (150, 150, 0, 4), (150, 300, 0, 62), (1_000, 1_000, 38, 137), (150, 1_000, 10, 228),
        (150, 3_000, 98, 365),
    ])
    func theDocumentedErrorRatesAreRight(
        running: Double, pause: Double, linear: Int, square: Int
    ) {
        let wrong = [15.0, 30, 45, 60, 75, 100, 150, 200, 300].map {
            wrongResults(single: $0, running: running, pause: pause, stalls: 0, seeds: 1_000)
        }
        #expect(wrong.map(\.linear).max() == linear)
        #expect(wrong.map(\.square).max() == square)
    }
}
