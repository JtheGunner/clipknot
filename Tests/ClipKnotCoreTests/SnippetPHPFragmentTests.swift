import Foundation
import Testing

@testable import ClipKnotCore

/// Excerpts of PHP files without `<?php`, and code of other languages that looks like them.
@Suite struct SnippetPHPFragmentTests {
    @Test(arguments: [
        "$user = User::find($id);\nif ($user === null) {\n    abort(404);\n}",
        "$user = User::find($id);\nif ($user === null) {\nabort(404);",
        "$items = array_map(fn ($x) => $x * 2, $values);",
        "return $this->belongsTo(Company::class);",
        // `$this->`
        "return $this->name;",
        "return $this->name; // the display name",
        "return $this->hasMany(Post::class)\n    ->latest();",
        "$total = $this->price * $this->quantity;",
        "$data['total'] = $this->total();",
        "if ($this->isActive()) {\n    run();\n}",
        "} elseif (! $this->isActive()) {",
        "abort_unless($this->isActive(), 403);",
        "'name' => $this->name,\n'email' => $this->email,",
        // `::class`
        "Route::get('/users', [UserController::class, 'index']);",
        "Route::resource('users', UserController::class);",
        "$service = app(UserService::class);",
        "app(UserService::class)->run();",
        "User::class => UserPolicy::class,",
        "'user' => User::class,",
        "App\\Providers\\EventServiceProvider::class,",
        "return resolve(UserService::class);",
        // `fn (…) =>`
        "fn ($x) => $x * 2",
        "fn (int $x): int => $x * 2;",
        "static fn (User $user) => $user->name,",
        "->map(fn (User $user) => $user->name)",
        "return array_filter($rows, fn ($row) => $row > 1);",
        "usort($rows, fn ($a, $b) => $a <=> $b);",
        "Cache::remember('users', 60, fn () => load());",
        "'count' => fn () => 1,",
        // `===`
        "if ($user->role === 'admin') {",
        "if ($status === Status::Active) {",
        "if ($this->status !== self::ACTIVE) {",
        "return $a->id === $b->id;",
        "$isOwner = $post->user_id === $user->id;",
        "if (Status::Active === $status) {",
        "return $status === Status::Active; // not archived",
        // A slash or an address in a string starts no comment.
        "return 100 / $this->total;",
        "return 'https://example.com/' . $this->path;",
        // Static calls and `?->`
        "$user = User::find($id);",
        "$user = \\App\\Models\\User::find($id);",
        "$user = User::create([\n    'name' => 'Ada',\n]);",
        "$users = User::where('active', true)\n    ->get();",
        "$name = $user?->name;",
    ])
    func fragmentsWithoutATagArePHP(text: String) {
        #expect(SnippetLanguageDetector.detect(text) == .php)
    }

