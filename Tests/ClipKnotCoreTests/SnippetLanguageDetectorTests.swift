import Foundation
import Testing

@testable import ClipKnotCore

struct LanguageExample: Sendable, CustomTestStringConvertible {
    let language: SnippetLanguage
    let text: String

    init(_ language: SnippetLanguage, _ text: String) {
        self.language = language
        self.text = text
    }

    var testDescription: String { "\(language.rawValue): \(text.prefix(60))" }
}

/// A text made of repeated parts that can be built at half of its size, so that a test compares
/// the work for half of it with the work for all of it. Only the repeated parts are halved.
struct SizedText: Sendable, CustomTestStringConvertible {
    enum Part: Sendable {
        case once(String)
        case many(String, Int)
    }

    let parts: [Part]

    init(_ parts: Part...) { self.parts = parts }

    init(_ unit: String, _ count: Int) { parts = [.many(unit, count)] }

    /// `halves` is 1 for half of the text and 2 for all of it. `divisor` makes both smaller: a text
    /// of a megabyte does not show growth any better than one of 128 KB, but takes far longer.
    func text(halves: Int = 2, dividedBy divisor: Int = 1) -> String {
        parts.map { part -> String in
            switch part {
            case .once(let text): text
            case .many(let unit, let count):
                String(repeating: unit, count: count * halves / 2 / divisor)
            }
        }.joined()
    }

    var testDescription: String {
        parts.map { part -> String in
            switch part {
            case .once(let text): text.prefix(40).debugDescription
            case .many(let unit, let count): "\(unit.prefix(40).debugDescription) x \(count)"
            }
        }.joined(separator: " + ")
    }
}

/// The two hostile shapes of a unit that most tests of the detector use: `long` repeats it up to
/// the size limit, `wide` is sixty full lines. `halves` is 1 for half of each and 2 for all of it.
func hostileShapes(
    _ unit: String, halves: Int, lineLength: Int = SnippetLanguageDetector.maximumLineLength,
    lineEnd: String = ""
) -> (long: String, wide: String) {
    let long = String(
        repeating: unit,
        count: SnippetFilter.Threshold.maximumBytes * halves / 2 / unit.utf8.count)
    let line = String(
        repeating: unit.filter { $0 != "\n" }, count: lineLength / unit.utf8.count)
    let wide = String(repeating: line + lineEnd + "\n", count: 30 * halves)
    return (long, wide)
}

/// Texts the detector recognises as one of the languages that `SnippetFilter` does not know.
/// The capture and backfill tests use them as well.
enum NewLanguageExamples {
    /// The languages the detector adds to the three of `SnippetFilter`.
    static let languages = Set(SnippetLanguage.allCases)
        .subtracting([.shell, .sql, .yaml, .plaintext])

    /// The languages among them that automatic capture saves, from two lines of code on.
    static let capturedLanguages: Set<SnippetLanguage> = [
        .c, .cpp, .csharp, .go, .java, .javascript, .kotlin, .php, .powershell, .python, .ruby,
        .rust, .swift, .typescript,
    ]

    static let captured = positive.filter(isCaptured)
    static let notCaptured = positive.filter { !isCaptured($0) }

    private static func isCaptured(_ example: LanguageExample) -> Bool {
        capturedLanguages.contains(example.language) && example.text.contains("\n")
    }

