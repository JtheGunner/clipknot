import Foundation

/// Line starts that only one language family writes. One sign is enough, so anything two
/// unrelated languages share (`public class Demo {`, `let x = 5`, `import Data`) is left out.
/// Words alone never count, because notes and sentences contain them too: a sign needs the
/// punctuation that makes them code.
///
/// The patterns see at most `maximumInspectedLines` lines of limited length. They are anchored
/// to the start of a line and use bounded or possessive quantifiers, so no input makes them slow.
enum SnippetLanguageSigns {
    /// The languages with a sign in `code`, none when it is written in an unknown language.
    static func languages(in code: String) -> Set<SnippetLanguage> {
        guard !hasUnknownLanguage(code) else { return [] }
        let code = removingSharedImports(from: code)
        return Set(signs.filter { SnippetFilter.matches($0.regex, code) }.map(\.language))
    }

    /// Python and Swift both have `import os`, so it says nothing next to Swift code.
    private static func removingSharedImports(from code: String) -> String {
        guard SnippetFilter.matches(swiftLine, code) else { return code }
        return sharedImport.stringByReplacingMatches(
            in: code, range: NSRange(code.startIndex..., in: code), withTemplate: "")
    }

    private static let sharedImport = SnippetFilter.regex(
        #"(?m)^\h*+import\h++os(?:\.\w++)?$"#)
    private static let swiftLine = lineStart(anyOf: [
        swiftImport,
        swiftModifiers + #"(?:let\h+(?!mut\b)|(?:func|struct|extension|protocol)\h)"#,
    ])

    static func hasUnknownLanguage(_ code: String) -> Bool {
        SnippetFilter.matches(unknownLanguage, code)
    }

    private static let signs: [(language: SnippetLanguage, regex: NSRegularExpression)] =
        patterns.map { ($0, lineStart(anyOf: $1)) }

    private static let unknownLanguage = lineStart(anyOf: unknown)

    private static func lineStart(anyOf alternatives: [String]) -> NSRegularExpression {
        SnippetFilter.regex("(?m)^\\h*+(?:" + alternatives.joined(separator: "|") + ")")
    }

    private static let patterns: [(SnippetLanguage, [String])] = [
        (.c, c), (.cpp, cpp), (.csharp, csharp), (.css, css), (.go, go), (.hcl, hcl),
        (.java, java), (.javascript, javascript), (.kotlin, kotlin), (.php, php),
        (.powershell, powershell), (.python, python), (.ruby, ruby), (.rust, rust),
        (.scss, scss), (.swift, swift), (.typescript, typescript),
    ]

    /// Languages ClipKnot does not offer but whose code resembles one it does. Their signs make
    /// every other sign in the text worthless.
    private static let unknown = [
        // Perl
        #"(?:my|our)\h+[$@%(]\h*[$@%]?\w"#,
        #"use\h+(?:strict|warnings)\b"#,
        #"sub\h+\w+\h*\{$"#,
        #"package\h+[A-Z]\w*+(?:::\w+)*+;"#,
        #"for(?:each)?\h+my\h+\$\w"#,
        #"unless\h*\([^\n]{1,300}\{$"#,
        #"(?:\}\h*)?(?:if|elsif|while)\h*\([^\n"']{0,200}?\$\w[^\n"']{0,100}?\h(?:eq|ne|=~)\h"#,
        // PHP writes a variable or a string between these braces.
        #"[^\n"']{0,300}?\$\w++->\{\w++\}"#,
        // Ruby also writes `@sum = (a + b) * 2`, but without a semicolon.
        #"[@%][A-Za-z_]\w*\h*=\h*\((?:$|[^\n]{0,400}[;,]$)"#,
        #"\}?\h*elsif\h*\([^\n]{1,300}\{$"#,
        // Lua and Julia
        #"local\h+(?:function\h|\w+(?:,\h*\w+)*+\h+=\h)"#,
        #"(?:if|elseif)\h[^\n]{1,300}\hthen$"#,
        #"function\h+[\w.:]+\([^\n]{0,300}\)$(?=[\s\S]*^\h*+end$)"#,
        // Elixir
        #"def(?:module|p)?\h[^\n]{1,300}\hdo$"#,
        // Scala
        #"case\h+class\h+\w"#,
        #"object\h+\w+\h+extends\h"#,
        #"def\h+\w+(?:\([^\n]{0,200}\))?\h*:\h*[A-Z][\w\[\], ]{0,100}="#,
        // Pascal
        #"procedure\h+[\w.]+\h*(?:\([^\n]{0,300}\))?\h*;$"#,
        #"function\h+[\w.]+\h*(?:\([^\n]{0,300}\))?\h*:\h*[A-Z]\w*\h*;$"#,
        #"\w+\h*:=[^\n]{1,400};$"#,
        #"for\h+\w+\h*:=[^\n]{1,200}\h(?:to|downto)\h"#,
        // Zig
        #"(?:pub\h+)?const\h+\w+\h*=\h*@import\("#,
        #"(?:pub\h+)?fn\h+\w+\([^\n]{0,300}\)\h*!?(?:void|bool|[iu]\d+|usize)\h*\{"#,
        // R
        #"[\w.]+\h*<-\h*function\h*\("#,
    ]

    private static let c = [
        #"#\h*include\h*[<"][\w./+-]+\.h[>"]"#,
        #"#\h*(?:ifdef|ifndef)\h+\w+$"#,
        // A lower-case name before a word could be a hashtag ("#define your goals").
        #"#\h*define\h+(?:[A-Z_][A-Z0-9_]*+(?:\([^)\n]*+\))?\h+\S|\w++(?:\([^)\n]*+\)\h+\S|\h+[\d"'(-]))"#,
        #"typedef\h+(?:struct|enum|union|unsigned|int|char)\b"#,
        // Two names: `struct Marker;` is Rust as well.
        #"struct\h+\w++\h*+(?:\*\h*)?\w+\h*[;=]"#,
        #"int\h+main\h*\((?:void|int\h|\))"#,
        #"(?:(?:static|const|unsigned)\h+){0,3}(?:char|int|long|float|double)\h+\w++\[\h*\w+\h*\]\h*[;=]"#,
        #"(?:(?:static|const|unsigned)\h+){0,3}(?:char|int|long|float|double|void|size_t|FILE)\h*\*{1,2}\h*\w+\h*(?:;|[=,(][^\n]{0,400}[;{]$)"#,
        #"(?:fprintf\h*\(\h*std(?:err|out)\b|(?:scanf|memset|memcpy)\h*\([^\n]{0,300}\);)"#,
    ]

    /// A closed parameter list. A call whose last argument is a closure is still open at the end of
    /// its line: `Route::get('/a', function () {`.
    private static let cppParameters =
        #"\((?:[^\n;()$'"|]|\((?:[^\n;()$'"|]|\([^\n;()$'"|]*+\))*+\))*+\)\h*+"#

    private static let cppQualifiers =
        #"(?:const\b\h*+)?(?:noexcept\b(?:\([^\n;()]*+\))?\h*+)?(?:->\h*+[\w:<>&*, ]++)?"#

    private static let cpp = [
        #"#\h*include\h*<[a-z_]+>"#,
        #"#\h*include\h*"[\w./+-]+\.hpp""#,
        #"using\h+namespace\h+[\w:]+;"#,
        #"template\h*<\h*(?:typename|class)\h"#,
        // Rust imports from `std::` too.
        #"(?!(?:pub(?:\([^\n)]{1,60}\))?\h+)?use\h)[^\n"]{0,300}?(?<!\buse )\bstd::(?:cout|cin|cerr|endl|string|string_view|vector|map|set|unordered_map|array|pair|optional|function|move|sort|thread|mutex|(?:unique|shared)_ptr|make_(?:unique|shared|pair))\b(?!::)[^\n]{0,400}[;{]$"#,
        #"(?:cout\h*<<|cin\h*>>)"#,
        // Many languages have `new` and `delete`, but only C++ uses them for pointers and arrays.
        #"(?:const\h+)?\w[\w:<>]*+\h*+\*{1,2}\h*+(?:const\h+)?\w+\h*=\h*new\h+[\w:]"#,
        #"delete\h*\[\]\h*[\w(*][^\n;]{0,200};"#,
        #"[^\n"']{0,300}?(?:[=(,:?]\h?|\breturn\h)nullptr(?:;|\h*[;,):?&|][^\n]{0,300}[;{])$"#,
        #"[^\n"']{0,300}?\b(?:static|dynamic|reinterpret|const)_cast<\w[^\n]{0,300}[;{]$"#,
        #"(?:static\h+)?constexpr\h+\w[^\n]{0,300}?[=({][^\n]{0,300}[;{]$"#,
        #"(?:const\h+)?auto\h*[&*]{0,2}\h*\w+\h*=[^\n]{1,400}[;{(]$"#,
        #"(?:class|struct)\h+\w++\h*(?:final\h*)?:\h*(?:public|private|protected)\h+\w[^\n]{0,200}\n?\h*\{"#,
        #"(?:public|private|protected):\n+\h*(?:~?\w+\(|(?:explicit|virtual|static|const|void|bool|int|char|float|double|auto|unsigned|size_t)\h|std::)[^\n]{0,300}[;{]$"#,
        #"(?!(?:match|if|while|for|return|else)\b)\w[\w:<>&*]*+\h++\w++::~?\w++"# + cppParameters
            + cppQualifiers + #"\{$"#,
        #"(?:void|bool|char|int|long|float|double|auto|size_t)\n\w++::\w++"# + cppParameters
            + cppQualifiers + #"\{$"#,
        // Without a return type only a constructor or destructor is a definition. Anything else
        // is a call with a block or closure in PHP, Ruby or Rust.
        #"(?<class>\w++)::~?\k<class>"# + cppParameters + cppQualifiers
            + #"(?::\h*\w[^\n;]{0,300}[)}]\h*)?\{$"#,
    ]

    private static let csharp = [
        #"using\h+(?:static\h+)?(?:(?:System|Microsoft|UnityEngine|Newtonsoft|Xunit|NUnit|Moq)(?:\.\w++)*+|[A-Z]\w*+(?:\.\w++)++);$"#,
        #"namespace\h+[A-Z]\w*+(?:\.\w++)++\h*[;{]?$"#,
        #"Console\.(?:Write|WriteLine|ReadLine)\("#,
        #"[\w<>\[\]?, ]{1,200}\{\h*get;"#,
        #"(?:(?:public|private|internal)\h+)?static\h+(?:async\h+)?(?:void|int|Task)\h+Main\("#,
        #"(?:public|private|protected|internal)\h[^\n(]{0,60}\basync\h+Task\b"#,
        #"foreach\h*\(\h*[\w<>.]+\h+\w+\h+in\h"#,
        #"(?:var|string)\h+\w+\h*=\h*\$""#,
    ]

    private static let cssProperty =
        #"(?:--[\w-]+|(?:color|background|margin|padding|font|border|outline|text|flex|grid|list-style|overflow|transition|animation|align|justify|place|box)(?:-[a-z-]+)?|(?:min-|max-)?(?:width|height)|display|position|top|left|right|bottom|gap|opacity|z-index|transform|cursor|line-height|letter-spacing|white-space|content|visibility|float|clear|fill|stroke|src)"#

    /// How a selector starts. Any other word in front of `{` names a type, a function or a block
    /// of another language.
    private static let cssSelectorStart =
        #"(?:[.#][A-Za-z_-]|::?[a-z-]|\[[a-z]|\*(?=\h*[{,:.>+~])|(?:html|body|div|span|p|a|ul|ol|li|dl|dt|dd|h[1-6]|table|thead|tbody|tfoot|tr|td|th|form|input|button|select|textarea|label|img|svg|video|audio|canvas|iframe|header|footer|nav|main|section|article|aside|figure|figcaption|blockquote|pre|code|hr|strong|em|small|b|i|q|s|u|sub|sup|details|summary|fieldset|legend|dialog|picture|[a-z]+-[a-z-]+)(?=[\h.#:\[>+~,{]))"#

    private static let css = [
        #"@(?:media|supports|container|layer)\b[^\n{};]{0,300}\{"#,
        #"@keyframes\h+[\w-]+\h*\{"#,
        #"@font-face\h*\{"#,
        #"@import\h+url\("#,
        cssSelectorStart + #"[^\n{};=]{0,200}(?<![:(,\h])\h?\{\s*+"# + cssProperty
            // An object of another language separates its members with commas.
            + #"\h*:(?!\h*(?:string|number|boolean|any)\b)[^\n;{}:]{1,300}(?:[;}]|(?<!,)$)"#,
    ]

    private static let scss = [
        #"\$[A-Za-z_][\w-]*\h*:\h+[^\n]{1,300};"#,
        #"@mixin\h+[\w-]+\h*[({]"#,
        #"@include\h+[\w.-]+\h*[;({]"#,
        #"@extend\h+[.%][\w-]+"#,
        #"@(?:use|forward)\h+["'][^"'\n]+["'][^\n;]{0,200};"#,
        #"&[-_][\w-]*[^\n{;]{0,100}\{"#,
        cssProperty + #"\h*:\h*[^\n;$]{0,200}+\$[A-Za-z_][^\n;]{0,200};"#,
        cssSelectorStart + #"[^\n{]{0,200}\{\h*"# + cssProperty
            + #"\h*:\h*[^\n;$]{0,200}+\$[A-Za-z_]"#,
    ]

    private static let go = [
        #"package\h+main$"#,
        #"package\h+\w+\n+(?:import\h+[("]|func\h+(?:\(|\w+\()|type\h+\w+\h+(?:struct|interface|func)\b|(?:var|const)\h+\(|const\h+(?!val\h)\w+[^\n:]{0,100}=|var\h+\w+\h+[\w*\[][^\n:]{0,100}$)"#,
        #"import\h+\(\n+\h*(?:[\w.]+\h+)?""#,
        #"func\h+\(\h*\w+\h+\*?\w+(?:\[\w+\])?\h*\)\h*\w+\("#,
        #"func\h+\w++\((?=[\w, ]{0,60}\w\h+[\w*\[.])[^:\n()]{1,300}+\)[^\n>:]{0,80}\{"#,
        #"func\h+\w++\([^:\n]{0,200}\)\h*(?:\([^\n:]{1,80}\)|\*?(?:error|string|int|bool|byte))\h*\{$"#,
        #"type\h+\w+\h+(?:struct|interface)\h*\{"#,
        #"\w+(?:,\h*\w+){1,4}\h*:=\h"#,
        #"(?:if|for|switch)\h[^\n]{1,200}?:=\h[^\n]{0,300}\{$"#,
        #"[a-z]\w*\h*:=\h*(?:[\w.]{1,100}\(|\[\]|&\w|map\[|\w+\{)"#,
        // Swift compares with `nil` as well, so the error has to be passed on.
        #"if\h+err\h*!=\h*nil\h*\{\n+\h*(?:return\h[^\n]{0,300}\berr\b|log\.\w+\(|panic\(err\b)"#,
        #"(?:defer|go)\h+(?:func\h*\(|\w+\.[\w.]{1,100}\([^\n]{0,200}\)$)"#,
    ]

    private static let hcl = [
        #"(?:resource|data)\h+"[\w-]+"\h+"[\w-]+"\h*\{"#,
        #"(?:variable|output|module|provider)\h+"[\w.-]+"\h*\{"#,
        #"(?:terraform|locals)\h*\{$"#,
    ]

    private static let java = [
        #"import\h+(?:static\h+)?[a-z]\w*+(?:\.\w++)++(?:\.\*)?;$"#,
        #"public\h+static\h+void\h+main\h*\(\h*(?:final\h+)?String\b"#,
        // Without the semicolon it is Kotlin.
        #"System\.(?:out|err)\.print\w*\((?:$|[^\n]{0,400}(?:;|[,+(]$))"#,
        #"@Override$"#,
        #"(?:public|private|protected)\h+(?:static\h+)?final\h+(?:[A-Z][\w.]*(?:<[^\n=;]{1,100}>)?|int|long|double|float|boolean|char|byte|short)(?:\[\])*\h+\w+\h*[=;]"#,
        #"public\h+(?:(?:final|abstract)\h+)?(?:class|interface|enum|record)\h+[A-Z]\w*(?:<[^\n{]{1,100}>)?\h+(?:extends\h+[\w.<>, ]{1,100}\h+)?implements\h+[A-Z]"#,
        #"[\w<>\[\], ]{1,100}\h\w+\h*=\h*new\h+\w+<>\("#,
        #"(?:public|private|protected)\h[^\n;={(]{1,200}\w\([^\n;={]{0,200}\)\h*throws\h+[A-Z]"#,
    ]

    private static let javascript = [
        #"import\h+(?:type\h+)?[\w*{$][^\n;'"]{0,200}\hfrom\h+['"][^'"\n]+['"];?$"#,
        #"\}\h*from\h+['"][^'"\n]+['"];?$"#,
        #"const\h+[a-z_$][\w$]*\h*=\h*[^\n]{1,400};$"#,
        // Swift also writes `let x = await …`.
        #"const\h+[\w$]+\h*=\h*(?:await|async)\h"#,
        #"(?:const|let|var)\h+[\w$]+\h*=\h*(?:(?:async\h+)?function\b|require\()"#,
        // Two words in a row are a typed parameter of C#.
        // `var run = () => …` is C# as well.
        #"(?!var\h+\w+\h*=\h*\(\h*\))(?:const|let|var)\h+[\w$]+\h*=\h*(?:\((?![^()\n]{0,200}\w\h+\w)[^()\n]{0,200}\)|[\w$]+)\h*=>"#,
        #"(?:const|let|var)\h*\{[^\n}]{1,200}\}\h*=\h*\S"#,
        #"const\h*\[[^\n\]]{1,200}\]\h*=\h*\S"#,
        #"console\.(?:log|error|warn|info|debug)\("#,
        #"document\.(?:(?:getElement|querySelector|addEventListener|createElement)\w*\(|body\.\w)"#,
        #"window\.(?:location|addEventListener|document|localStorage)(?:\.\w+)*+\h*[=(]"#,
        #"module\.exports(?:\.\w+)?\h*="#,
        #"export\h+default\h+(?:(?:async\h+)?function\h*\*?\h*\w*\(|class\h+\w+[^\n]{0,100}\{|\{|(?:[A-Z]\w*|[a-z]+[A-Z]\w*);)"#,
        #"export\h+(?:(?:const|let)\h+[\w${\[]+\h*[=:,]|(?:async\h+)?function\h*\*?\h*\w+[(<])"#,
        #"async\h+function\b\h*\*?\h*\w*\h*\([^\n]{0,300}[{(,}]$"#,
        #"function\b\h*\w*\h*\(\h*[A-Za-z_{][\w,={} ]{0,200}\)\h*\{"#,
        #"constructor\([^\n:]{0,200}\)\h*\{"#,
    ]

    /// Swift writes `any Store`, so nothing may follow that keyword.
    private static let typescriptType =
        #"(?:(?:string|number|boolean|unknown|null|undefined)\b|any\b(?!\h+[\w(]))"#

    private static let typescriptTarget =
        #"(?:[\w$]++|\[[^\n\]=]{1,200}\]|\{[^\n}=]{1,200}\})"#

    private static let typescript = [
        // A lone `Status: unknown;` is a note, so a property needs its interface or a modifier.
        #"(?:(?:export|declare)\h+){0,2}interface\h+\w+[^\n{;]{0,200}\{\s*+(?:readonly\h+)?[\w$]+\??:\h*(?:"#
            + typescriptType + #"|[^\n]{1,200};$)"#,
        #"(?:(?:public|private|protected|readonly|static)\h+){1,3}[\w$]+\??:\h*"# + typescriptType
            + #"[^\n;]{0,200};$"#,
        #"[\w$]+\?:\h*"# + typescriptType + #"[^\n;]{0,200};$"#,
        #"(?:const|let)\h+[\w$]+\h*:\h*(?:"# + typescriptType
            + #"(?:\[\])*\h*(?:[=;|]|$)|[A-Z]\w*\[\]|(?:Record|Promise|Partial|Readonly)<)"#,
        // A type argument of a call, or a type behind `as` at the end. `let` and `var` are Swift
        // and C# as well, where the names of these types start with a capital or differ.
        #"const\h+"# + typescriptTarget
            + #"\h*=\h*(?:await\h+)?[\w$.]++<[A-Za-z{\[][^\n()]{0,200}>\("#,
        #"(?:let|var)\h+"# + typescriptTarget
            + #"\h*=\h*(?:await\h+)?[\w$.]++<(?:number|boolean|unknown|any)\b[^\n()]{0,200}>\("#,
        #"const\h+"# + typescriptTarget
            + #"\h*=\h*(?!["'`][^\n"'`]*+$)[^\n;]{1,300}?\has\h+(?:const|"#
            + typescriptType + #"|[A-Z][\w.]*+(?:<[^\n;]{1,100}>)?)(?:\[\])*+\h*;?$"#,
        // Without a value this is Pascal.
        #"var\h+[\w$]+\h*:\h*"# + typescriptType + #"[^\n=]{0,100}="#,
        #"export\h+(?:interface\h+\w+[^\n{]{0,200}\{|type\h+\w+(?:<[^\n>]{1,100}>)?\h*=|(?:const\h+)?enum\h+\w+\h*\{|abstract\h+class\h+\w+[^\n{]{0,200}\{|declare\h+(?:const|let|function|class|type|interface|namespace)\h+\w+\h*[:(<={])"#,
        #"(?:import|export)\h+type\h+\{"#,
        #"type\h+\w+(?:<[^\n>]{1,100}>)?\h*=\h*(?:\{(?:$|[^\n]{0,300}\};?$)|\|?\h*['"][^'"\n]{0,100}['"]\h*[;|])"#,
        // `(Status: unknown)` is a remark, so a typed parameter needs the body behind it.
        #"(?:[^\n(]{0,200}+(?<=[\w>=]|= |async ))?\((?:[^\n)]{0,200}[, ])??\w+\??:\h*(?:(?:string|number|boolean|unknown)\b|any\b(?!\h+[\w(]))[^\n]{0,300}(?:=>|\{)"#,
        #"[^\n:]{0,200}\):\h*(?:number|boolean|Promise<[^\n{]{1,100}>)\h*(?:\{|=>)"#,
        #"constructor\(\h*(?:private|public|protected|readonly)\h+(?!val\b|var\b)"#,
        #"declare\h+(?:module\h+["'\w][^\n{]{0,100}\{|global\h*\{|(?:const|let|var)\h+\w+\h*:|function\h+\w+[(<]|(?:class|interface|namespace|enum)\h+\w+[^\n{:]{0,200}\{$|type\h+\w+[^\n=]{0,100}=)"#,
        #"@(?:Component|Injectable|NgModule)\(\{"#,
    ]

    private static let kotlin = [
        kotlinModifiers + #"fun\h+(?:<[^\n>]{1,100}>\h*)?(?:\w+\.)?\w++\([^\n]{0,300}\)"#
            + #"\h*(?::\h*[\w<>?., ]{1,100})?(?:\{|=\h*\S)"#,
        kotlinModifiers
            + #"fun\h+(?:\w+\.)?\w++\(\h*\w+:\h*[A-Z][^\n]{0,300}(?:,$|\)\h*:\h*[A-Z])"#,
        #"suspend\h+fun\h+(?:<[^\n>]{1,100}>\h*)?[\w.]+\("#,
        #"data\h+class\h+[A-Z]\w*(?:<[^\n>]{1,100}>)?(?:\(|\h*\{)"#,
        // C# has sealed classes as well, but no `val` in their header.
        #"sealed\h+class\h+[A-Z]\w*(?:<[^\n>]{1,100}>)?\h*\(\h*(?:(?:private|protected|internal|open|override)\h+){0,2}va[lr]\h"#,
        kotlinModifiers + #"val\h+\w+\h*(?::\h*[\w<>?., ]{1,100})?=\h*\S"#,
        #"val\h+\w+\h*(?::\h*[\w<>?., ]{1,100})?\bby\h+lazy\h*[({]"#,
        #"companion\h+object\b[^\n]{0,60}\{"#,
        #"import\h+(?:kotlin|kotlinx|androidx)\.[\w.*]+$"#,
    ]

    private static let kotlinModifiers =
        #"(?:(?:public|private|internal|protected|override|open|abstract|inline|operator|infix|suspend|const|lateinit)\h+){0,4}"#

    /// How a statement, a call or an array element starts, so that a sentence is none.
    private static let phpStart =
        #"(?:(?:return|echo|yield|throw)\h+|(?:\}\h*)?(?:if|else\h?if|while|foreach|switch|match)\h*\(|\$\w++(?:[^\n=/]|/(?!/)){0,100}+=(?![=>])|(?:->|\\)?\w[\w\\]*+(?:::\w++)?\(|(?:'[^'\n]*+'|"[^"\n]*+")\h*+=>)"#

    /// The code up to a sign. A string is skipped as a whole and a `//` comment is never entered,
    /// because their text is no evidence.
    private static let phpCode =
        #"(?:[^\n"'`/]|/(?!/)|'(?:[^'\\\n]|\\.)*+'|"(?:[^"\\\n]|\\.)*+")*?"#

    /// The rest of the line ends like code, apart from a comment.
    private static let phpEnd = #"(?=[^\n]{0,500}[;,{(\[)](?:\h*//[^\n]*+)?$)"#

    private static let phpStatementEnd = #"(?=[^\n]{0,500}[;{](?:\h*//[^\n]*+)?$)"#

    private static let phpClass = #"\\?(?:\w++\\)*+[A-Z]\w*+"#

    private static let phpArrowFunction =
        #"\bfn\h*\((?:\h*|[^\n()]{0,100}?\$\w[^\n()]{0,200})\)(?:\h*:\h*[?\w\\|]++)?\h*=>"#

    /// Perl calls the functions of its modules in the same way, but passes references and lists.
    private static let perlCall =
        #"(?:(?:POSIX|Carp|Cwd|Encode|Storable|Socket|Dumper)::|JSON::(?:encode|decode|from|to)_json\b|[^\n]{0,400}(?:[(,]\h*(?:\{|\\?[@%]\w|\\\$)|\hor\h+die\b|\hunless\h))"#

    private static let php = [
        #"\$this->\w"#,
        phpStart + phpEnd + phpCode + #"(?:\$this->\w|\$\w++\?->\w|"# + phpArrowFunction + ")",
        #"(?:static\h+)?"# + phpArrowFunction,
        // JavaScript compares with `===` and has `$` in names, but neither `->` nor `::`. Perl
        // has those, but no `===`.
        phpStart + phpEnd + "(?=" + phpCode + "[!=]==)" + phpCode + #"\$\w++->\w"#,
        // Ruby and Kotlin have both `===` and `::`, but no `$` variable in a line that ends with
        // a semicolon or a brace.
        phpStart + phpStatementEnd + "(?=" + phpCode + "[!=]==)(?=" + phpCode + #"\$\w)"#
            + phpCode + #"\b(?:[A-Z]\w*+|self|static)::\w"#,
        // A static call. Ruby has the same global variables, but no semicolon.
        #"\$\w+\h*=\h*(?!"# + perlCall + ")" + phpClass
            + #"::[a-z]\w*+\([^\n]{0,400}(?:[;(\[]$|$(?=\n\h*+->\w))"#,
        // Kotlin has `User::class` too, but no `=>`, no `->` behind a call and no semicolon.
        phpClass + #"::\w++\("# + phpCode + #"\w::class\b"#,
        #"(?:return\h|\$\w++\h*=)(?=[^\n]{0,500};$)"# + phpCode + #"\w::class\b"#,
        #"\w++\((?:[^\n"'/]|/(?!/)){0,200}?\w::class\)->\w"#,
        phpClass + #"::class\h*=>"#,
        #"(?:'[^'\n]*+'|"[^"\n]*+")\h*+=>\h*+"# + phpClass + #"::class\b"#,
        #"\\?(?:\w++\\)++\w++::class\b"#,
        // `$name = "demo";` and `function add($a, $b) {` are valid PowerShell as well. `$self` is
        // the object of a Perl method.
        #"\$(?!self->)[A-Za-z_]\w*->[A-Za-z_]"#,
        #"\$[A-Za-z_]\w*\h*=\h*array\("#,
        #"(?:(?:abstract|final)\h+)?(?:public|private|protected)\h+(?:static\h+)?function\h+\w+\("#,
        #"function\h+\w*\h*\(\h*(?:[?\w\\|]+\h+&?|&|\.{3})\$[A-Za-z_]"#,
        #"function\h+\w*\h*\(\h*\$[^\n)]{0,300}\)\h*:\h*\??[\w\\]+\h*(?:\{|$)"#,
        #"(?:use|namespace)\h+\\?\w++(?:\\\w++)++(?:\h+as\h+\w+)?\h*[;{]"#,
        #"foreach\h*\(\h*\$[^\n]{1,200}\has\h+\$"#,
    ]

    private static let powershellCmdlet =
        #"(?:(?:Get|Invoke|ConvertTo|ConvertFrom)-(?!Together\b)[A-Z]\w+|Write-(?:Host|Output|Error|Warning|Verbose|Debug|Information)|Set-(?:Location|Content|Item|ItemProperty|ExecutionPolicy|Variable|StrictMode|Service|Acl)|New-(?:Item|Object|ItemProperty|Variable|PSSession|Service)|Remove-(?:Item|ItemProperty|Variable|Module|Service)|(?:Start|Stop|Restart)-(?:Process|Service|Job|Sleep|Computer)|Test-(?:Path|Connection|NetConnection)|Import-(?:Module|Csv|Clixml)|Export-(?:Csv|Clixml|ModuleMember)|(?:Select|Where|ForEach|Sort|Measure|Group|Compare)-Object|Select-String|Format-(?:Table|List)|Out-(?:File|Null|String|Host)|Add-(?:Content|Member|Type)|(?:Copy|Move|Rename)-Item|(?:Join|Split|Resolve)-Path|(?:Install|Update)-Module|Read-Host|Clear-Host)\b"#

    private static let powershell = [
        // The name of a cmdlet can be a word of its own ("Start-Service"), so it has to be used
        // like a command. Only reading cmdlets with a known noun stand alone.
        #"(?:Get-(?:ChildItem|Item|Content|Process|Service|Command|Module|Location|Date|Variable|Random|History|Job|Alias|PSDrive|HotFix|ComputerInfo|Disk|Volume|NetAdapter|NetIPAddress|LocalUser|ExecutionPolicy|InstalledModule)|Clear-Host)\h*;?$"#,
        powershellCmdlet
            + #"(?:\h+["'$@]|\h+\((?:\$|[A-Z][a-z]+-[A-Z])|\h+(?:[A-Za-z]:|\.{1,2})\\|[^\n]{0,300}?\h-[A-Z][A-Za-z]+\b)"#,
        // A cast needs its value behind the type: `$ids = [1];` and `$x = [FOO];` are PHP arrays.
        #"\$[\w:]+\h*=\h*(?:"# + powershellCmdlet
            + #"|@[({]|\$(?:env:|(?:true|false|null)\b)|(?:\[[A-Za-z]\w*+\]\h*+){1,5}+(?:::|[$"'(@{\d]))"#,
        #"\$env:\w+\h*="#,
        #"[^\n|]{1,300}+\|\h*(?:(?:Where|ForEach|Select|Sort|Measure|Group)-Object|Select-String|Format-(?:Table|List)|Out-(?:File|Null|String)|ConvertTo-[A-Z]\w+|Export-Csv)\b"#,
        #"\[CmdletBinding\("#,
        #"param\h*\(\h*(?:$|\[|\$[A-Za-z])"#,
        #"function\h+[A-Z][A-Za-z]+-[A-Z]\w+\h*(?:\{|$)"#,
        #"(?:if|elseif|while)\h*\([^\n]{0,200}?\$[^\n]{0,200}?\h-(?:eq|ne|gt|lt|ge|le|like|match)\h"#,
    ]

    private static let pythonModule =
        #"(?:os|sys|re|ast|typing|pathlib|datetime|dataclasses|functools|itertools|subprocess|asyncio|argparse|shutil|sqlite3|tempfile|unittest|urllib|hashlib|numpy|pandas|matplotlib|scipy|sklearn|torch|tensorflow|django|fastapi|httpx|pydantic|sqlalchemy|pytest|bs4|__future__)"#

    private static let python = [
        #"import\h+"# + pythonModule + #"(?:\.\w+)*(?:\h+as\h+\w+)?(?:,\h*\w+)*$"#,
        #"from\h+(?:"# + pythonModule
            + #"(?:\.\w+)*|\.{1,2}\w*|\w++(?:\.\w++)++)\h+import\h+[\w*(]"#,
        // These modules are also words ("import csv"), so the imported name has to look like one.
        #"from\h+(?:json|csv|io|enum|logging|uuid|flask|requests|yaml|collections|random|time|math)\h+import\h+(?:[A-Z(*]|\w+_\w|defaultdict\b|deque\b|namedtuple\b|loads?\b|dumps?\b)"#,
        // The return type excludes `#`: Ruby writes `def name(x) # :nodoc:`.
        #"(?:async\h+)?def\h+\w+\([^\n]{0,400}\)\h*(?:->\h*[^\n#]{1,200})?:(?:$|\h*(?:#|return\b|pass\b|\.{3}))"#,
        // Indented notes below "class schedule:" are no class body.
        #"class\h+[A-Za-z_]\w*+(?:\([^)\n]{0,200}\))?:\n+\h+(?:(?:async\h+)?def\h+\w+\(|pass$|["']{3}|@[^\n]{1,200}\n+\h+(?:async\h+)?def\h|\w+:\h*(?:(?:int|str|float|bool|bytes)\b\h*(?:$|=|\|)|(?:list|dict|set|tuple|List|Dict|Optional)\[))"#,
        #"class\h+[A-Za-z_]\w*+\(\w[^)\n]{0,200}\):\n+\h+\w+\h*=\h*\S"#,
        #"if\h+__name__\h*==\h*["']__main__"#,
        #"elif\h[^\n]{1,300}:$"#,
        #"for\h+\w++(?:,\h*\w++)*+\h+in\h+[\w.]+\([^\n]{0,300}:$"#,
        #"except\h+\(?\w*(?:Error|Exception)\b[^\n]{0,100}:$"#,
        #"except:\n+\h+(?:pass$|raise$|continue$|return(?:\h+(?:None|True|False))?$|[\w.]+\(|\w+\h*=\h*\S)"#,
        #"with\h+[\w.]+\([^\n]{0,300}\h+as\h+\w+:$"#,
        #"print\(f["']"#,
        #"raise\h+\w*(?:Error|Exception)\("#,
        #"@(?:dataclass|staticmethod|classmethod|property|pytest\.[\w.]+|app\.(?:route|get|post))(?:\([^\n]{0,300}\))?\n+\h*(?:@|(?:async\h+)?def\h|class\h)"#,
    ]

    private static let ruby = [
        #"require(?:_relative)?\h+['"][\w./-]+['"]$"#,
        #"gem\h+['"][\w-]+['"](?:,|$)"#,
        #"class\h+[A-Z]\w+(?:::\w+)*\h*<\h*[A-Z]\w[\w:]*$"#,
        // `if`, `while` and `module` blocks end the same way in Lua, Julia and fish.
        #"def\h+[\w.]+[?!=]?(?:\h*\([^\n:]{0,200}\))?$(?=[\s\S]*^\h*+end$)"#,
        #"[^\n|]{0,300}+(?<=\bdo )\|[\w, *&()]{1,100}\|$"#,
        // A block follows a call; `= { |x| < 1 }` is a set.
        #"(?!(?:pub\h+)?fn\h)[^\n{]{1,300}+(?<=[\w)?!]|[\w)?!] )\{\h*\|\w+(?:,\h*\w+)*\|(?!\h*[<>=])"#,
        #"attr_(?:accessor|reader|writer)\h+:\w"#,
        #"puts\h+(?:"[^"\n]*+"|'[^'\n]*+')$"#,
    ]

    private static let rust = [
        #"let\h+mut\h+\w+\h*[=:;]"#,
        #"(?:pub(?:\(\w+\))?\h+)?(?:(?:async|const|unsafe)\h+){0,2}fn\h+\w++(?:<[^\n]{1,200}>)?\((?:$|[^\n]{0,400}\)\h*(?:->[^\n]{1,200}|where\b[^\n]{0,200})?\{)"#,
        #"(?:unsafe\h+)?impl(?:<[^\n>]{1,100}>)?\h+[A-Z][\w:<>&', ]{0,200}\{"#,
        #"(?:pub(?:\([^\n)]{1,60}\))?\h+)?use\h+(?:std|core|crate|super|self|serde|tokio|anyhow)::"#,
        #"(?:let|(?:pub\h+)?(?:const|static)(?=\h+[A-Z0-9_]+\h*:))\h+\w+\h*:\h*(?:&|[iu](?:8|16|32|64|128|size)\b|f(?:32|64)\b|(?:Vec|Option)<(?!(?:string|number|boolean)\b))"#,
        #"#!?\[(?:derive|cfg|test|tokio|allow)\b"#,
        #"(?:println|eprintln|panic|assert|assert_eq|todo|vec|write|writeln)![(\[]"#,
    ]

    private static let swiftImport =
        #"import\h+(?:Foundation|SwiftUI|SwiftData|UIKit|AppKit|XCTest|CoreData|CoreGraphics|OSLog|CryptoKit)$"#

    private static let swiftModifiers =
        #"(?:(?:public|private|internal|fileprivate|open|static|final|override|mutating|nonisolated|@\w+)\h+){0,5}"#

    private static let swift = [
        swiftImport,
        swiftModifiers + #"func\h+\w++(?:<[^\n>]{1,100}>)?\((?:\w++\h+)?\w++:\h*\S"#,
        swiftModifiers + #"func\h+\w++[^\n]{1,300}?\)\h*(?:async\h*)?(?:throws\h*)?->\h*\S"#,
        swiftModifiers + #"func\h+\w+\([^\n)]{0,300}\)\h*(?:async|throws)\b"#,
        swiftModifiers
            + #"var\h+\w+\h*:\h*(?![^\n{]{1,200}\hby\h)(?:some\h+[A-Z]|\[[A-Z]|[A-Z(][\w.<>?\[\](),: ]{0,100}\{)"#,
        swiftModifiers
            + #"let\h+\w+\h*:\h*(?:(?:Int|Double|Bool|CGFloat)\b|String$|\[[A-Z]\w*[\]:]|[A-Z]\w*\?)"#,
        #"guard\h+(?:let|var)\h+\w+\h*(?:=|,|:|else\b|$)"#,
        #"guard\h[^\n]{1,300}\helse\h*\{"#,
        #"if\h+let\h+[a-z]\w*\h*(?:=|,|\{)"#,
        #"@(?:State|Binding|Published|ObservedObject|StateObject|Environment)\b[^\n=]{0,100}\hvar\h"#,
        #"struct\h+\w+:\h*(?:View|App|Codable|Decodable|Encodable|Hashable|Equatable|Identifiable|Sendable)\b[^\n{]{0,100}\{"#,
        #"extension\h+[A-Z][\w.]*\h*(?::\h*[A-Z][\w, ]{0,100})?\{"#,
        #"case\h+\.[a-z]\w*(?:\([^\n]{0,200}\))?\h*[:,]"#,
        // jq writes `\(.name)`, and the rest of its interpolation within the quotes of a shell.
        #"(?![^\n]{0,400}\bjq\h)[^\n"']{0,300}+"[^"\n\\]{0,300}+\\\(\w[\w.]*+\)"#,
    ]
}
