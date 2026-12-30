import Foundation
import Testing

/// Timing limits describe the shipped, optimized app. Unoptimized test builds run several times
/// slower, and in the parallel debug run a test can wait minutes for a free thread (see "Stalls in
/// the debug test run" in `docs/ci-runner.md`). So limits are only enforced in release builds
/// (`./scripts/test.sh -c release -Xswiftc -enable-testing --no-parallel`, which CI runs as well).
/// The debug run still checks that the same tests end and give the right result.
enum PerformanceBudget {
    static let isEnforced: Bool = {
        #if DEBUG
            false
        #else
            true
        #endif
    }()

    /// Wall-clock limit in seconds for a measured duration. Debug builds get a whole day, which no
    /// run reaches. The value is finite because several tests convert it to a `Duration`. For the
    /// time a test really waits, use `waitSeconds(_:)`.
    static func limit(_ seconds: Double) -> Double {
        isEnforced ? seconds : 86_400
    }

    /// How long a test waits for something to happen before it gives up. Debug builds wait up to
    /// ten times as long, so a test still ends when the event never comes.
    static func waitSeconds(_ seconds: Double) -> Double {
        isEnforced ? seconds : seconds * 10
    }

    /// A rule that works through the rest of the text at every position takes four times as long
    /// when the text doubles; linear work takes twice as long. Comparing the two sizes on the same
    /// machine keeps the check apart from how fast that machine is, which a fixed limit is not.
    /// `double` must be twice the size of `single`. Debug builds only run `double` once, to check
    /// that it ends.
    ///
    /// `work` must stay on its thread: the time measured is the processor time of that thread, so
    /// waiting for a processor does not count. The two sizes take turns, because other work on the
    /// machine still changes how fast the processor is from one moment to the next.
    static func expectLinearGrowth<Input>(
        from single: Input, to double: Input, hangLimit: Double = 5,
        sourceLocation: SourceLocation = #_sourceLocation, _ work: (Input) -> Void
    ) {
        guard isEnforced else {
            work(double)
            return
        }
        let rounds = (0..<3).map { _ in
            (single: processorTime { work(single) }, double: processorTime { work(double) })
        }
        // The fastest round: one slowed by other work on the machine says nothing about the code.
        let singleTime = rounds.map(\.single).min() ?? .zero
        let doubleTime = rounds.map(\.double).min() ?? .zero

        // A hang still fails, however the times compare.
        #expect(doubleTime < .seconds(hangLimit), sourceLocation: sourceLocation)
        // Below this, timer and scheduling noise outweigh the work being measured.
        guard doubleTime > .milliseconds(20) else { return }
        #expect(
            doubleTime / singleTime < 3, "\(singleTime) for the text, \(doubleTime) for twice it",
            sourceLocation: sourceLocation)
    }

    private static func processorTime(_ body: () -> Void) -> Duration {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        body()
        return .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start))
    }
}
