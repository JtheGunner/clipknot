import Darwin
import Foundation
import MachO
import Testing

/// The work a block of code did, as numbers that do not depend on how fast or how busy the machine
/// is. The same input always gives the same counts, so a limit on them cannot fail by chance.
struct WorkCount: Equatable, CustomStringConvertible {
    /// How often code of this package ran, counted once per function, branch and loop pass.
    var regions = 0
    /// Characters handed to `NSRegularExpression`, summed over all searches.
    var regexCharacters = 0
    /// Progress reports of `NSRegularExpression` beyond one per character. It sends at least one for
    /// every position where it starts to match, and one more for every 10,000 steps from there.
    var regexBacktracking = 0
    /// Bytes asked for with `malloc`. They show copies that the standard library and Foundation
    /// make, whose code has no counters.
    var allocatedBytes = 0

    var description: String {
        "\(regions) regions, \(regexCharacters) regex characters, "
            + "\(regexBacktracking) regex backtracking, \(allocatedBytes) bytes"
    }
}

/// Counts work instead of measuring time. See "Counted work" in `docs/ci-runner.md`.
///
/// The counters of the compiler belong to the whole process. They are exact only while no other
/// test runs, so `scripts/test-release.sh` runs the tests that use them in processes of their own.
/// In a debug run `isEnforced` is false: the test then still checks the result of the code.
enum WorkMeter {
    private static let mode = ProcessInfo.processInfo.environment["CLIPKNOT_COUNT_WORK"]

    static let isEnforced = mode == "1"

    /// Runs `work` and returns what it did. `work` must stay on its thread.
    static func count(_ work: () throws -> Void) rethrows -> WorkCount {
        RegexWork.install()
        let regexBefore = RegexWork.current
        AllocatedBytes.start()
        let regionsBefore = executedRegions()
        defer { AllocatedBytes.stop() }
        try work()
        let regions = executedRegions() &- regionsBefore
        let bytes = AllocatedBytes.stop()
        let regex = RegexWork.current
        return WorkCount(
            regions: Int(clamping: regions),
            regexCharacters: regex.characters - regexBefore.characters,
            regexBacktracking: regex.backtracking - regexBefore.backtracking,
            allocatedBytes: bytes)
    }

    /// The sum of all counters that `-profile-generate` adds to the code of the package, or 0 in a
    /// build without them.
    static func executedRegions() -> UInt64 {
        var size: UInt = 0
        let header = #dsohandle.assumingMemoryBound(to: mach_header_64.self)
        guard let section = getsectiondata(header, "__DATA", "__llvm_prf_cnts", &size) else {
            return 0
        }
        let count = Int(size) / MemoryLayout<UInt64>.stride
        return section.withMemoryRebound(to: UInt64.self, capacity: count) { counters in
            var sum: UInt64 = 0
            for index in 0..<count { sum &+= counters[index] }
            return sum
        }
    }
}

/// Counts the work of `NSRegularExpression` per thread. Every search of the class goes through one
/// method, which can report its progress; this asks for the reports and counts them.
private enum RegexWork {
    final class Counts {
        var characters = 0
        var backtracking = 0
    }

    static var current: (characters: Int, backtracking: Int) {
        let counts = counts()
        return (counts.characters, counts.backtracking)
    }

    static func install() { _ = installed }

    private static func counts() -> Counts {
        let key = "ClipKnotTests.RegexWork"
        if let counts = Thread.current.threadDictionary[key] as? Counts { return counts }
        let counts = Counts()
        Thread.current.threadDictionary[key] = counts
        return counts
    }

    private typealias Block =
        @convention(block) (NSTextCheckingResult?, UInt, UnsafeMutablePointer<ObjCBool>) -> Void
    private typealias Search =
        @convention(c) (NSRegularExpression, Selector, NSString, UInt, NSRange, Block) -> Void

