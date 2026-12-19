import Foundation
import Testing

@testable import ClipKnotCore

/// Letters, notes and sentences that contain code words, and code that contains sentences.
@Suite struct SnippetLanguageProseTests {
    @Test(arguments: [
        // Single lines
        "if let go, he (Bob) gets paid",
        "if let go, \"Bob\" gets paid by the team",
        "if let go, Bob/Ada get 50% & the rest",
        "guard let in – the „Hund“ is (really) friendly else {sic}, so be careful",
        "let mut = be the word of the day (50%)",
        "const total = the sum of all the things we bought;",
        "require 'good shoes' for the hike (and water)",
        // Letters
        "Hallo Ada,\nkannst du das (siehe unten) bitte prüfen?\nimport os\nDanke!",
        "Hallo Ada,\nimport os\nDanke!",
        "Hi Bob,\nimport os\nThanks, Ada",
        "Liebe Grüsse\nimport os",
        "Hi Bob,\n\ncan you remove \"import os\" from the script?\nimport os\n\nBest regards\nAda",
        "Hallo zusammen\n\nDie „Klasse“ heisst jetzt so:\nimport sys\n\nViele Grüsse\nAda",
        "Hello,\n50% of the files/folders are gone – see here:\nimport SwiftUI\nCheers",
        "Guten Tag\nDie Zeile (Nr. 5) & der Rest müssen weg:\nuse std::io;\nFreundliche Grüsse",
        "Dear team,\nthe file(s) below fail:\nimport os\nWho can help?",
        "Liebe Mitarbeiter(innen),\nbitte löschen:\nimport os\nMerci",
        "Ich habe main() und run() heute noch einmal mit dir zusammen angeschaut.\nimport os",
        "PS: that's the line, isn't it?\nimport os",
        // Notes and lists
        "Einkauf:\n- Brot & Butter\n- Milch (1.5%)\nimport os",
        "Offen:\n1. Import der Daten\n2. Klasse \"A\"/\"B\" prüfen\nimport os",
        "Notizen – Montag\n- Meeting: 10:30\n- Budget: 50%\nimport sys\n- Ferien planen",
        "Ada fragt: «Was macht das?»\nimport os",
        "Er sagte: \"Das brauchen wir nicht.\"\nimport os",
        "Siehe https://example.com/a für die Details.\nimport os",
        "Schritt 1: Datei öffnen\nSchritt 2: Zeile löschen\nimport os\nSchritt 3: speichern",
        "Meeting notes 3/4\n\nBob: \"We should rename it\"\nAda: \"Agreed\"\n\nimport sys",
        // Short notes
        "case .open: steht so im Vertrag (Seite 3)",
        "let's meet at 5 (or 6)\nimport os",
        "Look at this:\nimport os",
        "bin gleich da\nimport os",
        "@Ben: schaust du?\nimport os",
        "I tried it twice & it failed both times :(\nimport os",
        "Team lunch on Friday (12:00)\nimport os\nPizza & salad",
    ])
    func proseWithCodeWordsIsNoCode(text: String) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
    }

    @Test(arguments: [
        ("import os", SnippetLanguage.python),
        ("import os\nimport sys", .python),
        ("# The path of the file that we read first.\nimport os", .python),
        ("def run():  # it reads the path of the file", .python),
        (
            "def add(a, b):\n    \"\"\"Return the sum of the two numbers.\"\"\"\n    return a + b",
            .python
        ),
        (
            "\"\"\"\nThis script reads the files of a folder.\nIt prints the name of each file.\n"
                + "It was written for the team.\n\"\"\"\nimport os",
            .python
        ),
        ("raise ValueError(\"the name of the file is missing\")", .python),
        ("for item in items:\n    if not item:\n        continue\nelif x:\n    pass", .python),
        ("puts \"This is the end of the line\"", .ruby),
        ("class User\n  def name\n    first\n  end\nend", .ruby),
        (
            "throw new Error('x');\nconsole.log('The file is not here, please try it again');",
            .javascript
        ),
        ("// This is the sum of all the things we bought.\nconst total = 5;", .javascript),
        ("console.log(5); // the sum of all the things we bought", .javascript),
        ("/* The colour of the button\n   in the header of the page */\n.a { color: red; }", .css),
        ("export enum Size {\n  Small,\n  Medium,\n  Large,\n}", .typescript),
        ("import {\n  Alpha,\n  Beta,\n  Gamma\n} from './x';", .javascript),
        ("Write-Host \"This is the end of the script\"", .powershell),
        ("<#\nThis script lists the files.\nIt is for the team.\n#>\nGet-Date", .powershell),
        ("guard let user else { return }", .swift),
        (
            "public struct Mode: Decodable {\n    let name: String?\n    let next: String?\n}",
            .swift
        ),
        ("println!(\"{} of the files are gone\", count);", .rust),
        ("printf(\"a\");\nfprintf(stderr, \"the file is not there\\n\");", .c),
    ])
    func codeWithSentencesStaysCode(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.detect(text) == expected)
    }

    @Test(
        .serialized,
        arguments: [
            "'", "'a ", "\"a\" ", "a'a ", "(", "a(", "der ", "a, ", "\"\"\"", "\"\"\"\n", "<#\n",
            " //", " # ", "- ", "die a() ", "Hallo,\n", "-'", "a-",
        ])
    func hostileProseStaysFast(unit: String) {
        let long = String(
            repeating: unit, count: SnippetFilter.Threshold.maximumBytes / unit.utf8.count)
        let line = String(
            repeating: unit.filter { $0 != "\n" },
            count: SnippetLanguageDetector.maximumLineLength / unit.utf8.count)
        let wide = String(repeating: line + "\n", count: 60)
        let started = Date()

        for text in [long, wide] { _ = SnippetLanguageDetector.detect(text) }

        #expect(Date().timeIntervalSince(started) < PerformanceBudget.limit(0.5))
    }
}
