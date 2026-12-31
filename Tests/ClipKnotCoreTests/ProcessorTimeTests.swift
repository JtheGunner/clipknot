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
        #expect(linear.rounds == 7)

        let square = measure([(200, 400)])
        #expect(!square.isLinear)
        #expect(square.rounds == 7)
    }

    @Test func roundsSlowedByOtherWorkAreMeasuredAgain() {
        let time = measure([(200, 400), (210, 390), (200, 410), (205, 400), (200, 205)])
        #expect(time.isLinear)
        #expect(time.rounds > 7)
    }

    @Test(arguments: [900, 4_000, 60_000])
    func oneSlowRoundOfTheShortTextDoesNotHideQuadraticWork(stall: Int) {
        #expect(!measure([(stall, 400), (200, 400)]).isLinear)
        #expect(!measure([(200, 400), (200, 400), (stall, 400), (200, 400)]).isLinear)
    }

    @Test(arguments: [900, 7_000, 60_000])
    func oneSlowRoundOfTheLongTextDoesNotInventGrowth(stall: Int) {
        #expect(measure([(200, stall), (200, 200)]).isLinear)
        #expect(measure([(200, 200), (200, 200), (200, stall), (200, 200)]).isLinear)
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

    @Test func aHangIsNotMeasuredAgain() {
        let time = measure(firstDouble: 5_000, [(2_500, 5_000)])
        #expect(!time.isLinear)
        #expect(time.rounds == 1)
    }

    @Test func aStallDoesNotHideAHang() {
        let first = measure(firstDouble: 6_000, [(4_100, 6_000), (3_000, 6_000)])
        #expect(!first.isLinear)
        let long = measure(firstDouble: 6_000, [(60_000, 6_000), (3_000, 6_000)])
        #expect(!long.isLinear)
        #expect(long.rounds == 3)
    }

    @Test func oneRunThatStallsIsNotAHang() {
        #expect(measure(firstDouble: 6_000, [(200, 200)]).rounds == 7)
        #expect(measure([(200, 6_000), (200, 200)]).rounds == 7)
    }

    @Test func unclearResultsEndAtTheTimeLimit() {
        // Exactly at the limit, so the mean never gets away from it.
        #expect(measure([(1_000, 1_500)]).rounds == 15)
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
        var random: SeededGenerator
        var untilPause: Double

        init(running: Double, pause: Double, seed: UInt64) {
            self.running = running
            self.pause = pause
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

    /// In some of these cases the short text fits between two pauses and the long one does not. The
    /// fastest runs of each then show growth of more than three times for linear work.
    @Test(arguments: [45.0, 75, 150], [(60.0, 60.0), (100, 100), (150, 150), (50, 20)])
    func pausesOfTheMachineDoNotChangeTheResult(
        single: Double, machine: (running: Double, pause: Double)
    ) {
        for seed in 0..<200 {
            var paused = PausedMachine(
                running: machine.running, pause: machine.pause, seed: UInt64(seed))
            let linear = paused.measure(single: single, growth: 2)
            #expect(linear.isLinear, "\(linear), seed \(seed)")
            let square = paused.measure(single: single, growth: 4)
            #expect(!square.isLinear, "\(square), seed \(seed)")
        }
    }
}
