import Foundation

/// Which pasteboard types hold what, and how to read text out of them.
enum SafePasteFlavours {
    static let utf8PlainText = "public.utf8-plain-text"
    static let html = "public.html"
    static let rtf = "public.rtf"
    /// Marks what safe paste itself wrote in place of a clip, so that a start after a crash finds
    /// the placeholders that wait for their values.
    static let standInMarker = "li.wuermli.clipknot.SafePaste"

    /// The plain text types, best first.
    static let plainText = [
        utf8PlainText, "public.utf16-plain-text", "public.utf16-external-plain-text",
        "NSStringPboardType", "public.plain-text", "com.apple.traditional-mac-plain-text",
        "public.text",
    ]

    /// Pictures. What they show can only be read with text recognition.
    private static let images: Set<String> = [
        "public.png", "public.tiff", "public.jpeg", "public.heic", "public.image",
        "com.compuserve.gif", "com.microsoft.bmp", "org.webmproject.webp",
        "NeXT TIFF v4.0 pasteboard type", "Apple PNG pasteboard type",
    ]
    /// Media in which a detector could only find noise.
    private static let opaque: Set<String> = [
        "com.adobe.pdf", "Apple PDF pasteboard type", "com.apple.icns", "public.mpeg-4",
        "public.mp3", "com.apple.quicktime-movie",
    ]

    static func isPlainText(_ type: String) -> Bool { plainText.contains(type) }
    static func isImage(_ type: String) -> Bool { images.contains(type) }
    static func isOpaque(_ type: String) -> Bool { opaque.contains(type) }

    static func text(of flavour: SafePasteClip.Flavour) -> String? {
        switch flavour.type {
        case "public.utf16-plain-text", "public.utf16-external-plain-text":
            utf16(flavour.data)
        case "com.apple.traditional-mac-plain-text":
            String(data: flavour.data, encoding: .macOSRoman)
        default:
            // Broken UTF-8 is read as well: a secret next to a bad byte is still a secret.
            String(decoding: flavour.data, as: UTF8.self)
        }
    }

    /// A byte order mark decides; without one it is the order of this Mac.
    private static func utf16(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2, bytes.count.isMultiple(of: 2) else { return nil }
        let isBigEndian = bytes[0] == 0xFE && bytes[1] == 0xFF
        let hasMark = isBigEndian || bytes[0] == 0xFF && bytes[1] == 0xFE
        let units = stride(from: hasMark ? 2 : 0, to: bytes.count, by: 2).map { index -> UInt16 in
            let (first, second) = (UInt16(bytes[index]), UInt16(bytes[index + 1]))
            return isBigEndian ? first << 8 | second : second << 8 | first
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// The readable text inside data of an unknown format: all of it when it is UTF-8, otherwise
    /// every longer run of ASCII, also of ASCII stored with two bytes per character.
    static func readableText(in data: Data) -> String {
        if let text = String(data: data, encoding: .utf8), !text.contains("\0") { return text }
        let bytes = [UInt8](data)
        return (runs(in: bytes, step: 1) + runs(in: bytes, step: 2)).map {
            String(decoding: $0, as: UTF8.self)
        }.joined(separator: "\n")
    }

    private static let shortestRun = 8

    private static func runs(in bytes: [UInt8], step: Int) -> [[UInt8]] {
        var result: [[UInt8]] = []
        var run: [UInt8] = []
        var index = 0
        func finish() {
            if run.count >= shortestRun { result.append(run) }
            run = []
        }
        while index < bytes.count {
            let isPrintable = (0x20...0x7E).contains(bytes[index])
            let isWide = step == 1 || index + 1 < bytes.count && bytes[index + 1] == 0
            if isPrintable, isWide {
                run.append(bytes[index])
                index += step
            } else {
                finish()
                index += 1
            }
        }
        finish()
        return result
    }
}