    private static let installed: Bool = {
        let selector = #selector(NSRegularExpression.enumerateMatches(in:options:range:using:))
        guard let method = class_getInstanceMethod(NSRegularExpression.self, selector) else {
            return false
        }
        let original = unsafeBitCast(method_getImplementation(method), to: Search.self)
        let reportProgress = NSRegularExpression.MatchingOptions.reportProgress.rawValue
        let progress = NSRegularExpression.MatchingFlags.progress.rawValue
        let replacement:
            @convention(block) (NSRegularExpression, NSString, UInt, NSRange, Block) -> Void = {
                expression, text, options, range, block in
                let counts = counts()
                counts.characters += range.length
                var reports = 0
                // There is a report for every start position and one for every 10,000 steps.
                defer { counts.backtracking += max(0, reports - range.length) }
                withoutActuallyEscaping(block) { block in
                    let counting: Block = { result, flags, stop in
                        if result == nil, flags & progress != 0 {
                            reports += 1
                            // Only a caller that asked for progress may see it.
                            guard options & reportProgress != 0 else { return }
                        }
                        block(result, flags, stop)
                    }
                    original(expression, selector, text, options | reportProgress, range, counting)
                }
            }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
        return true
    }()
}

extension WorkMeter {
    /// Fails when `work` does more of any kind of work than `limit`, which is about three times what
    /// it does today. Each kind has its own limit: in a sum, the largest would hide the others.
    /// Outside the counting run `work` only runs.
    static func expectWork(
        atMost limit: WorkCount, _ comment: @autoclosure () -> String = "",
        sourceLocation: SourceLocation = #_sourceLocation, _ work: () throws -> Void
    ) rethrows {
        let count = try count(work)
        guard requireCounters(sourceLocation) else { return }
        check(count, atMost: limit, comment(), sourceLocation)
    }

    /// Fails when `work` does more than about twice the steps for `double`, a text of twice the
    /// size of `single`. Work over the rest of the text at every position takes four times as many.
    ///
    /// Each kind of work is compared on its own: a small part that grows with the square would
    /// disappear in the sum.
    ///
    /// Work inside the standard library and Foundation has no counters. `ProcessorTime` looks for
    /// it with a method that other work on the machine cannot make fail by chance.
    ///
    /// With `limit`, `double` may not take more steps than that either, see `expectWork`. Outside the
    /// counting run `double` runs once.
    static func expectLinearGrowth<Input>(
        from single: Input, to double: Input, atMost limit: WorkCount? = nil,
        _ comment: @autoclosure () -> String = "",
        sourceLocation: SourceLocation = #_sourceLocation, _ work: (Input) -> Void
    ) {
        guard isEnforced else {
            _ = requireCounters(sourceLocation)
            work(double)
            return
        }
        // `single` goes first: it then also pays for lazy values, which cannot make growth look
        // larger.
        var time = ProcessorTime()
        var singleCount = WorkCount()
        var doubleCount = WorkCount()
        time.addRound(
            single: { singleCount = count { work(single) } },
            double: { doubleCount = count { work(double) } })
        guard requireCounters(sourceLocation) else { return }
        if let limit {
            check(doubleCount, atMost: limit, comment(), sourceLocation)
        }
        for part in parts {
            // Below the floor, which is less than a millisecond of work, single steps such as a
            // buffer that doubles outweigh how the rest grows.
            guard doubleCount[keyPath: part.count] > part.floor else { continue }
            let growth =
                Double(doubleCount[keyPath: part.count])
                / Double(max(singleCount[keyPath: part.count], 1))
            #expect(
                growth < 2.6,
                "\(part.name) grow \(growth) times: \(singleCount), then \(doubleCount). \(comment())",
                sourceLocation: sourceLocation)
        }
        while time.needsAnotherRound {
            time.addRound(single: { work(single) }, double: { work(double) })
        }
        #expect(
            time.isLinear, "processor time grows faster than the text: \(time). \(comment())",
            sourceLocation: sourceLocation)
    }

    private struct Part {
        let name: String
        let count: KeyPath<WorkCount, Int>
        let floor: Int
    }

    private static var parts: [Part] {
        [
            Part(name: "regions", count: \.regions, floor: 500_000),
            Part(name: "regex characters", count: \.regexCharacters, floor: 20_000),
            Part(name: "regex backtracking steps", count: \.regexBacktracking, floor: 100),
            Part(name: "allocated bytes", count: \.allocatedBytes, floor: 16_000_000),
        ]
    }

    private static func check(
        _ count: WorkCount, atMost limit: WorkCount, _ comment: String,
        _ sourceLocation: SourceLocation
    ) {
        for part in parts {
            let done = count[keyPath: part.count]
            let allowed = limit[keyPath: part.count]
            #expect(
                done <= allowed,
                "\(done) \(part.name), at most \(allowed). All: \(count). \(comment)",
                sourceLocation: sourceLocation)
        }
    }

    /// Whether the counts may be checked. Fails the test if the counting run has no counters,
    /// because it would compare nothing.
    private static func requireCounters(_ sourceLocation: SourceLocation) -> Bool {
        #expect(
            mode != "elsewhere", "Nothing enforces this limit: the suite is missing in the script.",
            sourceLocation: sourceLocation)
        #if !DEBUG
            #expect(
                mode != nil, "An optimized run enforces this limit. Use scripts/test-release.sh.",
                sourceLocation: sourceLocation)
        #endif
        guard isEnforced else { return false }
        let hasCounters = executedRegions() > 0
        #expect(
            hasCounters, "This build has no counters. Use scripts/test-release.sh.",
            sourceLocation: sourceLocation)
        return hasCounters
    }
}

