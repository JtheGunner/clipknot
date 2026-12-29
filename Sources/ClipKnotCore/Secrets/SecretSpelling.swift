/// How surprising the letters of a value are to someone who knows words of German, English, French,
/// Italian and Spanish and the names in code. `SecretRandomness` only knows common pairs and rare
/// ones, which is too coarse for ten letters without a digit: `SyLAWDMyK`, `uxohrdreqbz`.
struct SecretSpelling {
    typealias Value = Slice<UnsafeBufferPointer<UInt8>>

    /// Bits for the second letter of a pair, by its first: how rarely it follows, from 1 to 9. The
    /// first row is for the start of a word. Counted once over the different words of manuals in
    /// the five languages and the names in open source code; a table of spelling, nothing learns.
    private static let rows = [
        "45344556477545547434556998",  // start
        "95449757597353959343569877",  // a
        "36982888369278479457499969",  // b
        "39593993494599299473599989",  // c
        "38862989399678389668599989",  // d
        "57447667599553868335767687",  // e
        "38993489299589399464499969",  // f
        "59992956499585589456499999",  // g
        "38992999399666399474697979",  // h
        "56454559998452368544859896",  // i
        "39981999699998288939497999",  // j
        "48982679499586489544498988",  // k
        "37752889399388389964579959",  // l
        "25992999398748339967599999",  // m
        "48544638497796589843579987",  // n
        "76559769697442659345465899",  // o
        "39973786499399349364499979",  // p
        "98999999999579999898098999",  // q
        "37652768396756489544578968",  // r
        "58493886497788559943597979",  // s
        "39792995299799489455598967",  // t
        "55564659598443759333979898",  // u
        "29991999299898399799779999",  // v
        "39982994399794399558897999",  // w
        "58494998399879829892899769",  // x
        "67795989699655539845798999",  // y
        "37882999299899599986396974",  // z
    ]
    private static let prices: [UInt8] = rows.flatMap { $0.utf8.map { $0 - 0x30 } }

    private static let passwordSymbols = ASCIISet("!#$%^&*+=~?@")
    private let count: Int
    private(set) var letters = 0
    private(set) var bits = 0
    /// The words a capital starts, for a value of letters only.
    private var humps = 0
    private var endsInSymbol = false
    private var shortestHump = Int.max
    private var humpStart = 0
    private(set) var upper = 0
    private(set) var digits = 0
    /// Characters people add to a password, not those that join or close names in code.
    private(set) var symbols = 0

    init(_ value: Value) {
        count = value.count
        humpStart = value.startIndex
        Self.prices.withUnsafeBufferPointer { prices in
            var previous: UInt8 = 0
            for index in value.indices {
                let byte = value[index]
                defer { previous = byte }
                guard Self.isLetter(byte) else {
                    if ASCIISet.decimal.contains(byte) {
                        digits += 1
                    } else if Self.passwordSymbols.contains(byte) {
                        symbols += 1
                    }
                    continue
                }
                letters += 1
                let isUpper = byte < 0x61
                if isUpper { upper += 1 }
                var row = 0
                if Self.isLetter(previous) {
                    // `getURLFor` holds three words: a capital starts one, and so does the last
                    // capital in front of a small letter.
                    let next = index + 1 < value.endIndex ? value[index + 1] : 0
                    let startsWord = isUpper && (previous >= 0x61 || next >= 0x61 && next <= 0x7A)
                    if startsWord {
                        endHump(at: index)
                        bits += 1
                    } else {
                        row = Int(previous & 0x1F)
                    }
                }
                bits += Int(prices[row * 26 + Int(byte & 0x1F) - 1])
            }
        }
        endHump(at: value.endIndex)
        endsInSymbol = value.last.map(Self.passwordSymbols.contains) ?? false
    }

    private mutating func endHump(at index: Int) {
        humps += 1
        shortestHump = min(shortestHump, index - humpStart)
        humpStart = index
    }

    /// Average bits of a letter: words and names stay below 5, random letters are near 6.
    var surprise: Double { letters == 0 ? 0 : Double(bits) / Double(letters) }

    /// Whether nobody would write the value as a word or name. Few letters say less, so they have
    /// to surprise more, and so do those of a single letter case.
    /// - Parameter inCode: whether a name of code may stand in the place of the value.
    func isRandom(inCode: Bool = false) -> Bool {
        let lower = letters - upper
        // Names of code hold no symbols.
        let extra = inCode && symbols == 0 ? 0.5 : 0
        guard letters >= 5, letters + digits + symbols >= 8 else { return false }
        if digits + symbols == 0 {
            // Anything but letters is code then: `div.name`, `list[name]`.
            guard letters == count else { return false }
            // `XMLHttpRequest`: abbreviations surprise, but a name has no pieces of one or two.
            if humps > 1, shortestHump > 2 { return false }
            let isMixed = upper > 1 && lower > 1
            let limit = letters < 9 ? 5.5 : letters < 10 ? 5.2 : 5
            return surprise >= limit + extra + (isMixed || letters > 10 ? 0 : 0.4)
        }
        // `name~`: a mark behind a word.
        if digits == 0, symbols == 1, endsInSymbol, upper < 2 { return false }
        if digits == 0 { return letters + symbols > 8 && surprise >= 5.2 + extra }
        guard symbols > 0 || upper > 0 && lower > 0 else { return false }
        return surprise >= (letters < 8 ? 5 : 4.7) + extra
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A
    }
}