    static let positive: [LanguageExample] = [
        LanguageExample(
            .c,
            "#include <stdio.h>\n\nint main(void) {\n    printf(\"hello\\n\");\n    return 0;\n}"),
        LanguageExample(.c, "typedef struct node {\n    struct node *next;\n    int id;\n} node;"),
        LanguageExample(.c, "#define MAX_ITEMS 20\nint items[MAX_ITEMS];"),
        LanguageExample(
            .csharp,
            "using System;\n\nnamespace Demo.App;\n\npublic class Program\n{\n"
                + "    static void Main(string[] args)\n    {\n        Console.WriteLine(\"hi\");\n    }\n}"
        ),
        LanguageExample(.csharp, "public string Name { get; set; }"),
        LanguageExample(
            .cpp,
            "#include <iostream>\n\nint main() {\n    std::cout << \"hi\" << std::endl;\n    return 0;\n}"
        ),
        LanguageExample(
            .cpp, "template <typename T>\nT largest(T a, T b) {\n    return a > b ? a : b;\n}"),
        LanguageExample(.cpp, "#include <stdio.h>\n#include \"x.h\"\nauto total = sum(1, 2);"),
        LanguageExample(.css, ".button {\n  color: red;\n  padding: 4px 8px;\n}"),
        LanguageExample(.css, "a:hover { text-decoration: underline; }"),
        LanguageExample(
            .css, "/* narrow */\n@media (max-width: 600px) {\n  body {\n    margin: 0;\n  }\n}"),
        LanguageExample(
            .dockerfile,
            "FROM node:20 AS build\nWORKDIR /app\nCOPY package.json package-lock.json ./\n"
                + "RUN npm ci\nCMD [\"node\", \"server.js\"]"),
        LanguageExample(
            .dockerfile, "# syntax=docker/dockerfile:1\nARG VERSION=3.20\nFROM alpine:${VERSION}"),
        LanguageExample(
            .go,
            "package main\n\nimport \"fmt\"\n\nfunc main() {\n\tfmt.Println(\"hi\")\n}"),
        LanguageExample(.go, "func add(a int, b int) int {\n\treturn a + b\n}"),
        LanguageExample(.go, "res, err := client.Do(req)\nif err != nil {\n\treturn err\n}"),
        LanguageExample(
            .hcl,
            "resource \"aws_s3_bucket\" \"logs\" {\n  bucket = \"demo-logs\"\n  tags = {\n"
                + "    Name = \"logs\"\n  }\n}"),
        LanguageExample(.hcl, "variable \"region\" {\n  type    = string\n  default = \"eu\"\n}"),
        LanguageExample(
            .html,
            "<!DOCTYPE html>\n<html>\n<head>\n<script>\nconst x = 1;\nconsole.log(x);\n</script>\n"
                + "</head>\n<body><br>Hello</body>\n</html>"),
        LanguageExample(.html, "<div class=\"card\">\n  <p>Hello <b>you</b></p>\n</div>"),
        LanguageExample(.html, "<img src=\"a.png\" alt=\"A\">"),
        LanguageExample(.ini, "[server]\nhost = localhost\nport = 8080"),
        LanguageExample(
            .ini, "; unit\n[Unit]\nDescription=Demo service\n\n[Service]\nExecStart=/usr/bin/demo"),
        // Nothing here is TOML only, so it stays with the base language.
        LanguageExample(.ini, "[package]\nname = \"demo\"\nversion = \"0.1.0\""),
        LanguageExample(
            .java,
            "import java.util.List;\n\npublic class Demo {\n"
                + "    public static void main(String[] args) {\n"
                + "        System.out.println(\"hi\");\n    }\n}"),
        LanguageExample(
            .java, "@Override\npublic String toString() {\n    return name;\n}"),
        LanguageExample(.javascript, "const total = items.reduce((a, b) => a + b, 0);"),
        LanguageExample(
            .javascript, "import fs from 'fs';\n\nexport default function run() {\n  return 1;\n}"),
        LanguageExample(.javascript, "function add(a, b) {\n  return a + b;\n}"),
        LanguageExample(.javascript, "document.querySelector('#a').remove();"),
        LanguageExample(.json, "{\"name\": \"demo\", \"tags\": [1, 2]}"),
        LanguageExample(.json, "[\n  {\"id\": 1},\n  {\"id\": 2}\n]"),
        LanguageExample(
            .kotlin, "data class User(val name: String, val age: Int)\n\nval user = User(\"A\", 1)"),
        LanguageExample(.kotlin, "fun greet(name: String): String {\n    return \"Hi $name\"\n}"),
        LanguageExample(.kotlin, "fun square(x: Int) = x * x"),
        LanguageExample(.markdown, "Run this:\n\n```python\nimport os\nprint(os.getcwd())\n```"),
        LanguageExample(.markdown, "end of a block\n```\n\nThen:\n\n```js\nconst x = 1;"),
        LanguageExample(.markdown, "| Name | Value |\n|------|-------|\n| a | 1 |"),
        LanguageExample(.markdown, "- [x] write\n- [ ] test"),
        LanguageExample(.php, "<?php\n\necho 'hi';"),
        LanguageExample(
            .php, "<html>\n<?php foreach ($rows as $row): ?>\n<p>x</p>\n<?php endforeach; ?>"
        ),
        LanguageExample(
            .php, "public function name(): string\n{\n    return $this->name;\n}"),
        LanguageExample(.php, "$user = User::find(1);\n$user->name = 'Ada';"),
        LanguageExample(
            .powershell,
            "Get-ChildItem -Path C:\\Temp | Where-Object { $_.Length -gt 1MB }"),
        LanguageExample(
            .powershell,
            "$items = Get-Process\nforeach ($item in $items) {\n"
                + "    Write-Host $item.Name\n}"),
        LanguageExample(
            .python,
            "import os\n\ndef main():\n    print(os.getcwd())\n\n"
                + "if __name__ == \"__main__\":\n    main()"),
        LanguageExample(.python, "def add(a: int, b: int) -> int:\n    return a + b"),
        LanguageExample(.python, "from pathlib import Path\nhome = Path.home()"),
        LanguageExample(
            .ruby,
            "class User < ApplicationRecord\n  attr_reader :name\n\n"
                + "  def greet\n    puts \"Hi #{name}\"\n  end\nend"),
        LanguageExample(.ruby, "items.each do |item|\n  puts item\nend"),
        LanguageExample(
            .rust, "fn main() {\n    let mut x = 5;\n    println!(\"{}\", x);\n}"),
        LanguageExample(
            .rust, "#[derive(Debug)]\npub struct Point {\n    x: i32,\n}\n\nimpl Point {}"),
        LanguageExample(
            .scss,
            "$primary: #336699;\n\n.button {\n  color: $primary;\n  &__icon {\n"
                + "    width: 10px;\n  }\n}"),
        LanguageExample(.scss, ".card {\n  @include shadow(2px);\n}"),
        LanguageExample(
            .swift,
            "import SwiftUI\n\nstruct Card: View {\n    @State private var open = false\n"
                + "    var body: some View { Text(\"hi\") }\n}"),
        LanguageExample(
            .swift, "func load(from url: URL) async throws -> Data {\n    try await fetch(url)\n}"),
        LanguageExample(.swift, "guard let user = session.user else { return }"),
        LanguageExample(
            .toml, "[project]\nname = \"demo\"\ndependencies = [\n  \"httpx\",\n  \"rich\",\n]"),
        LanguageExample(.toml, "[[bin]]\nname = \"demo\"\npath = \"src/main.rs\""),
        LanguageExample(.toml, "[dependencies]\nserde = { version = \"1\" }"),
        LanguageExample(
            .typescript, "interface User {\n  name: string;\n  age?: number;\n}"),
        LanguageExample(
            .typescript,
            "import { a } from './a';\n\nexport const add = (x: number, y: number): number => x + y;"
        ),
        LanguageExample(
            .xml, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<note>\n  <to>Ada</to>\n</note>"),
        LanguageExample(
            .xml,
            "<dependency>\n  <!-- pinned -->\n  <groupId>org.demo</groupId>\n"
                + "  <version>1.0</version>\n</dependency>"),
    ]
}

@Suite struct SnippetLanguageDetectorTests {
    @Test(arguments: NewLanguageExamples.positive)
    func recognisesTheLanguage(example: LanguageExample) {
        #expect(SnippetLanguageDetector.detect(example.text) == example.language)
    }

