/// How hard a value is to guess from the way people write words and names, in bits. It is a count
/// with fixed prices, not a trained model: a letter pair that English or German often uses is
/// cheap, any other pair costs what a random letter costs.
struct SecretRandomness {
    private(set) var bits = 0.0
    private(set) var count = 0
    private(set) var digits = 0
    private(set) var upper = 0
    private(set) var lower = 0
    private(set) var symbols = 0
    private(set) var isHex = true
    /// The longest run of one character.
    private(set) var longestRepeat = 0
    /// Letter pairs, and how many of them are common in words.
    private(set) var pairs = 0
    private(set) var commonPairs = 0
    /// Changes between letters and digits.
    private(set) var digitChanges = 0

    var bitsPerCharacter: Double { count == 0 ? 0 : bits / Double(count) }
    var letters: Int { upper + lower }
    /// Share of letter pairs that are common; words have at least 0.7, random text about 0.3.
    var wordShare: Double { pairs == 0 ? 0 : Double(commonPairs) / Double(pairs) }

    /// Capitals all over the value. A name has one at the start of a word, so in one of ten letters
    /// to one of five; here the pairs left between two capitals say little.
    var isMixedCase: Bool { upper > 3 && lower > 3 && upper * 10 > letters * 3 }

    private static let commonPairs: [Bool] = {
        var table = [Bool](repeating: false, count: 26 * 26)
        let pairs =
            "th he in er an re nd at on nt ha es st en ed to it ou ea hi is or ti as te et ng of al "
            + "de se le sa si ar ve ra ld ur ro ri io ic ne me li ch be ma om ce ca il ll la el ta "
            + "us ec ac di ho ot no ss ee ge ut em rs so pe co ns tr wh mo ie po pr sh ct ad ul ol "
            + "su un ai da fo bl mi ke ts ly lo pa id im pl op ir ck ag os do vi iv ig ev am ab ap "
            + "ck ex sc cr fi fr fe fa gr gh ht ev ke ki ey ay ye yp ty rt rd rm rn rk rc rv ry ob "
            + "od ok oo ow ew av au ub ue ui um up nc nk nu ni na mp mb mm nn pp tt ff cc rr dd gg "
            + "ft lt ls ci cl cu ct du dr dl ds eg ei eo ep eq fu ga gi go gn gs gu ib if ip ka "
            + "kn ks lu lv lf mu my ny og oi ov ox ph pi ps pt pu qu rg rl rp ru sk sl sm sn sp sw "
            + "sy tc tl tm tu tw ua uc ud ug va vo wa we wi wo xp xt ya yo ys ze zi iz ez az sz tz "
            + "ju ja jo je js db ms ws fl br bo bi ba bu by gl hr hs cs ks nf ef af rf uf wn wr ym "
            + "yn lk lm lp nv nl dm dy ek ak ik oc oa oe ix ax ux ho hu we aw eb ih nj oj"
        for pair in pairs.split(separator: " ") {
            let bytes = Array(pair.utf8)
            table[Int(bytes[0] - 97) * 26 + Int(bytes[1] - 97)] = true
        }
        return table
    }()

    private enum Class { case none, lower, upper, digit, symbol }

    init(_ bytes: Slice<UnsafeBufferPointer<UInt8>>) {
        Self.commonPairs.withUnsafeBufferPointer { table in
            var previous: UInt8 = 0
            var previousClass = Class.none
            var run = 0
            for byte in bytes {
                count += 1
                run = byte == previous ? run + 1 : 1
                longestRepeat = max(longestRepeat, run)
                let lowered = byte | 0x20
                if byte >= 0x30 && byte <= 0x39 {
                    digits += 1
                    if previousClass == .lower || previousClass == .upper {
                        digitChanges += 1
                        bits += 4.5
                    } else if previousClass == .digit {
                        let step = Int(byte) - Int(previous)
                        bits += step == 0 ? 0.5 : abs(step) == 1 ? 1.5 : 3.3
                    } else {
                        bits += 3.3
                    }
                    previousClass = .digit
                } else if lowered >= 0x61 && lowered <= 0x7A {
                    if lowered > 0x66 { isHex = false }
                    let isUpper = byte < 0x61
                    if isUpper { upper += 1 } else { lower += 1 }
                    let kind: Class = isUpper ? .upper : .lower
                    if previousClass == .lower || previousClass == .upper {
                        // A capital behind a small letter starts the next word of a name.
                        if previousClass == .lower && isUpper {
                            bits += 4
                        } else {
                            pairs += 1
                            let before = Int((previous | 0x20) - 97)
                            let isCommon = table[before * 26 + Int(lowered - 97)]
                            if isCommon { commonPairs += 1 }
                            bits += run > 1 ? 1 : isCommon ? 1.8 : 5.2
                        }
                    } else {
                        if previousClass == .digit { digitChanges += 1 }
                        bits += previousClass == .digit ? 4.5 : 3
                    }
                    previousClass = kind
                } else {
                    if byte != 0x2D { isHex = false }
                    symbols += 1
                    bits += previousClass == .symbol ? 1 : byte == 0x5F || byte == 0x2D ? 1.5 : 3
                    previousClass = .symbol
                }
                previous = byte
            }
        }
        if digits + letters == 0 { isHex = false }
    }
}
