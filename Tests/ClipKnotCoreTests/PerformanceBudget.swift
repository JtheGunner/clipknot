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
}
