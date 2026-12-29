/// The short names with a number that a text holds: `disk57`, `p256`, `field-629`, `Uint8List2`.
/// Many of them side by side are a list of things. A password of that form stands alone.
struct SecretNumberedNames {
    typealias Value = Slice<UnsafeBufferPointer<UInt8>>

    /// So many different names make a list.
    static let longList = 8
    private static let longestName = 24

    /// The different values behind one name, such as `token: "`: those with a number and all.
    private struct Column {
        var numbered: Set<[UInt8]> = []
        var others: Set<[UInt8]> = []
        /// The last number, and how often one followed that is greater by one.
        var last = -1
        var steps = 0
    }

    /// Counting stops at `longList`.
    private var all: Set<[UInt8]> = []
    private var columns: [[UInt8]: Column] = [:]

    init(_ bytes: UnsafeBufferPointer<UInt8>) {
        let surroundings = SecretSurroundings(bytes: bytes)
        var index = 0
        while index < bytes.count {
            guard Self.isPart(bytes[index]) else {
                index += 1
                continue
            }
            let start = index
            while index < bytes.count, Self.isPart(bytes[index]) { index += 1 }
            let value = bytes[start..<index]
            let isNumbered = Self.isNumbered(value)
            guard
                isNumbered
                    || value.count >= 4 && start > 0 && "\"'= :".utf8.contains(bytes[start - 1])
            else { continue }
            let name = Self.column(surroundings.plainName(before: start))
            if isNumbered {
                if all.count < Self.longList, Self.endsWithNumber(value) {
                    all.insert(Array(value))
                }
                if !name.isEmpty, columns[name]?.numbered.count ?? 0 < Self.longList * 8 {
                    let number = Self.number(value)
                    let last = columns[name]?.last ?? -1
                    if last >= 0, number == last + 1 { columns[name]?.steps += 1 }
                    columns[name, default: Column()].last = number
                    columns[name, default: Column()].numbered.insert(Array(value))
                }
            } else if !name.isEmpty, columns[name]?.others.count ?? 0 < Self.longList * 8 {
                columns[name, default: Column()].others.insert(Array(value.prefix(64)))
            }
        }
    }

    /// Whether the text lists many that end with the number, behind any name.
    var isList: Bool { all.count >= Self.longList }

    /// Whether many of them stand behind `name`. Where most values have another form, somebody
    /// lists passwords. With `thatCounts`, most numbers have to follow the one before.
    func isList(behind name: [UInt8], thatCounts: Bool) -> Bool {
        guard let column = columns[Self.column(name)] else { return false }
        return column.numbered.count >= Self.longList
            && column.numbered.count >= column.others.count
            && (!thatCounts || column.steps * 2 >= column.numbered.count)
    }

    /// The last number in the value.
    private static func number(_ value: Value) -> Int {
        guard let end = value.lastIndex(where: ASCIISet.decimal.contains) else { return -1 }
        let front = value[value.startIndex...end]
        let start = front.lastIndex { !ASCIISet.decimal.contains($0) } ?? front.startIndex
        return front[start...].reduce(0) {
            ASCIISet.decimal.contains($1) ? $0 * 10 + Int($1 & 0x0F) : $0
        }
    }

    private static func isPart(_ byte: UInt8) -> Bool {
        ASCIISet.word.contains(byte) || byte == UInt8(ascii: "-")
    }

    /// `token1`, `token.2` and so on are one column.
    private static func column(_ name: [UInt8]) -> [UInt8] {
        Array(
            name.reversed().drop {
                ASCIISet.decimal.contains($0) || $0 == UInt8(ascii: ".")
            }.reversed())
    }

    /// `disk57`, the plainest form: one word and its number.
    static func endsWithNumber(_ value: Value) -> Bool {
        let rest = value.drop { ASCIISet.letters.contains($0) || "_-".utf8.contains($0) }
        return isNumbered(value) && rest.allSatisfy(ASCIISet.decimal.contains)
    }

    /// Words with one to three small numbers between or behind them. A year counts as small.
    static func isNumbered(_ value: Value) -> Bool {
        guard 2...longestName ~= value.count, let first = value.first,
            ASCIISet.letters.contains(first) || first == UInt8(ascii: "_"),
            value.allSatisfy(isPart)
        else { return false }
        let numbers = value.split { !ASCIISet.decimal.contains($0) }
        guard 1...3 ~= numbers.count,
            numbers.allSatisfy({
                $0.count <= 3
                    || $0.count == 4 && ($0.starts(with: "19".utf8) || $0.starts(with: "20".utf8))
            })
        else { return false }
        let words = value.split { !ASCIISet.letters.contains($0) }
        guard words.count == 1 || words.allSatisfy({ $0.count >= 3 }) else { return false }
        // `TzbHWxNYkQgRD4` and `qzvxkwtjh4` come from a generator.
        return words.allSatisfy { word in
            let capitals = word.filter { (0x41...0x5A).contains($0) }.count
            return (capitals * 3 <= word.count || capitals == word.count || word.count <= 3)
                && (word.count <= 6 || SecretRandomness(word).wordShare >= 0.4)
        }
    }
}