    /// Texts that come close to the named language without proving it.
    private static let negative: [(LanguageExample, SnippetLanguage?)] = [
        (LanguageExample(.c, "int count = 5;"), nil),
        (LanguageExample(.c, "#include <vector>"), .cpp),
        (LanguageExample(.csharp, "public class Demo {\n}"), nil),
        (LanguageExample(.csharp, "using the system every day;"), nil),
        (LanguageExample(.cpp, "#include <stdlib.h>\nint *p = malloc(4);"), .c),
        (LanguageExample(.cpp, "use std::io;"), .rust),
        (LanguageExample(.css, "color: red;"), nil),
        (LanguageExample(.css, "interface Box {\n  width: number;\n}"), .typescript),
        (LanguageExample(.dockerfile, "FROM Berlin with love"), nil),
        (LanguageExample(.dockerfile, "FROM users\nWHERE id = 1"), nil),
        (LanguageExample(.go, "go to the next package"), nil),
        (LanguageExample(.go, "func run() {\n}"), nil),
        (LanguageExample(.hcl, "variable costs and output {see below}"), nil),
        (LanguageExample(.html, "<user@example.com>"), nil),
        (LanguageExample(.html, "<div"), nil),
        (LanguageExample(.html, "<note><to>Ada</to></note>"), .xml),
        (LanguageExample(.html, "<data><item>1</item></data>"), .xml),
        (LanguageExample(.ini, "HOST=localhost\nPORT=8080"), nil),
        (LanguageExample(.ini, "[Chorus]\nWe sing together\nall day long"), nil),
        (LanguageExample(.java, "package deal;"), nil),
        (LanguageExample(.java, "public class Demo extends Base {\n}"), nil),
        (LanguageExample(.javascript, "let x = 5;"), nil),
        (LanguageExample(.javascript, "const id: number = 5;"), .typescript),
        (LanguageExample(.json, "{\"a\" 1}"), nil),
        (LanguageExample(.typescript, "The field (name: string) is required here"), nil),
        (LanguageExample(.json, "{name}"), nil),
        (LanguageExample(.kotlin, "fun times (with friends)"), nil),
        (LanguageExample(.markdown, "# only a comment"), nil),
        (LanguageExample(.markdown, "- milk\n- eggs"), nil),
        (LanguageExample(.markdown, "# Model\n\nclasses: 80\nlayers:\n- [1, 2]\n- [3, 4]"), nil),
        (LanguageExample(.php, "Write <?php at the start of the file."), nil),
        (LanguageExample(.php, "namespace App;"), nil),
        (LanguageExample(.powershell, "Import-Export-Firma in Bern"), nil),
        (LanguageExample(.powershell, "Set-Top boxes are old"), nil),
        (LanguageExample(.powershell, "Get-ChildItem lists the files of a folder."), nil),
        (LanguageExample(.python, "class notes:\nbring a pen"), nil),
        (LanguageExample(.python, "def gem(name) # :doc:"), nil),
        (LanguageExample(.javascript, "let user = await load(id)"), nil),
        (LanguageExample(.python, "from overseas import goods"), nil),
        (LanguageExample(.ruby, "def total(items)"), nil),
        (LanguageExample(.rust, "fn key and shift"), nil),
        (LanguageExample(.scss, ".a {\n  color: red;\n}"), .css),
        (LanguageExample(.swift, "let x = 5"), nil),
        (LanguageExample(.swift, "import Data"), nil),
        (LanguageExample(.toml, "[a]\nb = \"c\""), .ini),
        (LanguageExample(.typescript, "const x = 5;"), .javascript),
        (LanguageExample(.typescript, "type = 'a'"), nil),
        (LanguageExample(.xml, "<one>\n<two>\n</one>"), nil),
        (LanguageExample(.xml, "Hello <name>, welcome to <place>"), nil),
        (LanguageExample(.xml, "<name>"), nil),
        (LanguageExample(.xml, "<p>Hello</p>"), .html),
    ]

