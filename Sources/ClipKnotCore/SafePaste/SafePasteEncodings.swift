import Foundation

/// Other ways to write the same secret that a text may hold next to the plain one.
enum SafePasteEncodings {
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Percent-encoded, escaped for JSON and base64, as far as they differ from the value.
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
        forms.remove(Array(value.utf8))
        return Array(forms)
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
