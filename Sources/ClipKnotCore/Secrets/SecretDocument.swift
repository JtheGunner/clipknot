/// What kind of text a document is. Source code and manuals are full of passwords someone made up
/// for a test or an example; a file of settings or a note holds the real ones.
struct SecretDocument {
    /// Source code of a file, or of a test.
    private(set) var isCode = false
    /// A manual: text with blocks of code in it.
    private(set) var isManual = false
    /// Long enough to be a file and not the snippet someone copied from it.
    let isLong: Bool

    private static let shortest = 2_000
    /// A short text has to show clearly that it is a test before it is judged as a file.
    private static let shortestTest = 500
    /// Beyond this many lines nothing changes any more.
    private static let longestLook = 2_000

    init(_ bytes: UnsafeBufferPointer<UInt8>) {
        isLong = bytes.count >= Self.shortest
        guard bytes.count >= Self.shortestTest else { return }
        var lines = 0
        var statements = 0
        var fences = 0
        var tags = 0
        var checks = 0
        var entries = 0
        var start = 0
        var looked = 0
        while start < bytes.count, looked < Self.longestLook {
            looked += 1
            var end = start
            while end < bytes.count, bytes[end] != 0x0A { end += 1 }
            var line = bytes[start..<end].drop { $0 == 0x20 || $0 == 0x09 }
            if let last = bytes[start..<end].last(where: { $0 > 0x20 }), ",;".utf8.contains(last) {
                entries += 1
            }
            start = end + 1
            // What someone typed at the prompt of Python.
            if line.starts(with: ">>> ".utf8) {
                fences += 1
                statements += 1
            }
            let isComment = line.first.map { "/*#".utf8.contains($0) } ?? false
            // Doc comments show code as well.
            while let first = line.first, "/*!#>".utf8.contains(first),
                line.dropFirst().first.map({ " /*!#>".utf8.contains($0) }) ?? false
            {
                line = line.dropFirst()
            }
            line = line.drop { $0 == 0x20 }
            guard let first = line.first else { continue }
            if !isComment { lines += 1 }
            if Self.fences.contains(where: line.starts) { fences += 1 }
            if Self.checks.contains(where: line.starts) { checks += 1 }
            if first == UInt8(ascii: "<") { tags += 1 }
            if ASCIISet.lowercase.contains(first) || first == UInt8(ascii: "@"),
                Self.isStatement(line)
            {
                statements += 1
            }
        }
        guard isLong else {
            isCode = checks >= 2 && statements >= 5
            return
        }
        isManual = fences >= 2
        isCode =
            statements >= 4 && statements * 25 >= lines || tags * 2 > lines
            // `export const names = [` and then nothing but entries, or a packed file. Data alone
            // has no statement.
            || statements >= 1 && entries * 2 > lines
            || bytes.count > lines * 500 && Self.isPacked(bytes)
    }

    /// Whether a text of a few very long lines is a program. Data has no functions.
    private static func isPacked(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let head = bytes.prefix(8_000)
        let marks = ["function(", "function ", ")=>{", "import{", "return "].map { Array($0.utf8) }
        return head.indices.contains { index in
            "f)ir".utf8.contains(head[index])
                && marks.contains { head[index...].starts(with: $0) }
        }
    }

    private static let fences = [
        "```", "~~~", ".. code", ".. literalinclude", ".. prompt", "[source",
    ]
    .map { Array($0.utf8) }
    /// How the lines of a test start.
    private static let checks = [
        "assert", "expect(", "expect ", "it(", "it \"", "it '", "describe", "@Test", "func Test",
        "def test", "#[test]", "require.", "t.Run", "test(", "self.assert", "public function test",
        "context ", "should",
    ]
    .map { Array($0.utf8) }
    private static let keywords = Set(
        ("import from package use using namespace include require module class interface struct enum "
            + "trait impl extension protocol def func fn fun function pub public private protected "
            + "internal static final const let var val return if else elif elsif unless for foreach "
            + "while switch case match try except catch throw raise assert yield await async export "
            + "describe it test expect context should defer type typedef extern template with do end "
            + "local begin super self this override abstract new print echo fi done esac then")
            .split(separator: " ").map { Array($0.utf8) })

    /// Whether the line starts with a word of a programming language and goes on as code does.
    private static func isStatement(_ line: Slice<UnsafeBufferPointer<UInt8>>) -> Bool {
        let word = line.prefix { ASCIISet.word.contains($0) }
        guard word.count <= 10, keywords.contains(Array(word)) else { return false }
        let rest = line.dropFirst(word.count)
        guard let next = rest.first else { return word.count <= 4 }
        guard next == 0x20 || "({.:;[<".utf8.contains(next) else { return false }
        return rest.contains { "({=;<:}".utf8.contains($0) } || word.elementsEqual("import".utf8)
    }
}
