/// The short names with a number at the end that a text holds: `disk57`, `p256`, `Field3`. Many of
/// them side by side are a list of things. A password of that form stands alone.
struct SecretNumberedNames {
    typealias Value = Slice<UnsafeBufferPointer<UInt8>>

    /// So many different names make a list.
    static let longList = 8
    private static let longestName = 24

    /// How many different ones the text holds. Counting stops at `longList`.
    private var all: Set<[UInt8]> = []
    /// The same for those behind one name, such as `token: "`.
    private var byName: [[UInt8]: Set<[UInt8]>] = [:]

    init(_ bytes: UnsafeBufferPointer<UInt8>) {
        let surroundings = SecretSurroundings(bytes: bytes)
        var index = 0
        while index < bytes.count {
            guard ASCIISet.word.contains(bytes[index]) else {
                index += 1
                continue
            }
            let start = index
            while index < bytes.count, ASCIISet.word.contains(bytes[index]) { index += 1 }
            guard Self.isNumbered(bytes[start..<index]) else { continue }
            let value = Array(bytes[start..<index])
            if all.count < Self.longList { all.insert(value) }
            let name = Self.column(surroundings.plainName(before: start))
            if !name.isEmpty, byName[name, default: []].count < Self.longList {
                byName[name, default: []].insert(value)
            }
        }
    }

    /// Whether the text lists many of them, behind any name.
    var isList: Bool { all.count >= Self.longList }

    /// Whether many of them stand behind `name`.
    func isList(behind name: [UInt8]) -> Bool {
        byName[Self.column(name)]?.count ?? 0 >= Self.longList
    }

    /// `token1`, `token2` and so on are one column.
    private static func column(_ name: [UInt8]) -> [UInt8] {
        Array(name.reversed().drop(while: ASCIISet.decimal.contains).reversed())
    }

    /// Letters and then up to three digits.
    static func isNumbered(_ value: Value) -> Bool {
        guard value.count <= longestName, let first = value.first,
            ASCIISet.letters.contains(first) || first == UInt8(ascii: "_")
        else { return false }
        let name = value.prefix { ASCIISet.letters.contains($0) || $0 == UInt8(ascii: "_") }
        let number = value.dropFirst(name.count)
        guard 1...3 ~= number.count, number.allSatisfy(ASCIISet.decimal.contains) else {
            return false
        }
        // `VkaGWyMYhJgKM6` and `qzvxkwtjh4` come from a generator.
        let capitals = name.filter { (0x41...0x5A).contains($0) }.count
        return (capitals * 3 <= name.count || capitals == name.count || name.count <= 3)
            && (name.count <= 6 || SecretRandomness(name).wordShare >= 0.4)
    }
}
