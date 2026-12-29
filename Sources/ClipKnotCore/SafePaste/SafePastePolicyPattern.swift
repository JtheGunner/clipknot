import Foundation

/// A regular expression from a policy, matched in a time that grows with the text only.
///
/// `NSRegularExpression` backtracks and cannot be stopped: one careless pattern such as `(a+)+b`
/// would freeze every paste of a whole company. This matcher follows all readings at once
/// instead. What cannot be done that way (look-around, back references) is refused, not ignored.
/// It is also the same on every platform.
///
/// Known: characters, `.`, `[…]`, `\d \w \s \D \W \S`, `\b`, `^`, `$`, `(…)`, `(?:…)`, `|`,
/// `* + ? {n} {n,} {n,m}`, and `(?i)` at the start. Of several readings the longest wins.
public struct SafePastePolicyPattern: Sendable, Equatable {
    public static let maximumLength = 500
    /// Shorter matches would turn ordinary text into placeholders.
    static let minimumMatch = 4
    private static let maximumNodes = 4_000
    private static let maximumDepth = 20
    private static let maximumRepeat = 1_000

    public let text: String
    private let nodes: [Node]
    private let start: Int
    /// What a match can begin with.
    private let first: CharacterClass

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text }

    public init(_ text: String) throws {
        guard text.utf8.count <= Self.maximumLength else {
            throw SafePastePolicyError("", "longer than \(Self.maximumLength) bytes")
        }
        var parser = Parser(text)
        let tree = try parser.parse()
        guard tree.minimumLength >= Self.minimumMatch else {
            throw SafePastePolicyError(
                "", "can match fewer than \(Self.minimumMatch) characters")
        }
        var compiler = Compiler()
        let accept = try compiler.append(.accept)
        start = try compiler.build(tree, next: accept)
        nodes = compiler.nodes
        self.text = text
        var first = CharacterClass()
        var seen = Set<Int>()
        var stack = [start]
        while let index = stack.popLast() {
            guard seen.insert(index).inserted else { continue }
            switch nodes[index] {
            case .one(let characters, _): first.alternatives.append(characters)
            case .split(let targets): stack += targets
            case .assert(_, let next): stack.append(next)
            case .accept: break
            }
        }
        self.first = first
    }

    // MARK: - The machine

    private enum Node: Sendable {
        case one(CharacterClass, next: Int)
        case split([Int])
        case assert(Assertion, next: Int)
        case accept
    }

    private enum Assertion: Sendable {
        case wordBoundary
        case lineStart
        case lineEnd
    }

    private struct CharacterClass: Sendable {
        /// Bits of the ASCII characters.
        var low: UInt64 = 0
        var high: UInt64 = 0
        var ranges: [ClosedRange<UInt32>] = []
        var hasLetters = false
        var hasSpaces = false
        var isNegated = false
        var ignoresCase = false
        /// Only for `first`: any of these.
        var alternatives: [CharacterClass] = []

        mutating func insert(_ range: ClosedRange<UInt32>) {
            for value in range.clamped(to: 0...127) where range.contains(value) {
                if value < 64 { low |= 1 << UInt64(value) } else { high |= 1 << UInt64(value - 64) }
            }
            if range.upperBound > 127 {
                ranges.append(max(range.lowerBound, 128)...range.upperBound)
            }
        }

        mutating func insertDigits() { insert(0x30...0x39) }
        mutating func insertWord() {
            insertDigits()
            insert(0x41...0x5A)
            insert(0x61...0x7A)
            insert(0x5F...0x5F)
            hasLetters = true
        }
        mutating func insertSpaces() {
            insert(0x09...0x0D)
            insert(0x20...0x20)
            hasSpaces = true
        }

        /// Ends the building: folds the case and negates.
        mutating func finish(isNegated: Bool, ignoresCase: Bool) {
            if ignoresCase {
                let upper: UInt64 = 0x07FF_FFFE
                high |= (high & upper) << 32 | (high >> 32) & upper
            }
            if isNegated {
                low = ~low
                high = ~high
            }
            self.isNegated = isNegated
            self.ignoresCase = ignoresCase
        }

        func contains(_ scalar: Unicode.Scalar) -> Bool {
            if !alternatives.isEmpty { return alternatives.contains { $0.contains(scalar) } }
            let value = scalar.value
            if value < 64 { return low >> UInt64(value) & 1 == 1 }
            if value < 128 { return high >> UInt64(value - 64) & 1 == 1 }
            return isNegated != holds(scalar)
        }

        private func holds(_ scalar: Unicode.Scalar) -> Bool {
            let properties = scalar.properties
            if hasLetters, SafePastePolicyPattern.isWord(scalar) { return true }
            if hasSpaces, properties.isWhitespace { return true }
            func isListed(_ value: UInt32) -> Bool { ranges.contains { $0.contains(value) } }
            guard !ranges.isEmpty else { return false }
            if isListed(scalar.value) { return true }
            guard ignoresCase else { return false }
            return [properties.lowercaseMapping, properties.uppercaseMapping].contains {
                $0.unicodeScalars.count == 1 && isListed($0.unicodeScalars.first!.value)
            }
        }
    }

    private static func isWord(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        guard value >= 128 else {
            return (0x30...0x39).contains(value) || (0x61...0x7A).contains(value | 0x20)
                || value == 0x5F
        }
        return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    // MARK: - Matching

    /// What all patterns together may do in one text. Only a pattern made to be slow gets there.
    private static func work(for count: Int) -> Int { 20_000_000 + 200 * count }

    /// What the patterns find, by position in the text for each. If the work runs out, the rest of
    /// the text counts as found: slow must not mean unprotected.
    static func findings(
        of patterns: [SafePastePolicy.OwnPattern], in text: String,
        allowedHashes: Set<String> = [], work limit: Int? = nil
    ) -> [SafePasteFinding] {
        let scalars = Array(text.unicodeScalars)
        var work = limit ?? work(for: scalars.count)
        var found: [(range: Range<Int>, label: String)] = []
        for own in patterns {
            var cursor = 0
            while let range = own.pattern.firstMatch(in: scalars, from: cursor, work: &work) {
                found.append((range, own.label))
                cursor = range.upperBound
            }
        }
        guard !found.isEmpty else { return [] }
        let indices = Array(text.unicodeScalars.indices) + [text.endIndex]
        return found.compactMap { range, label in
            let range = indices[range.lowerBound]..<indices[range.upperBound]
            if !allowedHashes.isEmpty,
                allowedHashes.contains(ContentHashing.exactHash(String(text[range])))
            {
                return nil
            }
            return SafePasteFinding(range: range, label: label)
        }
    }

    /// The leftmost match, and of those the longest.
    private func firstMatch(in text: [Unicode.Scalar], from cursor: Int, work: inout Int)
        -> Range<Int>?
    {
        // Threads stay ordered by where they began, so the first to reach a node is the best one.
        var threads: [(node: Int, start: Int)] = []
        var next: [(node: Int, start: Int)] = []
        var marks = [Int](repeating: -1, count: nodes.count)
        var stack: [Int] = []
        var best: Range<Int>?

        func add(
            _ node: Int, start: Int, at position: Int, to list: inout [(node: Int, start: Int)]
        ) {
            stack.append(node)
            while let index = stack.popLast() {
                guard marks[index] != position else { continue }
                marks[index] = position
                work -= 1
                switch nodes[index] {
                case .one: list.append((index, start))
                case .split(let targets): stack += targets
                case .assert(let assertion, let next):
                    if Self.holds(assertion, in: text, at: position) { stack.append(next) }
                case .accept:
                    if best.map({ start <= $0.lowerBound }) ?? true { best = start..<position }
                }
            }
        }

        var position = cursor
        while position < text.count {
            let scalar = text[position]
            if best == nil, first.contains(scalar) {
                add(start, start: position, at: position, to: &threads)
            }
            work -= 1
            next.removeAll(keepingCapacity: true)
            for thread in threads {
                if let best, thread.start > best.lowerBound { break }
                work -= 1
                guard case .one(let characters, let target) = nodes[thread.node],
                    characters.contains(scalar)
                else { continue }
                add(target, start: thread.start, at: position + 1, to: &next)
            }
            guard work > 0 else {
                return (threads.first?.start ?? best?.lowerBound ?? position)..<text.count
            }
            swap(&threads, &next)
            position += 1
            if threads.isEmpty, best != nil { break }
        }
        return best
    }

    private static func holds(
        _ assertion: Assertion, in text: [Unicode.Scalar], at position: Int
    ) -> Bool {
        let before = position > 0 ? text[position - 1] : nil
        let after = position < text.count ? text[position] : nil
        switch assertion {
        case .wordBoundary: return (before.map(isWord) ?? false) != (after.map(isWord) ?? false)
        case .lineStart: return before == nil || before == "\n" || before == "\r"
        case .lineEnd: return after == nil || after == "\n" || after == "\r"
        }
    }

    // MARK: - Reading a pattern

    private indirect enum Tree {
        case one(CharacterClass)
        case assert(Assertion)
        case sequence([Tree])
        case choice([Tree])
        case repeated(Tree, minimum: Int, maximum: Int?)

        var minimumLength: Int {
            switch self {
            case .one: 1
            case .assert: 0
            case .sequence(let parts): min(parts.reduce(0) { $0 + $1.minimumLength }, 10_000)
            case .choice(let parts): parts.map(\.minimumLength).min() ?? 0
            case .repeated(let part, let minimum, _): min(part.minimumLength * minimum, 10_000)
            }
        }
    }

    private struct Compiler {
        var nodes: [Node] = []
        private var steps = 0

        mutating func append(_ node: Node) throws -> Int {
            guard nodes.count < maximumNodes else {
                throw SafePastePolicyError("", "too large, use smaller repetitions")
            }
            nodes.append(node)
            return nodes.count - 1
        }

        /// The node the tree begins with; it continues at `next`.
        mutating func build(_ tree: Tree, next: Int) throws -> Int {
            // Repeating nothing makes no nodes, but takes time as well.
            steps += 1
            guard steps < maximumNodes * 4 else {
                throw SafePastePolicyError("", "too large, use smaller repetitions")
            }
            switch tree {
            case .one(let characters): return try append(.one(characters, next: next))
            case .assert(let assertion): return try append(.assert(assertion, next: next))
            case .sequence(let parts):
                return try parts.reversed().reduce(next) { try build($1, next: $0) }
            case .choice(let parts):
                return try append(.split(parts.map { try build($0, next: next) }))
            case .repeated(let part, let minimum, let maximum):
                var entry = next
                if let maximum {
                    for _ in minimum..<maximum {
                        entry = try append(.split([build(part, next: entry), next]))
                    }
                } else {
                    entry = try append(.split([]))
                    nodes[entry] = .split([try build(part, next: entry), next])
                }
                for _ in 0..<minimum { entry = try build(part, next: entry) }
                return entry
            }
        }
    }

    private struct Parser {
        private let scalars: [Unicode.Scalar]
        private var position = 0
        private var ignoresCase = false
        private var depth = 0

        init(_ text: String) { scalars = Array(text.unicodeScalars) }

        private var current: Unicode.Scalar? {
            position < scalars.count ? scalars[position] : nil
        }

        private func problem(_ text: String) -> SafePastePolicyError {
            SafePastePolicyError("", "\(text) (at character \(position + 1))")
        }

        private mutating func skip(_ text: String) -> Bool {
            let wanted = Array(text.unicodeScalars)
            guard scalars[position...].starts(with: wanted) else { return false }
            position += wanted.count
            return true
        }

        mutating func parse() throws -> Tree {
            ignoresCase = skip("(?i)")
            let tree = try choice()
            guard current == nil else { throw problem("')' without '('") }
            return tree
        }

        private mutating func choice() throws -> Tree {
            depth += 1
            defer { depth -= 1 }
            guard depth <= maximumDepth else { throw problem("nested too deeply") }
            var parts = [try sequence()]
            while skip("|") { parts.append(try sequence()) }
            return parts.count == 1 ? parts[0] : .choice(parts)
        }

        private mutating func sequence() throws -> Tree {
            var parts: [Tree] = []
            while let scalar = current, scalar != "|", scalar != ")" {
                parts.append(try repetition(of: atom()))
            }
            return .sequence(parts)
        }

        private mutating func atom() throws -> Tree {
            let scalar = scalars[position]
            position += 1
            switch scalar {
            case "(":
                if !skip("?:"), current == "?" {
                    throw problem("look-around, named groups and options are not supported")
                }
                let tree = try choice()
                guard skip(")") else { throw problem("'(' without ')'") }
                return tree
            case "[": return .one(try bracket())
            case "^": return .assert(.lineStart)
            case "$": return .assert(.lineEnd)
            case ".":
                var characters = CharacterClass()
                characters.insert(0x0A...0x0A)
                characters.insert(0x0D...0x0D)
                characters.finish(isNegated: true, ignoresCase: false)
                return .one(characters)
            case "*", "+", "?", "{", "}", "]":
                position -= 1
                throw problem("'\(scalar)' has to be written as '\\\(scalar)' here")
            case "\\":
                if skip("b") { return .assert(.wordBoundary) }
                var characters = CharacterClass()
                let negated = current.map { "DWS".unicodeScalars.contains($0) } ?? false
                if let value = try escape(into: &characters) { characters.insert(value...value) }
                characters.finish(isNegated: negated, ignoresCase: ignoresCase)
                return .one(characters)
            default:
                var characters = CharacterClass()
                characters.insert(scalar.value...scalar.value)
                characters.finish(isNegated: false, ignoresCase: ignoresCase)
                return .one(characters)
            }
        }

        /// What follows a backslash: a kind of character, or the value of a single one.
        private mutating func escape(into characters: inout CharacterClass) throws -> UInt32? {
            guard let scalar = current else { throw problem("nothing follows '\\'") }
            switch scalar {
            case "d", "D": characters.insertDigits()
            case "w", "W": characters.insertWord()
            case "s", "S": characters.insertSpaces()
            case "t", "n", "r":
                position += 1
                return scalar == "t" ? 0x09 : scalar == "n" ? 0x0A : 0x0D
            case _ where scalar.isASCII && isWord(scalar) && scalar != "_":
                throw problem("'\\\(scalar)' is not supported")
            default:
                position += 1
                return scalar.value
            }
            position += 1
            return nil
        }

        private mutating func bracket() throws -> CharacterClass {
            var characters = CharacterClass()
            let isNegated = skip("^")
            var isFirst = true
            while let scalar = current, isFirst || scalar != "]" {
                isFirst = false
                guard let lower = try member(into: &characters) else { continue }
                guard current == "-", position + 1 < scalars.count, scalars[position + 1] != "]"
                else {
                    characters.insert(lower...lower)
                    continue
                }
                position += 1
                guard let upper = try member(into: &characters), upper >= lower else {
                    throw problem("range in the wrong order")
                }
                characters.insert(lower...upper)
            }
            guard skip("]") else { throw problem("'[' without ']'") }
            characters.finish(isNegated: isNegated, ignoresCase: ignoresCase)
            return characters
        }

        private mutating func member(into characters: inout CharacterClass) throws -> UInt32? {
            let scalar = scalars[position]
            // Other languages read `[[:alpha:]]` and `[a&&b]` as something else than they say.
            if scalar == "[" { throw problem("'[' has to be written as '\\[' here") }
            position += 1
            guard scalar == "\\" else { return scalar.value }
            if let kind = current, "DWSb".unicodeScalars.contains(kind) {
                throw problem("'\\\(kind)' is not supported inside '[…]'")
            }
            return try escape(into: &characters)
        }

        private mutating func repetition(of tree: Tree) throws -> Tree {
            let minimum: Int
            let maximum: Int?
            if skip("*") {
                (minimum, maximum) = (0, nil)
            } else if skip("+") {
                (minimum, maximum) = (1, nil)
            } else if skip("?") {
                (minimum, maximum) = (0, 1)
            } else if skip("{") {
                guard let lower = number() else { throw problem("a number is expected") }
                minimum = lower
                maximum = skip(",") ? number() : lower
                guard skip("}") else { throw problem("'}' is expected") }
                guard minimum <= maximumRepeat, maximum ?? 1 <= maximumRepeat, maximum ?? 1 > 0,
                    minimum <= maximum ?? minimum
                else { throw problem("repetitions must be from 1 to \(maximumRepeat)") }
            } else {
                return tree
            }
            if case .assert = tree { throw problem("nothing to repeat") }
            if let scalar = current, "*+?{".unicodeScalars.contains(scalar) {
                throw problem("'\(scalar)' after a repetition is not supported")
            }
            return .repeated(tree, minimum: minimum, maximum: maximum)
        }

        private mutating func number() -> Int? {
            var digits = ""
            while let scalar = current, ("0"..."9").contains(scalar), digits.count < 6 {
                digits.unicodeScalars.append(scalar)
                position += 1
            }
            return Int(digits)
        }
    }
}
