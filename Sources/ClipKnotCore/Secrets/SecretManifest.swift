/// The entries of a Kubernetes `Secret`. Their names say nothing (`ca.pem`, `extra`), but
/// everything below `data` and `stringData` is secret by definition.
struct SecretManifest {
    let bytes: UnsafeBufferPointer<UInt8>

    private static let reach = 16_384

    /// The values of the object whose `kind` stands at `index`, and where the object ends. `nil`
    /// for an object of another kind.
    func values(kindAt index: Int) -> (values: [Range<Int>], end: Int)? {
        var next = index + 4
        while next < bytes.count, next - index < 12, "\"': \t".utf8.contains(bytes[next]) {
            next += 1
        }
        let word = next
        while next < bytes.count, ASCIISet.alphanumeric.contains(bytes[next]), next - word < 8 {
            next += 1
        }
        guard bytes[word..<next].map({ $0 | 0x20 }).elementsEqual("secret".utf8) else { return nil }
        var start = index
        let first = max(0, index - Self.reach)
        while start > first, !isDivider(at: start) { start -= 1 }
        var values: [Range<Int>] = []
        var line = start
        var dataIndent: Int?
        let limit = min(bytes.count, index + Self.reach)
        while line < limit {
            var end = line
            while end < bytes.count, bytes[end] != 0x0A { end += 1 }
            if line > start, isDivider(at: line) { break }
            var text = line
            while text < end, bytes[text] == 0x20 || bytes[text] == 0x09 { text += 1 }
            defer { line = end + 1 }
            guard text < end, bytes[text] != UInt8(ascii: "#") else { continue }
            if let indent = dataIndent, text - line > indent {
                if let value = entry(text..<end) { values.append(value) }
                continue
            }
            let name = bytes[text..<end].prefix { $0 != UInt8(ascii: ":") }
            dataIndent =
                name.elementsEqual("data".utf8) || name.elementsEqual("stringData".utf8)
                ? text - line : nil
        }
        return (values, max(limit, index + 1))
    }

    private func isDivider(at index: Int) -> Bool {
        index + 3 <= bytes.count && bytes[index] == UInt8(ascii: "-")
            && bytes[index + 1] == UInt8(ascii: "-") && bytes[index + 2] == UInt8(ascii: "-")
            && (index == 0 || bytes[index - 1] == 0x0A)
    }

    /// The value of `name: value`.
    private func entry(_ line: Range<Int>) -> Range<Int>? {
        guard let colon = bytes[line].firstIndex(of: UInt8(ascii: ":")) else { return nil }
        var start = colon + 1
        var end = line.upperBound
        while start < end, bytes[start] <= 0x20 || "\"'".utf8.contains(bytes[start]) { start += 1 }
        while end > start, bytes[end - 1] <= 0x20 || "\"'".utf8.contains(bytes[end - 1]) {
            end -= 1
        }
        let value = bytes[start..<end]
        guard value.count >= 6, !SecretValueReader.standsForValue(value),
            !value.contains(UInt8(ascii: "<"))
        else { return nil }
        return start..<end
    }
}