    @Test(arguments: [
        // PowerShell
        "$items = $values | ForEach-Object { $_ * 2 }",
        "$user = [User]::Find($id)\nif ($user -eq $null) {\n    exit 404\n}",
        "return $this.Name;",
        "if ($this.Status -eq [Status]::Active) {\n    return $this.Name\n}",
        "$type = [User]::class",
        "$text = \"User::class\"",
        "$text = \"fn ($x) => $x\";",
        // Perl
        "my $user = User::find($id);\nif (!defined $user) {\n    die;\n}",
        "$self->save($id);",
        "$self->{name} = 'Ada';",
        "$self->{count}++;\n$user->save();",
        "return $self->name;",
        "return $self->belongs_to('Company');",
        "$user->save();\nif ($name eq $other) {\n    exit;\n}",
        "foreach my $row (@rows) {\n    $row->save();\n}",
        "unless ($ready) {\n    $app->run();\n}",
        "$total = List::Util::sum(@values);",
        "$low = POSIX::floor($value);",
        "$copy = Storable::dclone($data);",
        "$text = JSON::encode_json($data);",
        "$data = JSON::decode_json($text);",
        "$text = JSON::to_json($data);",
        "$text = JSON::XS::encode_json($data);",
        "$user = User::find($id) or die \"none\";",
        "$user = User::create({ name => 'Ada' });",
        "$count = Rows::count(\\@rows);",
        "@items = map { $_ * 2 } @values;",
        // Shell
        "user=$(find_user \"$id\")\nif [ \"$user\" = \"\" ]; then\n  exit 1\nfi",
        "if [[ $user == null ]]; then\n  return 1\nfi",
        "echo \"$this->name\"",
        "echo 'return $this->name;'",
        "grep -rn 'User::class' app",
        // JavaScript
        "if ($user === null) {\n  abort(404);\n}",
        "$items = values.map(($x) => $x * 2);",
        "$items = values.map(fn);\nif ($items.length === 0) {\n  run();\n}",
        "return $this.belongsTo(Company);",
        "$this.fn(($x) => $x * 2);",
        "run($x, fn($y, () => 1));",
        "const text = \"return $this->name;\";",
        "log(\"fn ($x) => $x\");",
        "return $a.id === $b.id;",
        "return a === b; // same as Foo::bar",
        "return $a === b; // same as Foo::bar",
        "return total; // was $this->total",
        "return total; // was $this->total;",
        "run(total); // was fn ($x) => $x",
        "$list.run(); // total = $this->total;",
        "return total; // was User::class;",
        "run(total); // was app(User::class)->run()",
        // Ruby
        "$user = User::find($id)\nif $user === nil\n  abort\nend",
        "$items = values.map { |x| x * 2 }",
        "$items = values.map(&fn)",
        "return self.belongs_to(Company)",
        "belongs_to :company, class_name: Company::Base",
        "return true if Status::ACTIVE === $status",
        "assert(Net::HTTPSuccess === response)",
        "assert(Net::HTTPSuccess === $response)",
        "if (Net::HTTPSuccess === response)\n  run\nend",
        // Kotlin shares `::class`.
        "return get(User::class)",
        "@Throws(IOException::class)",
        "if (error::class === IOException::class) {",
        "if (error::class === IOException::class) {\n    run()\n}",
        "listOf(\n    User::class,\n    Post::class,\n)",
        // Notes
        "Call $this->save() before you return.",
        "In PHP 7.4, fn ($x) => $x * 2 is a short closure.",
        "Use User::class instead of a string.",
    ])
    func similarCodeIsNoPHP(text: String) {
        #expect(SnippetLanguageDetector.detect(text) != .php)
    }

    /// The signs of Perl and PHP must not take the language of a text that had one.
    @Test(arguments: [
        ("const text = \"return $this->name;\";", SnippetLanguage.javascript),
        ("const type = \"User::class\";", .javascript),
        ("$items = @(1)\nif ($items -eq $null) {\n    exit 404\n}", .powershell),
        ("val type = User::class", .kotlin),
        ("items.map { |x| x === $other }", .ruby),
        ("def check(response)\n  assert(Net::HTTPSuccess === response)\nend", .ruby),
        ("def check(response)\n  if (Net::HTTPSuccess === response)\n    run\n  end\nend", .ruby),
        ("$self = $this;\n$self->run();\n$this->stop();", .php),
        ("$row->{$name} = 1;\n$row->save();", .php),
    ])
    func otherCodeKeepsItsLanguage(text: String, expected: SnippetLanguage) {
        #expect(SnippetLanguageDetector.detect(text) == expected)
    }

    /// `SnippetFilter` decides first and also controls automatic capture, so this stays.
    @Test func aLoneEchoStaysShell() {
        #expect(SnippetFilter.evaluate("echo $this->title;") == .shell)
        #expect(SnippetLanguageDetector.detect("echo $this->title;") == .shell)
        #expect(SnippetLanguageDetector.detect("if ($a) {\n    echo $this->title;\n}") == .php)
    }

    @Test(
        .serialized,
        arguments: [
            "return $this-> ", "return $this->a ", "$a = A::b(", "$a = A::b(c, ", "$a = fn (",
            "a(fn ($a", "a(fn ($a) ", "a('", "a(\"\\", "a(''", "if ($a->b === ", "return a::class ",
            "'a' => ", "A::b(C::class ", "; // ", "$a->{b", "return a/ ", "return $a === A::b ",
            "a(b::class)", "if ($a eq", "unless (", "a\\",
            "$a = A::b()\n",
        ])
    func hostileFragmentsStayFast(unit: String) {
        let long = String(
            repeating: unit, count: SnippetFilter.Threshold.maximumBytes / unit.utf8.count)
        let line = String(
            repeating: unit.filter { $0 != "\n" },
            count: SnippetLanguageDetector.maximumLineLength / unit.utf8.count)
        let wide = String(repeating: line + "\n", count: 60)
        let started = Date()

        for text in [long, wide, "return " + long] { _ = SnippetLanguageDetector.detect(text) }

        #expect(Date().timeIntervalSince(started) < PerformanceBudget.limit(0.5))
    }
}
