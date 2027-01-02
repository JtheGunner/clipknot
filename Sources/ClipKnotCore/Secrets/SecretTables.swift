/// Reads the column of a table whose header names a credential: Markdown, the output of a
/// database, CSV with commas, semicolons or tabs, and columns lined up with blanks.
struct SecretTable {
    typealias Bytes = UnsafeBufferPointer<UInt8>

    let bytes: Bytes

    /// The values of the columns that hold credentials.
    private(set) var values: [Range<Int>] = []
    /// Where the last row ends.
    private(set) var end: Int

    private static let longestHeader = 1_000
    private static let longestRow = 4_096
    private static let separators: [UInt8] = [
        UInt8(ascii: "|"), 0x09, UInt8(ascii: ";"), UInt8(ascii: ","),
    ]

    private struct Column {
        let index: Int
        /// Where the header starts and ends, in characters: aligned columns have no separator.
        let place: Range<Int>
        let cue: SecretPasswordShape.Cue
    }

    /// The table whose header is the line that starts at `start`; nil if that line is none.
    init?(_ bytes: Bytes, headerAt start: Int) {
        self.bytes = bytes
        end = start
        // Code and assignments are left at their first bracket or operator.
        guard let line = line(from: start, longest: Self.longestHeader, isHeader: true),
            line.upperBound < bytes.count
        else { return nil }
        let separator = Self.separators.first(where: bytes[line].contains)
        var header = cells(of: line, separator: separator)
        // `|| System || Passwort ||`: a wiki doubles the lines around a header.
        if separator == UInt8(ascii: "|"), bytes[line].starts(with: "||".utf8) {
            header = [header[0]] + header.dropFirst(2).filter { !$0.isEmpty } + [header[0]]
        }
        guard header.count > 1 else { return nil }
        var columns: [Column] = []
        // `"url","username","password"`
        for (index, cell) in header.enumerated() {
            let isQuoted =
                cell.count > 2 && bytes[cell.lowerBound] == UInt8(ascii: "\"")
                && bytes[cell.upperBound - 1] == UInt8(ascii: "\"")
            if isQuoted { header[index] = cell.lowerBound + 1..<cell.upperBound - 1 }
        }
        for (index, cell) in header.enumerated() {
            guard cell.count <= 48 else { return nil }
            if let cue = Self.cue(of: cell, in: bytes) {
                let place = places(of: [cell], in: line)[0]
                columns.append(Column(index: index, place: place, cue: cue))
            }
        }
        guard !columns.isEmpty else { return nil }
        readRows(from: line.upperBound + 1, separator: separator, header: header, columns)
    }

    static func cue(of cell: Range<Int>, in bytes: Bytes) -> SecretPasswordShape.Cue? {
        if bytes[cell].elementsEqual("Zugang".utf8) { return .login }
        if ["PIN", "PUK", "Pin", "Puk"].contains(where: { bytes[cell].elementsEqual($0.utf8) }) {
            return .code
        }
        guard !cell.isEmpty, NameWords(bytes[cell]).strength() > .none,
            bytes[cell].split(separator: 0x20).count <= 4
        else {
            // The scan does not know `Schlüssel` and `PW` as parts of names.
            return cell.isEmpty ? nil : SecretProse.cue(named: cell, in: bytes)
        }
        return SecretProse.cue(named: cell, in: bytes)
            ?? (NameWords(bytes[cell]).endsWithPass ? .password : nil)
    }

    private mutating func readRows(
        from start: Int, separator: UInt8?, header: [Range<Int>], _ columns: [Column]
    ) {
        var next = start
        while let row = line(from: next, longest: Self.longestRow) {
            guard !row.isEmpty else { return }
            next = row.upperBound + 1
            if bytes[row].allSatisfy({ "|-+:= \t\r".utf8.contains($0) }) {
                guard bytes[row].contains(where: { $0 > 0x20 }) else { return }
                end = row.upperBound
                continue
            }
            let cells = cells(of: row, separator: separator)
            // Without a separator only the place tells the columns apart.
            guard separator == nil ? cells.count > 1 : cells.count == header.count else { return }
            let places = separator == nil ? places(of: cells, in: row) : []
            for column in columns {
                let cell =
                    separator != nil
                    ? cells[column.index]
                    : places.firstIndex { $0.overlaps(column.place) }.map { cells[$0] }
                if let cell,
                    let value = Self.value(
                        in: cell, named: header[column.index], cue: column.cue, bytes: bytes)
                {
                    values.append(value)
                }
            }
            end = row.upperBound
            if next >= bytes.count { return }
        }
    }

