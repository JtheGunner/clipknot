import Foundation
import Testing

/// Keeps the sources free of German string literals. The English text is the catalog key, so a
/// German literal in the code is either a missed translation or a deliberate exception. Every
/// exception is listed in `GermanLiteralScanner.allowed` with its reason.
struct GermanLiteralScanner {
    struct Finding: Equatable {
        let file: String
        let line: Int
        let literal: String
    }

    /// A file (matched by path suffix) that may keep German literals, and why. A `fragment` limits
    /// the exception to literals that contain it; nil allows the whole file.
    struct Exception {
        let fileSuffix: String
        let fragment: String?
        let reason: String
    }

    static let allowed: [Exception] = [
        Exception(
            fileSuffix: "ClipKnotUI/EntryInfo.swift", fragment: "Ähnlichkeit",
            reason: "Topic reasons are stored in the language active at write time; "
                + "rows written before the localization still carry the German ending."),
        Exception(
            fileSuffix: "ClipKnotCore/Sandbox/DemoData.swift", fragment: nil,
            reason: "Sample content of the sandbox, not UI text."),
        Exception(
            fileSuffix: "ClipKnotCore/Topics/TermTokenizer.swift", fragment: nil,
            reason: "German stop words for the topic analysis of copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Snippets/ProseRule.swift", fragment: nil,
            reason: "German function words that tell copied prose from code."),
        Exception(
            fileSuffix: "ClipKnotCore/Import/DateHeading.swift", fragment: nil,
            reason: "Parses German date headings in imported text files."),
        Exception(
            fileSuffix: "ClipKnotCore/Import/TextSplitter.swift", fragment: nil,
            reason: "Recognises German secret labels in imported text files."),
        Exception(
            fileSuffix: "ClipKnotCore/ImageText/ImageTextGuard.swift", fragment: nil,
            reason: "Recognises German secret words in text read from images."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretDetector.swift", fragment: nil,
            reason: "Recognises German secret words in copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretDetector+Messages.swift", fragment: nil,
            reason: "Recognises German sentences about a setting in copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretProse.swift", fragment: nil,
            reason: "Recognises German sentences that tell a credential in copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretPasswordShape.swift", fragment: nil,
            reason: "Recognises German words that describe a password in copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretNumericCode.swift", fragment: nil,
            reason: "Recognises German labels of a PIN or code in copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretScan.swift", fragment: "schlüssel",
            reason: "Recognises the German word for a key in copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretNamedRun.swift", fragment: "schlüssel",
            reason: "Recognises the German word for a key in copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretLines.swift", fragment: "schlüssel",
            reason: "Recognises the German word for a key in copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretLines.swift", fragment: "für",
            reason: "Recognises German sentences that name the value above them in copied text."),
        Exception(
            fileSuffix: "ClipKnotCore/Secrets/SecretDirectives.swift", fragment: "schlüssel",
            reason: "Recognises the German label netsh prints in front of a Wi-Fi password."),
        Exception(
            fileSuffix: "ClipKnotCore/Storage/ContentHashing.swift", fragment: "Bild",
            reason: "Stored search text of image entries; changing it would split old and new rows."
        ),
    ]

    /// German words without an umlaut that appear in user-visible text. Umlauts and ß are caught
    /// by their characters; this list catches the words that have none.
    static let words: Set<String> = [
        "nicht", "keine", "kein", "keinen", "wird", "werden", "wurde", "sind", "oder", "eine",
        "einen", "einem", "einer", "dieses", "diese", "dieser", "und", "speichern", "abbrechen",
        "schliessen", "verschieben", "umbenennen", "entfernen", "bearbeiten", "kopieren",
        "importieren", "exportieren", "suchen", "ersetzen", "sperren", "entsperren", "erlaubt",
        "fehlgeschlagen", "angeheftet", "markiert", "ausblenden", "pausiert", "zeichen",
        "eintrag", "einträge", "notiz", "notizen", "zwischenablage", "einstellungen", "fenster",
        "datei", "bitte", "anlegen", "festlegen", "verwerfen", "bereinigen", "aufbewahrung",
        "erfassung", "vorschau", "ausnahme", "regel", "sprache", "thema", "themen", "gelöscht",
    ]

    private static let literal = try! NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)
    private static let umlauts = CharacterSet(charactersIn: "äöüÄÖÜß")

    static func findings(in text: String, file: String) -> [Finding] {
        let exceptions = allowed.filter { file.hasSuffix($0.fileSuffix) }
        if exceptions.contains(where: { $0.fragment == nil }) { return [] }
        var found: [Finding] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
            let range = NSRange(line.startIndex..., in: line)
            for match in literal.matches(in: line, range: range) {
                guard let inner = Range(match.range(at: 1), in: line) else { continue }
                let content = String(line[inner])
                if exceptions.contains(where: { content.contains($0.fragment ?? "") }) { continue }
                if isGerman(content) {
                    found.append(Finding(file: file, line: index + 1, literal: content))
                }
            }
        }
        return found
    }

    private static func isGerman(_ content: String) -> Bool {
        if content.unicodeScalars.contains(where: umlauts.contains) { return true }
        let tokens = content.lowercased().split(whereSeparator: { !$0.isLetter })
        return tokens.contains { words.contains(String($0)) }
    }
}

@Suite("German literal guard")
struct GermanLiteralGuardTests {
    @Test func theScannerFlagsUmlautsAndGermanWords() {
        let source = """
            let a = "Löschen"
            let b = "Abbrechen"
            let c = String(localized: "Delete")
            // let d = "Löschen"
            let e = "straße"
            """
        let found = GermanLiteralScanner.findings(in: source, file: "Sources/Any/File.swift")
        #expect(found.map(\.line) == [1, 2, 5])
        #expect(found.map(\.literal) == ["Löschen", "Abbrechen", "straße"])
    }

    @Test func anExceptionLimitedToAFragmentLetsOnlyThatLiteralThrough() {
        let source = """
            let a = " (Ähnlichkeit "
            let b = "Löschen"
            """
        let found = GermanLiteralScanner.findings(
            in: source, file: "Sources/ClipKnotUI/EntryInfo.swift")
        #expect(found.map(\.literal) == ["Löschen"])
    }

    @Test func aWholeFileExceptionSkipsTheFile() {
        let found = GermanLiteralScanner.findings(
            in: "let a = \"Löschen\"", file: "Sources/ClipKnotCore/Sandbox/DemoData.swift")
        #expect(found.isEmpty)
    }

    @Test func noGermanLiteralsInSources() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let files = try #require(
            FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var findings: [GermanLiteralScanner.Finding] = []
        var scanned = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            findings += GermanLiteralScanner.findings(in: text, file: url.path)
            scanned += 1
        }
        #expect(scanned > 100, "The scan did not find the sources.")
        #expect(findings.isEmpty, "German literals: \(findings)")
    }
}
