import Foundation

/// Other ways to write the same secret that a text may hold next to the plain one.
enum SafePasteEncodings {
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Longer values are looked for in the usual encodings only.
    private static let maximumRareLength = 512

    /// Percent-encoded, escaped for JSON and HTML, hexadecimal and base64, as far as they differ
    /// from the value.
    static func forms(of value: String) -> [[UInt8]] {
        var forms: Set<[UInt8]> = []
        if let encoded = value.addingPercentEncoding(withAllowedCharacters: unreserved) {
            forms.insert(Array(encoded.utf8))
        }
        forms.insert(Array(jsonEscaped(value).utf8))
        for form in base64Cores(Array(value.utf8)) {
            forms.insert(form)
            forms.insert(form.map { $0 == UInt8(ascii: "+") ? 0x2D : $0 == 0x2F ? 0x5F : $0 })
        }
        if value.utf8.count <= maximumRareLength {
            for form in rareForms(of: value) { forms.insert(form) }
        }
        forms.remove(Array(value.utf8))
        return Array(forms)
    }

    private static func rareForms(of value: String) -> [[UInt8]] {
        let digits = [Array("0123456789abcdef".utf8), Array("0123456789ABCDEF".utf8)]
        var forms: [[UInt8]] = []
        for hex in digits {
            forms.append(value.utf8.flatMap { [hex[Int($0 >> 4)], hex[Int($0 & 15)]] })
            forms.append(value.utf8.flatMap { [0x25, hex[Int($0 >> 4)], hex[Int($0 & 15)]] })
            forms.append(
                value.utf16.flatMap { unit in
                    [0x5C, 0x75] + [12, 8, 4, 0].map { hex[Int(unit >> $0 & 15)] }
                })
        }
        forms.append(value.unicodeScalars.flatMap { Array("&#\($0.value);".utf8) })
        let escaped = value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        forms.append(Array(escaped.utf8))
        forms.append(Array(escaped.replacingOccurrences(of: "'", with: "&#39;").utf8))
        // PowerShell encodes UTF-16.
        forms += base64Cores(value.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        return forms
    }

    /// The text without what is not seen in it: line breaks with the indentation behind them,
    /// colour codes and characters of no width. Each byte with its place in the original.
    static func visible(_ text: [UInt8]) -> (bytes: [UInt8], origins: [Int]) {
        var bytes: [UInt8] = []
        var origins: [Int] = []
        bytes.reserveCapacity(text.count)
        origins.reserveCapacity(text.count)
        var index = 0
        while index < text.count {
            let end = invisibleEnd(in: text, at: index)
            if end > index {
                index = end
                continue
            }
            bytes.append(text[index])
            origins.append(index)
            index += 1
        }
        return (bytes, origins)
    }

    private static func invisibleEnd(in text: [UInt8], at start: Int) -> Int {
        func at(_ offset: Int) -> UInt8 {
            start + offset < text.count ? text[start + offset] : 0
        }
        func isBreak(_ byte: UInt8) -> Bool { byte == 0x0A || byte == 0x0D }
        switch text[start] {
        case 0x0A, 0x0D:
            var end = start + 1
            while end < text.count, isBreak(text[end]) || text[end] == 0x20 || text[end] == 0x09 {
                end += 1
            }
            return end
        case UInt8(ascii: "\\") where isBreak(at(1)): return start + 1
        case 0x1B where at(1) == UInt8(ascii: "["):
            var end = start + 2
            while end < text.count, end - start < 32, (0x20...0x3F).contains(text[end]) { end += 1 }
            return end < text.count && (0x40...0x7E).contains(text[end]) ? end + 1 : start
        case 0xC2 where at(1) == 0xAD: return start + 2  // U+00AD
        case 0xE2 where at(1) == 0x80 && (0x8B...0x8F).contains(at(2)): return start + 3
        case 0xE2 where at(1) == 0x81 && (0xA0...0xA4).contains(at(2)): return start + 3
        case 0xEF where at(1) == 0xBB && at(2) == 0xBF: return start + 3
        default: return start
        }
    }

    private static func jsonEscaped(_ value: String) -> String {
        value.unicodeScalars.reduce(into: "") { result, scalar in
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default: result.unicodeScalars.append(scalar)
            }
        }
    }

    /// The characters of a base64 text that depend on the value alone, for each of the three ways
    /// it can be aligned: `user:password` in a `Basic` header shifts the password.
    private static func base64Cores(_ value: [UInt8]) -> [[UInt8]] {
        (0..<3).compactMap { offset in
            let padded = Data([UInt8](repeating: 0, count: offset) + value)
            let encoded = Array(padded.base64EncodedData())
            let start = offset == 0 ? 0 : offset + 1
            let end = padded.count * 8 / 6
            return start < end ? Array(encoded[start..<end]) : nil
        }
    }
}
