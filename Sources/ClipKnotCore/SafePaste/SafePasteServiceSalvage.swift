import Foundation

/// Reads what is left of a request that is no valid JSON, for one question: did somebody try to
/// set a policy? Then the strictest one has to hold. Any other broken request changes nothing.
enum SafePasteServiceSalvage {
    /// Only the outermost fields count. A text to protect may well contain `"op":"configure"`.
    static func mayBeConfigure(_ request: Data) -> Bool {
        let bytes = [UInt8](request)
        var depth = 0
        var index = 0
        /// The last string of the outermost object, and the field whose value comes next.
        var string: String?
        var field: String?
        var hasPolicy = false
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            switch byte {
            case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
            case UInt8(ascii: ","): if depth == 1 { (string, field) = (nil, nil) }
            case UInt8(ascii: ":"):
                guard depth == 1, field == nil else { continue }
                field = string
                if field == "policy" || field == "settings" { hasPolicy = true }
            case UInt8(ascii: "\""):
                let start = index
                while index < bytes.count, bytes[index] != UInt8(ascii: "\"") {
                    index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
                }
                let isWhole = index < bytes.count
                let end = min(index, bytes.count)
                index += 1
                // Neither a field that matters nor an operation is longer, escaped or not.
                guard depth == 1, end - start <= 100 else { continue }
                let text = unescaped(bytes[start..<end])
                if field == "op" {
                    return isWhole
                        ? text == "configure" : !text.isEmpty && "configure".hasPrefix(text)
                }
                string = text
            default: break
            }
        }
        // Cut off or damaged in front of the operation: only this one has such fields.
        return hasPolicy
    }

    private static func unescaped(_ bytes: ArraySlice<UInt8>) -> String {
        let quoted = Data([0x5B, 0x22] + bytes + [0x22, 0x5D])
        return (try? JSONDecoder().decode([String].self, from: quoted))?.first
            ?? String(decoding: bytes, as: UTF8.self)
    }
}
