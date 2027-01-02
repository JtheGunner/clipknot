import ClipKnotWorkCounter
import Darwin
import Foundation
import MachO
import Testing

/// The work a block of code did, as numbers that do not depend on how fast or how busy the machine
/// is. The same input gives the same counts, as long as no other code of this package runs.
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
        if isEnforced { startCountingAllocations() }
        let regionsBefore = executedRegions()
        defer { if isEnforced { stopCountingAllocations() } }
        try work()
        let regions = executedRegions() &- regionsBefore
        let bytes = isEnforced ? Int(clamping: stopCountingAllocations()) : 0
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
            sumOfCounters(counters, count)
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
    /// it, once the counts are fine.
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
        // larger. The comparison of times leaves these runs out, because lazy values would hide growth.
        let singleCount = count { work(single) }
        var doubleCount = WorkCount()
        let firstDouble = ProcessorTime.measure { doubleCount = count { work(double) } }
        guard requireCounters(sourceLocation) else { return }
        var countsAreFine = true
        if let limit {
            countsAreFine = check(doubleCount, atMost: limit, comment(), sourceLocation)
        }
        for part in parts {
            // Below the floor, which is less than a millisecond of work, single steps such as a
            // buffer that doubles outweigh how the rest grows.
            guard doubleCount[keyPath: part.count] > part.floor else { continue }
            let growth =
                Double(doubleCount[keyPath: part.count])
                / Double(max(singleCount[keyPath: part.count], 1))
            countsAreFine = countsAreFine && growth < 2.6
            #expect(
                growth < 2.6,
                "\(part.name) grow \(growth) times: \(singleCount), then \(doubleCount). \(comment())",
                sourceLocation: sourceLocation)
        }
        guard countsAreFine else { return }
        var time = ProcessorTime(firstDouble: firstDouble)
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

    @discardableResult
    private static func check(
        _ count: WorkCount, atMost limit: WorkCount, _ comment: String,
        _ sourceLocation: SourceLocation
    ) -> Bool {
        for part in parts {
            let done = count[keyPath: part.count]
            let allowed = limit[keyPath: part.count]
            #expect(
                done <= allowed,
                "\(done) \(part.name), at most \(allowed). All: \(count). \(comment)",
                sourceLocation: sourceLocation)
        }
        return parts.allSatisfy { count[keyPath: $0.count] <= limit[keyPath: $0.count] }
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

/// Compares the processor time of a text of double size with that of two runs of the single size.
///
/// A virtual machine that the host pauses books the pauses as processor time. A short measurement
/// often fits between two pauses while a longer one never does, so times of different length cannot
/// be compared, however often they are repeated. Both sides of a round therefore take equally long
/// when the work is linear, and take turns in going first. Work that grows with the square makes the
/// double size take twice as long as the two runs; the limit is halfway between.
///
/// Each round only says whether it is above the limit, and the majority decides, which is the
/// median round. How far a round is above does not matter, so a few long stalls of the machine
/// change nothing. The rounds go on until one side leads clearly, and growth needs the larger lead.
/// They end sooner when both sides take about equally long in every one of the first rounds. That
/// can only pass a comparison.
///
/// The result is statistical. It can be wrong when pauses take about a third of the time or more,
/// because they then decide many rounds. `docs/ci-runner.md` lists how often.
struct ProcessorTime: CustomStringConvertible {
    private var singles = Duration.zero
    private var doubles = Duration.zero
    private var fastestDouble: Duration
    private var above = 0
    private var below = 0
    private var flat = 0

    static let limit = 1.5
    /// How many more rounds below the limit than above it pass a comparison.
    static let clearLead = 11
    /// How many more rounds above the limit than below it fail a comparison. On a busy host, pauses of
    /// every length can push more than two of five rounds of linear work above the limit. A lead of
    /// eleven then comes about by chance now and then, one of 22 hardly ever.
    static let growthLead = 22
    /// A round is flat when neither side takes more than this many times as long as the other. That
    /// is about what linear work takes, and a stall of the short side does not look like it.
    static let flatRatio = 1.15
    /// That many rounds are enough when all of them are flat.
    static let flatRounds = 3
    /// Once all rounds would take this long at the fastest time of the double size, the majority
    /// decides without a clear lead.
    static let timeLimit = Duration.seconds(20)
    /// A double size that takes this long every time is a hang. Three rounds on one side decide, so
    /// there are at most five.
    static let hangLimit = Duration.seconds(5)
    /// Too little time says nothing: timer and scheduling noise outweigh the work.
    static let noise = Duration.milliseconds(20)

    /// `firstDouble` is the time of an earlier run of the double size. It does not count in the
    /// comparison, but shows whether the work is too short to compare or hangs.
    init(firstDouble: Duration) { fastestDouble = firstDouble }

    private var isNoise: Bool { fastestDouble <= Self.noise }

    var rounds: Int { above + below }

    var isLinear: Bool { isNoise || below > above }

    var description: String {
        "\(above) of \(rounds) rounds are above the limit of \(Self.limit) times. Together they took "
            + "\(singles) for two runs of the single size and \(doubles) for one of the double size"
    }

    /// `singleTwice` is the time of two runs of the single size, one right after the other.
    mutating func add(singleTwice: Duration, double: Duration) {
        singles += singleTwice
        doubles += double
        fastestDouble = min(fastestDouble, double)
        if double <= singleTwice * Self.flatRatio && singleTwice <= double * Self.flatRatio {
            flat += 1
        }
        if double < singleTwice * Self.limit {
            below += 1
        } else {
            above += 1
        }
    }

    var needsAnotherRound: Bool {
        if isNoise { return false }
        if above == below { return true }
        if fastestDouble >= Self.hangLimit { return max(above, below) < 3 }
        if fastestDouble * rounds >= Self.timeLimit { return false }
        if flat == rounds && rounds >= Self.flatRounds { return false }
        return below - above < Self.clearLead && above - below < Self.growthLead
    }

    mutating func addRound(single: () -> Void, double: () -> Void) {
        let twice = {
            single()
            single()
        }
        if rounds.isMultiple(of: 2) {
            let singleTime = Self.measure(twice)
            add(singleTwice: singleTime, double: Self.measure(double))
        } else {
            let doubleTime = Self.measure(double)
            add(singleTwice: Self.measure(twice), double: doubleTime)
        }
    }

    static func measure(_ body: () -> Void) -> Duration {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        body()
        return .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start))
    }
}
