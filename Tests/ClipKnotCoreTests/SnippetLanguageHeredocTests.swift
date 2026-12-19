import Foundation
import Testing

@testable import ClipKnotCore

/// The body of a shell heredoc is a file of its own and says nothing about the script.
@Suite struct SnippetLanguageHeredocTests {
    @Test(arguments: [
        "cat > app.py <<'EOF'\nimport os\nprint(os.getcwd())\nEOF",
        "cat > index.js <<EOF\nconst a = 1;\nEOF",
        "cat <<EOF > index.js\nconst a = 1;\nEOF",
        "cat << \"END\" >> app.py\nimport os\nEND",
        "cat <<\\EOF\nimport os\nEOF",
        "cat <<-EOF > app.py\n\timport os\n\tEOF",
        "tee app.py <<EOF\nimport os\nEOF",
        "sudo tee /etc/app.py <<'PY' > /dev/null\nimport os\nPY",
        "sudo -u app tee app.py <<EOF\nimport os\nEOF",
        "python3 - <<'PY'\nimport os\nprint(os.getcwd())\nPY",
        "python3 <<PY\nimport os\nPY",
        "ssh host 'bash -s' <<MY_END\nimport os\nMY_END",
        "mycli apply -f - <<EOF\nimport os\nEOF",
        "mkdir -p app && cat > app/a.py <<EOF\nimport os\nEOF",
        "mkdir -p app\ncd app\ncat > a.py <<EOF\nimport os\nEOF\npython3 a.py",
        "#!/bin/bash\nset -e\ncat > a.py <<EOF\nimport os\nEOF\nchmod +x a.py",
        "cat > a.py <<EOF\nimport os\nEOF\ncat > b.js <<EOF\nconst a = 1;\nEOF",
        "if [ -f a ]; then\n  cat > a.py <<EOF\nimport os\nEOF\nfi",
        "code=$(cat <<EOF\nimport os\nEOF\n)",
        "cat > index.html <<EOF\n<!DOCTYPE html>\n<html>\n<body><p>Hi</p></body>\n</html>\nEOF",
        "cat > pom.xml <<EOF\n<note><to>Ada</to></note>\nEOF",
        "cat > README.md <<EOF\n## Setup\n\n- [x] one\n\n```sh\nls\n```\nEOF",
        "cat > a.php <<EOF\n<?php\necho 'hi';\nEOF",
        // The copy ends inside the body.
        "cat > app.py <<EOF\nimport os",
        "mkdir app\ncat > app.py <<EOF\n" + String(repeating: "import os\n", count: 80) + "EOF",
    ])
    func theBodyOfAShellHeredocIsNoEvidence(text: String) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == .plaintext)
    }

    @Test(arguments: [
        ("<?php\n$a = <<<EOT\nimport os\nEOT;\necho $a;", SnippetLanguage.php),
        ("$a = <<<EOT\nHello\nEOT;\n$this->show($a);", .php),
        ("class Report\n  def sql\n    <<~SQL\n      SELECT 1\n    SQL\n  end\nend", .ruby),
        ("require 'pg'\ndb.exec <<-SQL\n  SELECT 1\nSQL", .ruby),
        ("puts <<EOF\nHello\nEOF\nitems.each do |item|\n  puts item\nend", .ruby),
        ("int main(void) {\n    int b = a << EOF;\n    return b;\n}", .c),
        (
            "resource \"a_b\" \"c\" {\n  user_data = <<-EOF\n    #!/bin/bash\n"
                + "    cat > a.py <<PY\n    import os\n    PY\n  EOF\n}",
            .hcl
        ),
        ("FROM node:20\nRUN <<EOF\nnpm ci\nEOF\nCMD [\"node\"]", .dockerfile),
        ("FROM python:3\nRUN python3 <<EOF\nimport os\nprint(os.getcwd())\nEOF", .dockerfile),
        ("FROM python:3\nRUN cat <<EOF > a.py\nimport os\nEOF\nCMD [\"a\"]", .dockerfile),
        ("FROM nginx:1\nCOPY <<EOF /index.html\n<html><p>Hi</p></html>\nEOF", .dockerfile),
        ("Run this:\n\n```sh\ncat > a.py <<EOF\nimport os\nEOF\n```\n\nDone.", .markdown),
        ("Run this:\n\n```sh\ncat > a.py <<EOF\nimport os\n```\n\n## Next\n\n- one", .markdown),
        ("const script = `\ncat > a.py <<EOF\nimport os\nEOF\n`;\nconst a = 1;", .javascript),
        ("<pre>\ncat > a.py <<EOF\nimport os\nEOF\n</pre>", .html),
    ])
    func otherLanguagesWithAHeredocKeepTheirs(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.detect(text) == expected)
    }

    @Test(
        .serialized,
        arguments: [
            "cat <<A\n", "cat <<A ", "<<", "<<A", "<< A | ", "sudo -u ", "a=b ", "a -b ", "| cat ",
            "cat <<A\nA\n", "; ", "$(cat ", "> a ",
        ])
    func hostileHeredocsStayFast(unit: String) {
        let long = String(
            repeating: unit, count: SnippetFilter.Threshold.maximumBytes / unit.utf8.count)
        let line = String(
            repeating: unit.filter { $0 != "\n" },
            count: SnippetLanguageDetector.maximumLineLength / unit.utf8.count)
        let wide = String(repeating: line + " <<A\n", count: 60)
        let started = Date()

        for text in [long, wide] { _ = SnippetLanguageDetector.detect(text) }

        #expect(Date().timeIntervalSince(started) < PerformanceBudget.limit(0.5))
    }
}