    @Test(arguments: negative)
    func staysWithTheWeakerReading(example: LanguageExample, expected: SnippetLanguage?) {
        #expect(expected != example.language)
        #expect(SnippetLanguageDetector.detect(example.text) == expected)
    }

    @Test func everyNewLanguageHasAPositiveAndANegativeExample() {
        #expect(NewLanguageExamples.languages.count == 24)
        #expect(
            Set(NewLanguageExamples.positive.map(\.language)) == NewLanguageExamples.languages)
        #expect(Set(Self.negative.map(\.0.language)) == NewLanguageExamples.languages)
    }

    @Test(arguments: [
        "SELECT id, name FROM users;",
        "git status\ngit pull --rebase",
        "services:\n  web:\n    image: nginx:1.27\n    ports:\n      - \"80:80\"",
    ])
    func theFilterDecidesFirst(text: String) {
        #expect(SnippetLanguageDetector.detect(text) != nil)
        #expect(SnippetLanguageDetector.detect(text) == SnippetFilter.evaluate(text))
    }

    @Test(arguments: [
        "", "   \n\t ", "hello there", "ls", "git status",
        "Please import the class into the function before lunch.",
        "import duties are rising again",
        "Import taxes rose, and the class of goods changed its function;",
        "class trip to the museum: bring lunch and a raincoat",
        "The function (see above) returns a class, for example: import.",
        "function follows form",
        "export default settings to a file",
        "Die Klasse hat die Funktion, den Import zu prüfen.",
        "Der Import der Klasse (class) ruft die function auf: bitte prüfen!",
        "let me know when you are done; var is fine too",
        "Select the best option from the list.",
        "for everyone in the office:\nlunch is at noon",
        "public holidays:\nMonday and Tuesday are off",
        """
        Hello Ada,

        the import of the new class did not work. The function that reads the file
        import data from the old system; please have a look at it when you have time.
        class and function names stay as they are.

        Thanks,
        Grace
        """,
        """
        Hallo zusammen,

        der Import läuft wieder. Die class heisst jetzt anders, und die function
        import wird am Montag (nach dem Essen) entfernt. Bitte meldet euch,
        falls etwas fehlt: wir sind bis 17 Uhr da.

        Viele Grüsse
        """,
        "Agenda:\n- import of the data\n- class planning\n- function of the team",
        "Bitte schaut euch diese Zeile im Skript einmal genauer an:\nimport os\n"
            + "Sie wird in dieser Datei wohl gar nicht mehr gebraucht.",
        "https://example.com/a/b?import=class&function=1",
        "www.example.com/index.html",
        "https://example.com/a.js\nhttps://example.com/b.css",
        "See https://example.com/docs/import.html#class for the function.",
        "someone@example.com", "/usr/local/lib/demo.py", "42", "#ff8800", "+41 79 123 45 67",
        """
        Exception in thread "main" java.lang.IllegalStateException: boom
            at com.example.App.run(App.java:42)
            at com.example.App.main(App.java:10)
        """,
    ])
    func proseURLsAndOtherKindsAreNoCode(text: String) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
    }

    /// Notes, lists and sentences whose shape comes close to a single rule.
    @Test(arguments: [
        // TypeScript
        "The server is down.\n(Cause: unknown)",
        "(Status: unknown)",
        "(Note: number of guests may change.)",
        "Status: unknown;\nCause: unknown;",
        "export type definitions next week",
        "export interface design",
        "declare function names early",
        "declare global variables",
        "type A = 'small'\ntype B = 'large'",
        // JavaScript
        "export default function of the tool",
        "Next step:\nexport default settings;",
        "async function call (see the docs)",
        "module.exports is an object",
        "window.location is empty",
        "document.body is empty",
        // Python
        "Everyone is invited,\nexcept:\n- Bob",
        "Alle kommen,\nexcept:\n  - Bob\n  - Anna",
        "class schedule:\n  Monday: maths\n  Tuesday: art",
        "class Schedule:\n  Monday = maths",
        "class notes:\n  pass the exam",
        "class list:\n  @anna\n  @bob",
        "class topics:\n  topic: set theory",
        "import json\nexport csv",
        "import requests\nexport forms",
        "from collections import duties",
        // C, C++ and C#
        "long * wide = area",
        "class notes: public holidays",
        "using namespace conventions",
        "private:\ncall mum;\nbuy milk;",
        "auto repair = expensive",
        "Use std::vector here",
        "using Excel;",
        // CSS and SCSS
        "$5: coffee and cake;",
        "content: $HOME\nposition: $TITLE",
        // Go
        "package deal\ntype of service",
        "go running(5km)",
        // Java
        "public final exam results;",
        // Kotlin
        "suspend fun activities",
        "fun quiz(Host: Anna)",
        "data class schedule (see below)",
        // PHP
        "$100->200",
        "public function room (first floor)",
        // PowerShell
        "Get-Together",
        "Get-Together (Samstag)",
        "Start-Service\nEnd-Service",
        "Start-Service (neu)",
        "Start-Service | 5 CHF",
        // Ruby
        "if you are late\ncall me\nend",
        "while waiting\nread a book\nend",
        "class A < B",
        "A = { |x| < 1 }",
        // Rust
        "panic! (just kidding)",
        // Swift
        "guard case closed",
        "case .pdf files are broken",
        "import Testing",
        "#define your goals early",
        "@property\nplease call me back",
        "let me: any time is fine",
        "See the list:\n@use \"good words\"",
    ])
    func notesThatResembleOneRuleAreNoCode(text: String) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
    }

    /// Code of languages ClipKnot does not offer, or of one that shares a form with another.
    @Test(arguments: [
        ("pub struct Px { width: u32 }", SnippetLanguage.plaintext),
        ("pub struct Px {\n    width: u32\n}", .plaintext),
        ("public struct Px { width: 3 }", .plaintext),
        ("abstract class Px { width: 3 }", .plaintext),
        ("declare class Px { width: 3 }", .plaintext),
        ("Px { width: 3 }", .plaintext),
        ("Rectangle {\n    width: 100\n    color: \"red\"\n}", .plaintext),
        ("type Box {\n  width: Int\n}", .plaintext),
        ("if x then\n  print(x)\nend", .plaintext),
        ("while x > 1\n  x -= 1\nend", .plaintext),
        ("if test $x = 1\n  echo a\nend", .plaintext),
        ("module Shapes\nexport area\nend", .plaintext),
        ("local json = require(\"json\")\nrequire \"setup\"", .plaintext),
        ("defmodule Demo do\n  def run(x) do\n    x\n  end\nend", .plaintext),
        ("my $user = shift;\n$user->save();", .plaintext),
        ("sub save {\n    $count = 1;\n}", .plaintext),
        ("procedure Show(text: string);\nvar\n  Name: string;", .plaintext),
        ("for i := 1 to 10 do", .plaintext),
        ("total := Sum(1, 2);", .plaintext),
        ("const std = @import(\"std\");", .plaintext),
        ("pub fn main() !void {\n}", .plaintext),
        ("var f = (int x) => x + 1;", .plaintext),
        ("let today: Date = new Date()", .plaintext),
        ("struct Marker;", .plaintext),
        ("use std::thread;", .rust),
        ("match Shape::load() {\n    _ => {}\n}\nlet mut x = 1;", .rust),
        ("try:\n    run()\nexcept:\n    pass", .python),
        ("class Color(Enum):\n    RED = 1", .python),
        ("class Point:\n    x: int\n    y: int = 0", .python),
        ("from flask import Flask", .python),
        ("(a: number, b: number) => a + b", .typescript),
        ("function add(a: number, b: number) {\n  return a + b;\n}", .typescript),
        ("ul li, .a > b {\n  margin: 0\n}", .css),
        ("items.map { |item| item.name }", .ruby),
        ("Get-Date", .powershell),
    ])
    func formsSharedWithOtherLanguagesProveNothing(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == expected)
    }

    @Test func featuresOfUnrelatedLanguagesCancelEachOther() {
        let python = "def add(a, b):\n    return a + b"
        let rust = "fn main() {\n    let mut x = 5;\n}"

        #expect(SnippetLanguageDetector.detect(python) == .python)
        #expect(SnippetLanguageDetector.detect(rust) == .rust)
        #expect(SnippetLanguageDetector.detect(python + "\n\n" + rust) == nil)
    }

    @Test func lineBreaksAndSurroundingSpaceDoNotChangeTheVerdict() {
        for example in NewLanguageExamples.positive {
            let windows =
                "\r\n\r\n" + example.text.replacingOccurrences(of: "\n", with: "  \r\n") + " \r\n"
            #expect(
                SnippetLanguageDetector.detect(windows) == example.language,
                "\(example.testDescription)")
        }
    }

    @Test func onlyTheStartOfALongTextIsInspected() {
        let filler = String(
            repeating: "word\n", count: SnippetFilter.Threshold.maximumInspectedLines)
        let items = String(repeating: "  <item>1</item>\n", count: 200)

        #expect(SnippetLanguageDetector.detect(filler + "#include <stdio.h>") == nil)
        #expect(SnippetLanguageDetector.detect("#include <stdio.h>\n" + filler) == .c)
        #expect(SnippetLanguageDetector.detect("<items>\n" + items + "</items>") == .xml)
    }

    @Test func textOverTheSizeLimitIsNotInspected() {
        let head = "#include <stdio.h>\n"
        let limit = SnippetFilter.Threshold.maximumBytes
        let fitting = head + String(repeating: "a", count: limit - head.utf8.count)

        #expect(SnippetLanguageDetector.detect(fitting) == .c)
        #expect(SnippetLanguageDetector.detect(fitting + "a") == nil)
    }

    @Test func hugeInputReturnsInBoundedTime() {
        let text = String(repeating: "const a = b;\n", count: 200_000)

        // Refused early: the text is far over the size limit.
        WorkMeter.expectWork(
            atMost: WorkCount(
                regions: 75_000, regexCharacters: 1_000, regexBacktracking: 100,
                allocatedBytes: 100_000)
        ) {
            #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
        }
    }

    @Test(
        .serialized,
        arguments: [
            "<", "<a ", "<a b=\"", "<!--", "<a>", "<?php ", "{ ", "(", "[", "[](", "```\n", "\"",
            "\\(",
            "**", "a::", "a, ", "$a = ", "$a->", "import ", "from a import b, ", "function (",
            "fn a<",
            "def a(", "class A ", "std::", "public ", "const a ", "| --- ", "a.b.", ":= ", "/*",
            "[[a\n", "a = [\n", "a {", "a {\n", "template <", "func a(b ", "func a(b c, ",
            "Get-A -",
            "- [ ] ", "int *", "\t", " ", "\n", "é", "let a: [", "std::map ", "a(b: string ",
            "if a := ", "@State(", "FROM a:b ",
            "a:", "case ", "if $", "def a()->", "color: ", "a = new ", "resource \"a\" ",
        ])
    func hostileInputsBelowTheSizeLimitStayFast(unit: String) {
        // Sixty full lines, the most the rules ever look at.
        func texts(_ halves: Int) -> [String] {
            let (long, wide) = hostileShapes(unit, halves: halves, lineLength: 540)
            return [long, wide, "x " + wide]
        }

        WorkMeter.expectLinearGrowth(
            from: texts(1), to: texts(2),
            atMost: WorkCount(
                regions: 28_000_000, regexCharacters: 14_000_000, regexBacktracking: 560_000,
                allocatedBytes: 520_000_000)
        ) { texts in
            for text in texts { _ = SnippetLanguageDetector.detect(text) }
        }
    }
}
