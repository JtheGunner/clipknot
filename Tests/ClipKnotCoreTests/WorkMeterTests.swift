import Foundation
import Testing

@Suite struct WorkMeterTests {
    private static func stepsOfTheSquare(_ count: Int) -> Int {
        var sum = 0
        for outer in 0..<count {
            for inner in outer..<count { sum &+= inner ^ outer }
        }
        return sum
    }

    @Test func theSameWorkGivesTheSameCount() {
        guard WorkMeter.isEnforced else { return }
        let counts = (0..<3).map { _ in WorkMeter.count { _ = Self.stepsOfTheSquare(500) } }

        #expect(counts[0].regions > 100_000)
        #expect(Set(counts.map(\.regions)).count == 1)
    }

    /// Reading JSON allocates all the time but runs no code of this package.
    @Test func allocationsOfAnotherThreadDoNotCount() throws {
        guard WorkMeter.isEnforced else { return }
        let alone = WorkMeter.count { _ = Self.stepsOfTheSquare(500) }
        let json = try JSONEncoder().encode((0..<300_000).map { "text number \($0)" })
        let started = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        Thread {
            started.signal()
            _ = try? JSONSerialization.jsonObject(with: json)
            finished.signal()
        }.start()
        started.wait()

        let next = WorkMeter.count { _ = Self.stepsOfTheSquare(500) }

        #expect(finished.wait(timeout: .now()) == .timedOut, "nothing ran next to the count")
        finished.wait()
        #expect(next == alone)
    }

    @Test func workThatGrowsWithTheSquareIsFound() {
        guard WorkMeter.isEnforced else { return }
        withKnownIssue {
            WorkMeter.expectLinearGrowth(from: 1_000, to: 2_000) { _ = Self.stepsOfTheSquare($0) }
        }
    }

    /// The pattern looks at the rest of the text from every position.
    @Test func backtrackingThatGrowsWithTheSquareIsFound() throws {
        guard WorkMeter.isEnforced else { return }
        let expression = try NSRegularExpression(pattern: "a+b")
        func search(_ count: Int) -> Int {
            let text = String(repeating: "a", count: count)
            return WorkMeter.count {
                _ = expression.numberOfMatches(
                    in: text, range: NSRange(location: 0, length: count))
            }.regexBacktracking
        }

        #expect(Double(search(8_000)) / Double(search(4_000)) > 3)
    }

    /// A limit on the sum would hide more code behind the reports of a regular expression.
    @Test func eachKindOfWorkHasItsOwnLimit() {
        guard WorkMeter.isEnforced else { return }
        var limit = WorkMeter.count { Self.loop(1_000) }
        limit.regexCharacters = 1_000_000_000
        limit.regexBacktracking = 1_000_000_000
        limit.allocatedBytes = 1_000_000_000

        WorkMeter.expectWork(atMost: limit) { Self.loop(1_000) }
        withKnownIssue { WorkMeter.expectWork(atMost: limit) { Self.loop(10_000) } }
    }

    private static func loop(_ passes: Int) {
        var value = 1
        for pass in 0..<passes where pass % 2 == 0 { value = value &* 31 &+ pass }
        withExtendedLifetime(value) {}
    }

    /// The standard library has no counters, but its copies ask for memory.
    @Test func copiesInTheStandardLibraryAreFound() {
        guard WorkMeter.isEnforced else { return }
        withKnownIssue {
            WorkMeter.expectLinearGrowth(from: 4_000, to: 8_000) { count in
                let text = String(repeating: "a", count: count)
                for length in 0..<count { _ = String(text.prefix(length)).lowercased() }
            }
        }
    }

    @Test func aSearchStillFindsItsMatchesWhileItIsCounted() throws {
        let expression = try NSRegularExpression(pattern: "b(c)?")
        let text = "abcab"
        let range = NSRange(location: 0, length: 5)
        var found: [NSRange] = []

        _ = WorkMeter.count {
            found = expression.matches(in: text, range: range).map(\.range)
        }

        #expect(found == [NSRange(location: 1, length: 2), NSRange(location: 4, length: 1)])
        #expect(expression.firstMatch(in: text, range: range)?.range.location == 1)
        #expect(
            expression.stringByReplacingMatches(in: text, range: range, withTemplate: "x") == "axax"
        )
    }

    @Test func aSlowRoundDoesNotHideOrInventGrowth() {
        var linear = ProcessorTime()
        linear.add(single: .milliseconds(50), double: .milliseconds(400))
        #expect(!linear.isLinear)
        linear.add(single: .milliseconds(90), double: .milliseconds(100))
        #expect(linear.isLinear)

        var square = ProcessorTime()
        square.add(single: .milliseconds(50), double: .milliseconds(200))
        square.add(single: .milliseconds(500), double: .milliseconds(210))
        #expect(!square.isLinear)
    }
}