    /// The first word of a cell, without the quotes or marks around it.
    static func value(
        in cell: Range<Int>, named name: Range<Int>, cue: SecretPasswordShape.Cue, bytes: Bytes
    ) -> Range<Int>? {
        var start = cell.lowerBound
        while start < cell.upperBound, "\"'`*".utf8.contains(bytes[start]) { start += 1 }
        var end = start
        while end < cell.upperBound, bytes[end] > 0x20, !"\"'`".utf8.contains(bytes[end]) {
            end += 1
        }
        // `**value**`, but the star of `"value*"` belongs to the password.
        while end > start, start > cell.lowerBound, bytes[start - 1] == UInt8(ascii: "*"),
            bytes[end - 1] == UInt8(ascii: "*")
        {
            end -= 1
        }
        let word = bytes[start..<end]
        let isAlone = bytes[end..<cell.upperBound].allSatisfy { "\"'`* ".utf8.contains($0) }
        // A column `Zugang` holds nothing but what gives access.
        return SecretPasswordShape.fits(word, cue == .login ? .password : cue)
            || cue == .password && isAlone && SecretPasswordShape.isLabelled(word)
            || cue == .key && isAlone && NameWords(bytes[name]).strength() == .strong
                && (isHexKey(word) || SecretPasswordShape.isUnmistakable(word))
            ? start..<end : nil
    }

    /// 20 hexadecimal digits or more: a key where a name says so, else a digest or an ID.
    static func isHexKey(_ word: Slice<Bytes>) -> Bool {
        let randomness = SecretRandomness(word)
        return word.count >= 20 && word.count <= 128 && randomness.isHex && randomness.symbols == 0
            && randomness.digits > 3 && randomness.letters > 3 && randomness.bits >= 50
            && !SecretCodeShape.isSequence(word)
    }

    // MARK: - Lines and cells

    private static let codeMarks = ASCIISet("(){}=\\$")

    private func line(from start: Int, longest: Int, isHeader: Bool = false) -> Range<Int>? {
        guard start < bytes.count else { return nil }
        let limit = min(bytes.count, start + longest)
        var end = start
        while end < limit, bytes[end] != 0x0A {
            if isHeader, Self.codeMarks.contains(bytes[end]) { return nil }
            end += 1
        }
        guard end == bytes.count || bytes[end] == 0x0A else { return nil }
        return start..<end
    }

    private func cells(of line: Range<Int>, separator: UInt8?) -> [Range<Int>] {
        var cells: [Range<Int>] = []
        var start = line.lowerBound
        var index = start
        var isQuoted = false
        while index < line.upperBound {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\""), separator != UInt8(ascii: "|") {
                isQuoted.toggle()
            } else if !isQuoted {
                if let separator, byte == separator {
                    cells.append(trimmed(start..<index))
                    start = index + 1
                } else if separator == nil, byte == 0x20, index + 1 < line.upperBound,
                    bytes[index + 1] == 0x20
                {
                    let cell = trimmed(start..<index)
                    if !cell.isEmpty { cells.append(cell) }
                    start = index + 1
                }
            }
            index += 1
        }
        let last = trimmed(start..<line.upperBound)
        if separator != nil || !last.isEmpty { cells.append(last) }
        return cells
    }

    private func trimmed(_ range: Range<Int>) -> Range<Int> {
        var start = range.lowerBound
        var end = range.upperBound
        while start < end, bytes[start] <= 0x20 { start += 1 }
        while end > start, bytes[end - 1] <= 0x20 { end -= 1 }
        return start..<end
    }

    /// The places of the cells in their line, counted in characters. The cells are in order.
    private func places(of cells: [Range<Int>], in line: Range<Int>) -> [Range<Int>] {
        var index = line.lowerBound
        var characters = 0
        func count(to end: Int) -> Int {
            while index < end {
                if bytes[index] & 0xC0 != 0x80 { characters += 1 }
                index += 1
            }
            return characters
        }
        return cells.map { cell in
            let start = count(to: cell.lowerBound)
            return start..<count(to: cell.upperBound)
        }
    }
}
