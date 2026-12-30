import Foundation
import Testing

@testable import ClipKnotCore

/// C++, PHP, Ruby and Rust all write `Type::name(`. Only a definition makes it C++.
@Suite struct SnippetScopeOperatorTests {
    @Test(arguments: [
        "Route::get('/a', function () {",
        "Route::get('/a', function () {\n    return view('a');\n});",
        "Route::get(\"/a\", function () {\n    return view(\"a\");\n});",
        "Route::middleware('auth')->group(function () {",
        "Route::middleware(AUTH)->group(function () {\n    Route::get(HOME, 'show');\n});",
        "Cache::remember('k', 60, function () {",
        "Cache::remember(KEY, TTL, function () {\n    return 1;\n});",
        "Cache::remember($key, 60, function () use ($id) {\n    return $id;\n});",
        "Cache::remember('k', 60, static function () {\n    return 1;\n});",
        "Cache::remember('k', 60, static function () use ($x): int {\n    return $x;\n});",
        "DB::transaction(function () {\n    run();\n});",
        "DB::transaction(function () use ($order) {\n    $order = 1;\n});",
        "Collection::times(3, fn () => match (true) {\n    default => 1,\n});",
        "Arr::map($rows, fn ($row) => match ($row) {\n    default => 1,\n});",
        "return Cache::remember('k', 60, function () {\n    return 1;\n});",
        "if (READY\n    && Auth::check()) {\n    run();\n}",
    ])
    func staticCallsOfPHPAreNoCpp(text: String) {
        let language = SnippetLanguageDetector.suggestion(for: text)
        #expect([.php, .plaintext].contains(language), "\(language)")
    }

    @Test(arguments: [
        "thread::spawn(move || match rx.recv() {\n    _ => {}\n});",
        "Shape::load(move |x| if x.ready() {\n    1\n});",
        "    && Shape::check(x) {\n    run();\n}",
        "pub(crate) use std::thread;",
        "pub(in crate::a) use std::string;",
        "mod tests { use std::thread; }",
    ])
    func pathsOfRustAreNoCpp(text: String) {
        let language = SnippetLanguageDetector.suggestion(for: text)
        #expect([.rust, .plaintext].contains(language), "\(language)")
    }

    @Test(arguments: [
        "Timeout::timeout(5) {\n  sleep 1\n}",
        "Dir::chdir(path) {\n  puts Dir.pwd\n}",
        "Timeout::timeout(limit(1)) {\n  sleep 1\n}",
    ])
    func blocksOfRubyAreNoCpp(text: String) {
        let language = SnippetLanguageDetector.suggestion(for: text)
        #expect([.ruby, .plaintext].contains(language), "\(language)")
    }

    @Test(arguments: [
        "void Foo::bar() {",
        "void Foo::bar(int x) const {",
        "void\nFoo::bar(int x) {",
        "    void Foo::bar(int x) {\n        run(x);\n    }",
        "int Foo::size() const {\n    return 1;\n}",
        "std::string Foo::name(const std::string& prefix) const {",
        "Foo* Foo::clone(int depth = 1) {",
        "std::vector<int> Foo::list(std::map<int, int> a) {",
        "void Foo::onDone(std::function<void(int)> callback) {",
        "void Foo::onDone(void (*callback)(int), int x) {",
        "auto Foo::size() const -> std::size_t {",
        "auto Foo::size(int x) -> int {",
        "void Foo::swap(Foo& other) noexcept {",
        "void Foo::swap(Foo& other) noexcept(true) {",
        "Foo::Foo() {",
        "Foo::Foo(const std::string& name) {",
        "Foo::Foo(int x) : x_(x) {",
        "Foo::Foo(int x) : Base(x), name_(\"a\"), y_{2} {",
        "Foo::~Foo() {",
        "Foo::~Foo() noexcept {",
    ])
    func methodDefinitionsAreCpp(text: String) {
        #expect(SnippetLanguageDetector.detect(text) == .cpp)
    }

    @Test(arguments: [
        ("use std::thread;", SnippetLanguage.rust),
        ("pub(crate) use std::thread;", .rust),
        ("std::thread worker(run);", .cpp),
        ("std::sort(a.begin(), a.end());", .cpp),
        ("$user = User::find(1);\n$user->name = 'Ada';", .php),
        ("class Job < Base::Worker\n  def run\n    1\n  end\nend", .ruby),
        ("$root = [Math]::Round(1.5)", .powershell),
    ])
    func otherUsesOfTheOperatorKeepTheirLanguage(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.detect(text) == expected)
    }

    @Test(arguments: [
        ("int *p = new int[5];\ndelete[] p;", SnippetLanguage.cpp),
        ("int *p = new int[5];", .cpp),
        ("int* p = new int;\ndelete p;", .cpp),
        ("Foo *foo = new ns::Foo(1);", .cpp),
        ("delete[] p;", .cpp),
        ("int *p = nullptr;", .cpp),
        ("char *s = nullptr, *t = nullptr;", .cpp),
        ("if (p == nullptr) {", .cpp),
        ("return nullptr;", .cpp),
        ("int *p = 0;\nrun(p, nullptr);", .cpp),
        ("int x = static_cast<int>(y);", .cpp),
        ("int *p = reinterpret_cast<int*>(q);", .cpp),
        ("constexpr int size = 5;", .cpp),
        // Languages with `new` and `delete`, and C without them
        ("int *p = NULL;", .c),
        ("int *p = malloc(4);\nfree(p);", .c),
        ("int[] a = new int[5];", .plaintext),
        ("import java.util.List;\nList<String> a = new ArrayList<>();", .java),
        ("using System;\nvar a = new int[5];", .csharp),
        ("const a = new Map();\ndelete a.b;", .javascript),
        ("delete a[0];", .plaintext),
        ("const a: string[] = new Array(5);\ndelete a[0];", .typescript),
        ("$a = new Foo();\n$a->delete();", .php),
        ("nullptr is a word", .plaintext),
        ("Use nullptr (not NULL) here;", .plaintext),
    ])
    func memoryWordsOfCppAreCpp(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.suggestion(for: text) == expected)
    }

    @Test(
        .serialized,
        arguments: [
            "= nullptr", "(nullptr, ", "a *b = new ", "a::b<", "delete[] ", "constexpr a ",
            "A::", "A::A(", "A::A(()", "A::A() : ", "A::A() : a(b) ", "void A::b(", "A::A(a, ",
            "void A::b((", "void A::b() const ", "void A::b() -> ", "use std::", "A::A()\n",
            "A::A(((a)))", "void A::b((()))\n",
        ])
    func hostileScopesStayFast(unit: String) {
        func texts(_ halves: Int) -> [String] {
            let count = (SnippetFilter.Threshold.maximumBytes - 10) * halves / 2 / unit.utf8.count
            let long = String(repeating: unit, count: count)
            let line = String(
                repeating: unit,
                count: SnippetLanguageDetector.maximumLineLength / unit.utf8.count)
            let lines = Array(repeating: line, count: 60 * halves).joined(separator: "\n")
            return [long, "void " + long, lines]
        }

        WorkMeter.expectLinearGrowth(
            from: texts(1), to: texts(2),
            atMost: WorkCount(
                regions: 15_000_000, regexCharacters: 3_900_000, regexBacktracking: 6_300,
                allocatedBytes: 130_000_000)
        ) { texts in
            for text in texts { _ = SnippetLanguageDetector.detect(text) }
        }
    }
}
