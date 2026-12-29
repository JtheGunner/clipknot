import Foundation

/// The ASCII form of an international host name (RFC 3492): browsers report `xn--bcher-kva.de`,
/// people write `bücher.de` into a policy.
enum SafePastePunycode {
    /// Every label that needs it encoded. Compatibility forms such as full-width letters become
    /// the letters they stand for, as a browser does it.
    static func asciiHost(_ host: String) -> String {
        guard !host.utf8.allSatisfy({ $0 < 0x80 }) else { return host }
        return host.replacingOccurrences(of: "\u{3002}", with: ".")
            .precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "\u{3002}", with: ".")
            .split(separator: ".", omittingEmptySubsequences: false)
            .map { label in
                label.utf8.allSatisfy { $0 < 0x80 } ? String(label) : "xn--" + encoded(label)
            }.joined(separator: ".")
    }

    private static func encoded(_ label: Substring) -> String {
        let scalars = label.unicodeScalars.map { Int($0.value) }
        // Longer than a label can be; the cost grows with the square.
        guard scalars.count <= 63 else { return String(label) }
        var output = String(String.UnicodeScalarView(label.unicodeScalars.filter(\.isASCII)))
        let basic = output.count
        if basic > 0 { output += "-" }
        var (code, delta, bias, handled) = (128, 0, 72, basic)
        while handled < scalars.count {
            let next = scalars.filter { $0 >= code }.min()!
            delta += (next - code) * (handled + 1)
            code = next
            for scalar in scalars {
                if scalar < code { delta += 1 }
                guard scalar == code else { continue }
                var rest = delta
                var position = 36
                while true {
                    let threshold = min(max(position - bias, 1), 26)
                    guard rest >= threshold else { break }
                    output.append(digit(threshold + (rest - threshold) % (36 - threshold)))
                    rest = (rest - threshold) / (36 - threshold)
                    position += 36
                }
                output.append(digit(rest))
                bias = adapted(delta, count: handled + 1, isFirst: handled == basic)
                delta = 0
                handled += 1
            }
            delta += 1
            code += 1
        }
        return output
    }

    private static func digit(_ value: Int) -> Character {
        Character(Unicode.Scalar(UInt8(value < 26 ? 0x61 + value : 0x30 + value - 26)))
    }

    private static func adapted(_ delta: Int, count: Int, isFirst: Bool) -> Int {
        var delta = isFirst ? delta / 700 : delta / 2
        delta += delta / count
        var steps = 0
        while delta > 455 {
            delta /= 35
            steps += 36
        }
        return steps + 36 * delta / (delta + 38)
    }
}