/// Compares the processor time of a text and of one twice its size.
///
/// Other work on the machine can only make a round slower, never faster. So the fastest round of
/// each size gets closer to the true time with every round, and linear work ends below the limit
/// sooner or later. Work that grows with the square stays above it in every round.
struct ProcessorTime: CustomStringConvertible {
    private(set) var single = Duration.seconds(1_000_000)
    private(set) var double = Duration.seconds(1_000_000)
    private(set) var rounds = 0

    static let minimumRounds = 3
    static let maximumRounds = 25
    /// A hang is not measured again.
    static let hangLimit = Duration.seconds(5)

    /// Too little time says nothing: timer and scheduling noise outweigh the work.
    var isLinear: Bool { double <= .milliseconds(20) || double / single < 3 }
    var description: String { "\(single), then \(double) in \(rounds) rounds" }

    mutating func add(single: Duration, double: Duration) {
        self.single = min(self.single, single)
        self.double = min(self.double, double)
        rounds += 1
    }

    var needsAnotherRound: Bool {
        rounds < Self.minimumRounds
            || !isLinear && double < Self.hangLimit && rounds < Self.maximumRounds
    }

    mutating func addRound(single: () -> Void, double: () -> Void) {
        add(single: Self.measure(single), double: Self.measure(double))
    }

    private static func measure(_ body: () -> Void) -> Duration {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        body()
        return .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start))
    }
}

// Only the measured thread writes them, and only a counting process measures. They are globals
// because a C function cannot capture anything.
nonisolated(unsafe) private var allocatedBytes = 0
nonisolated(unsafe) private var measuredThread: pthread_t?

/// Adds up the sizes that one thread asks `malloc` for. The allocator calls the function in its
/// variable `malloc_logger`, which leak checkers use as well, for every allocation.
private enum AllocatedBytes {
    private typealias Logger =
        @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void

    nonisolated(unsafe) private static let logger = dlsym(
        UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger")?
        .assumingMemoryBound(to: Logger?.self)

    static func start() {
        guard WorkMeter.isEnforced, let logger else { return }
        allocatedBytes = 0
        measuredThread = pthread_self()
        logger.pointee = { type, _, second, third, _, _ in
            // 2: allocation, 4: release. Both together: realloc, with the size in the next argument.
            guard type & 2 != 0, pthread_equal(measuredThread, pthread_self()) != 0 else { return }
            allocatedBytes &+= Int(truncatingIfNeeded: type & 4 != 0 ? third : second)
        }
    }

    @discardableResult static func stop() -> Int {
        guard WorkMeter.isEnforced, let logger else { return 0 }
        logger.pointee = nil
        return allocatedBytes
    }
}
