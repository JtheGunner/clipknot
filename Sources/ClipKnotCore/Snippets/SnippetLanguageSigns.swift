import Foundation

/// Line starts that only one language family writes. One sign is enough, so anything two
/// unrelated languages share (`public class Demo {`, `let x = 5`, `import Data`) is left out.
///
/// The patterns see at most `maximumInspectedLines` lines of limited length. They are anchored
/// to the start of a line and use bounded or possessive quantifiers, so no input makes them slow.
enum SnippetLanguageSigns {
    static func languages(in code: String) -> Set<SnippetLanguage> {
        Set(signs.filter { SnippetFilter.matches($0.regex, code) }.map(\.language))
    }

    private static let signs: [(language: SnippetLanguage, regex: NSRegularExpression)] =
        patterns.map { language, alternatives in
            let anyOf = alternatives.joined(separator: "|")
            return (language, SnippetFilter.regex("(?m)^\\h*+(?:" + anyOf + ")"))
        }

    private static let patterns: [(SnippetLanguage, [String])] = [
        (.c, c), (.cpp, cpp), (.csharp, csharp), (.css, css), (.go, go), (.hcl, hcl),
        (.java, java), (.javascript, javascript), (.kotlin, kotlin), (.php, php),
        (.powershell, powershell), (.python, python), (.ruby, ruby), (.rust, rust),
        (.scss, scss), (.swift, swift), (.typescript, typescript),
    ]

    private static let c = [
        #"#\h*include\h*[<"][\w./+-]+\.h[>"]"#,
        #"#\h*(?:ifdef|ifndef)\h+\w+$"#,
        #"#\h*define\h+\w++(?:\([^)\n]*+\))?\h+\S"#,
        #"typedef\h+(?:struct|enum|union|unsigned|int|char)\b"#,
        #"struct\h+\w+\h*\*?\h*\w+\h*[;=]"#,
        #"int\h+main\h*\((?:void|int\h|\))"#,
        #"(?:(?:static|const|unsigned)\h+){0,3}(?:char|int|long|float|double)\h+\w++\[\h*\w+\h*\]\h*[;=]"#,
        #"(?:(?:static|const|unsigned)\h+){0,3}(?:char|int|long|float|double|void|size_t|FILE)\h*\*{1,2}\h*\w+\h*[;=,(]"#,
        #"(?:fprintf\h*\(\h*std(?:err|out)\b|(?:scanf|memset|memcpy|free)\h*\([^\n]{0,300}\);)"#,
    ]

    private static let cpp = [
        #"#\h*include\h*<[a-z_]+>"#,
        #"#\h*include\h*"[\w./+-]+\.hpp""#,
        #"using\h+namespace\h+\w"#,
        #"template\h*<\h*(?:typename|class)\h"#,
        #"[^\n"]{0,300}?\bstd::(?:cout|cin|cerr|endl|string|string_view|vector|map|set|unordered_map|array|pair|optional|function|move|sort|thread|mutex|(?:unique|shared)_ptr|make_(?:unique|shared|pair))\b(?!::)"#,
        #"(?:cout\h*<<|cin\h*>>)"#,
        #"(?:const\h+)?auto\h*[&*]{0,2}\h*\w+\h*="#,
        #"(?:class|struct)\h+\w++\h*(?:final\h*)?:\h*(?:public|private|protected)\h+\w"#,
        #"(?:public|private|protected):\n+[^\n]{1,300};$"#,
        #"(?:[\w:<>&*]+\h+)?\w+::~?\w+\([^\n;]{0,300}\)\h*(?:const\h*)?\{$"#,
    ]

    private static let csharp = [
        #"using\h+(?:static\h+)?[A-Z]\w*+(?:\.\w++)*+;$"#,
        #"namespace\h+\w++(?:\.\w++)++\h*[;{]?$"#,
        #"Console\.(?:Write|WriteLine|ReadLine)\("#,
        #"[\w<>\[\]?, ]{1,200}\{\h*get;"#,
        #"(?:(?:public|private|internal)\h+)?static\h+(?:async\h+)?(?:void|int|Task)\h+Main\("#,
        #"(?:public|private|protected|internal)\h[^\n(]{0,60}\basync\h+Task\b"#,
        #"foreach\h*\(\h*[\w<>.]+\h+\w+\h+in\h"#,
        #"(?:var|string)\h+\w+\h*=\h*\$""#,
    ]

    private static let cssProperty =
        #"(?:--[\w-]+|(?:color|background|margin|padding|font|border|outline|text|flex|grid|list-style|overflow|transition|animation|align|justify|place|box)(?:-[a-z-]+)?|(?:min-|max-)?(?:width|height)|display|position|top|left|right|bottom|gap|opacity|z-index|transform|cursor|line-height|letter-spacing|white-space|content|visibility|float|clear|fill|stroke|src)"#

    private static let css = [
        #"@(?:media|supports|container|layer)\b[^\n{};]{0,300}\{"#,
        #"@keyframes\h+[\w-]+\h*\{"#,
        #"@font-face\h*\{"#,
        #"@import\h+url\("#,
        #"(?!(?:return|export|struct|interface|class|enum|default)\b)[^\n{};=]{1,200}(?<![:(,\h])\h?\{\s*+"#
            + cssProperty
            // An object of another language separates its members with commas.
            + #"\h*:(?!\h*(?:string|number|boolean|any)\b)[^\n;{}:]{1,300}(?:[;}]|(?<!,)$)"#,
    ]

    private static let scss = [
        #"\$[\w-]+\h*:\h+[^\n]{1,300};"#,
        #"@mixin\h+[\w-]+\h*[({]"#,
        #"@include\h+[\w.-]+\h*[;({]"#,
        #"@extend\h+[.%][\w-]+"#,
        #"@(?:use|forward)\h+["'][^"'\n]+["']"#,
        #"&[-_][\w-]*[^\n{;]{0,100}\{"#,
        cssProperty + #"\h*:\h*[^\n;$]{0,200}+\$[A-Za-z_]"#,
        #"[^\n{]{0,200}\{\h*"# + cssProperty + #"\h*:\h*[^\n;$]{0,200}+\$[A-Za-z_]"#,
    ]

    private static let go = [
        #"package\h+main$"#,
        #"package\h+\w+\n+(?:import\h+[("]|func\h|type\h|var\h|const\h)"#,
        #"import\h+\($"#,
        #"func\h+\(\h*\w+\h+\*?\w+(?:\[\w+\])?\h*\)\h*\w+\("#,
        #"func\h+\w++\((?=[\w, ]{0,60}\w\h+[\w*\[.])[^:\n()]{1,300}+\)[^\n>:]{0,80}\{"#,
        #"func\h+\w++\([^:\n]{0,200}\)\h*(?:\([^\n:]{1,80}\)|\*?(?:error|string|int|bool|byte))\h*\{$"#,
        #"type\h+\w+\h+(?:struct|interface)\h*\{"#,
        #"\w+(?:,\h*\w+){1,4}\h*:=\h"#,
        #"(?:if|for|switch)\h[^\n]{1,200}?:=\h"#,
        #"[a-z]\w*\h*:=\h*(?:[\w.]{1,100}\(|\[\]|&\w|map\[|\w+\{)"#,
        #"if\h+err\h*!=\h*nil\h*\{"#,
        #"(?:defer|go)\h+(?:func\h*\(|[\w.]{1,100}\([^\n]{0,200}\)$)"#,
    ]

    private static let hcl = [
        #"(?:resource|data)\h+"[\w-]+"\h+"[\w-]+"\h*\{"#,
        #"(?:variable|output|module|provider)\h+"[\w.-]+"\h*\{"#,
        #"(?:terraform|locals)\h*\{$"#,
    ]

    private static let java = [
        #"import\h+(?:static\h+)?[a-z]\w*+(?:\.\w++)++(?:\.\*)?;$"#,
        #"public\h+static\h+void\h+main\h*\(\h*(?:final\h+)?String\b"#,
        #"System\.(?:out|err)\.print"#,
        #"@Override$"#,
        #"(?:public|private|protected)\h+(?:static\h+)?final\h+(?!class\b|function\b|const\b)[\w<>\[\], ]{1,100}\h\w+\h*[=;]"#,
        #"public\h+(?:(?:final|abstract)\h+)?(?:class|interface|enum|record)\h+\w+(?:<[^\n{]{1,100}>)?\h+(?:extends\h+[\w.<>, ]{1,100}\h+)?implements\h"#,
        #"[\w<>\[\], ]{1,100}\h\w+\h*=\h*new\h+\w+<>\("#,
        #"(?:public|private|protected)\h[^\n;={]{1,200}\)\h*throws\h+[A-Z]"#,
    ]

    private static let javascript = [
        #"import\h+(?:type\h+)?[\w*{$][^\n;'"]{0,200}\hfrom\h+['"][^'"\n]+['"];?$"#,
        #"\}\h*from\h+['"][^'"\n]+['"];?$"#,
        #"const\h+[a-z_$][\w$]*\h*=\h*[^\n]{1,400};$"#,
        // Swift also writes `let x = await …`.
        #"const\h+[\w$]+\h*=\h*(?:await|async)\h"#,
        #"(?:const|let|var)\h+[\w$]+\h*=\h*(?:(?:async\h+)?function\b|require\()"#,
        #"(?:const|let|var)\h+[\w$]+\h*=\h*(?:\([^()\n]{0,200}\)|[\w$]+)\h*=>"#,
        #"(?:const|let|var)\h*\{[^\n}]{1,200}\}\h*=\h*\S"#,
        #"const\h*\[[^\n\]]{1,200}\]\h*=\h*\S"#,
        #"console\.(?:log|error|warn|info|debug)\("#,
        #"document\.(?:getElement|querySelector|addEventListener|createElement|body)"#,
        #"window\.(?:location|addEventListener|document|localStorage)\b"#,
        #"module\.exports\b"#,
        #"export\h+default\h+(?:(?:async\h+)?function\b|class\h+\w+[^\n]{0,100}\{|\{|\w+;)"#,
        #"export\h+(?:(?:const|let)\h+[\w${\[]+\h*[=:,]|(?:async\h+)?function\h*\*?\h*\w+\h*[(<])"#,
        #"async\h+function\h*\w*\h*\("#,
        #"function\h*\w*\h*\(\h*[A-Za-z_{][\w,={} ]{0,200}\)\h*\{"#,
        #"constructor\([^\n:]{0,200}\)\h*\{"#,
    ]

    private static let typescript = [
        #"(?:(?:public|private|protected|readonly|static)\h+){0,3}[\w$]+\??:\h*(?:string|number|boolean|unknown|undefined)(?:\[\])*(?:\h*\|[^\n;]{1,200})?;$"#,
        #"(?:const|let|var)\h+[\w$]+\h*:\h*(?:string|number|boolean|unknown|any|[A-Z]\w*\[\]|(?:Record|Promise|Partial|Readonly)<)"#,
        #"export\h+(?:interface\h+\w|type\h+[\w{]|enum\h+\w|abstract\h+class\h|declare\h)"#,
        #"(?:import|export)\h+type\h+\{"#,
        #"type\h+\w+(?:<[^\n>]{1,100}>)?\h*=\h*(?:\{|['"|])"#,
        #"(?:[^\n(]{0,200}+(?<=[\w>=]|= |async ))?\((?:[^\n)]{0,200}[, ])??\w+\??:\h*(?:string|number|boolean|unknown)\b"#,
        #"[^\n:]{0,200}\):\h*(?:number|boolean|Promise<[^\n{]{1,100}>)\h*(?:\{|=>)"#,
        #"constructor\(\h*(?:private|public|protected|readonly)\h+(?!val\b|var\b)"#,
        #"declare\h+(?:module|const|global|function)\b"#,
        #"@(?:Component|Injectable|NgModule)\(\{"#,
    ]

    private static let kotlin = [
        kotlinModifiers + #"fun\h+(?:<[^\n>]{1,100}>\h*)?(?:\w+\.)?\w++\([^\n]{0,300}\)"#
            + #"\h*(?::\h*[\w<>?., ]{1,100})?(?:\{|=\h*\S)"#,
        kotlinModifiers + #"fun\h+(?:\w+\.)?\w++\(\h*\w+:\h*[A-Z]"#,
        #"suspend\h+fun\h"#,
        #"(?:data|sealed)\h+class\h+\w+(?:<[^\n>]{1,100}>)?\h*[({]"#,
        kotlinModifiers + #"val\h+\w+\h*(?::\h*[\w<>?., ]{1,100})?=\h*\S"#,
        #"val\h+\w+\h*(?::\h*[\w<>?., ]{1,100})?\bby\h+lazy\b"#,
        #"companion\h+object\b[^\n]{0,60}\{"#,
        #"import\h+(?:kotlin|kotlinx|androidx)\.[\w.*]+$"#,
    ]

    private static let kotlinModifiers =
        #"(?:(?:public|private|internal|protected|override|open|abstract|inline|operator|infix|suspend|const|lateinit)\h+){0,4}"#

    private static let php = [
        #"\$this->\w"#,
        #"\$\w+(?:->|::)\w+"#,
        #"\$[A-Za-z_]\w*(?:\[[^\n\]]{0,100}\])?\h*\.?=\h*[^\n]{1,400};$"#,
        #"(?:(?:abstract|final)\h+)?(?:public|private|protected)\h+(?:static\h+)?function\h+\w+\h*\("#,
        #"function\h+\w*\h*\(\h*(?:[?\w\\|]+\h+)?&?(?:\.{3})?\$\w"#,
        #"(?:use|namespace)\h+\\?\w++(?:\\\w++)++(?:\h+as\h+\w+)?\h*[;{]"#,
        #"foreach\h*\(\h*\$[^\n]{1,200}\has\h+\$"#,
    ]

    private static let powershellCmdlet =
        #"(?:(?:Get|Invoke|ConvertTo|ConvertFrom)-[A-Z]\w+|Write-(?:Host|Output|Error|Warning|Verbose|Debug|Information)|Set-(?:Location|Content|Item|ItemProperty|ExecutionPolicy|Variable|StrictMode|Service|Acl)|New-(?:Item|Object|ItemProperty|Variable|PSSession|Service)|Remove-(?:Item|ItemProperty|Variable|Module|Service)|(?:Start|Stop|Restart)-(?:Process|Service|Job|Sleep|Computer)|Start-Sleep|Test-(?:Path|Connection|NetConnection)|Import-(?:Module|Csv|Clixml)|Export-(?:Csv|Clixml|ModuleMember)|(?:Select|Where|ForEach|Sort|Measure|Group|Compare)-Object|Select-String|Format-(?:Table|List)|Out-(?:File|Null|String|Host)|Add-(?:Content|Member|Type)|(?:Copy|Move|Rename)-Item|(?:Join|Split|Resolve)-Path|(?:Install|Update)-Module|Read-Host|Clear-Host)\b"#

    private static let powershell = [
        // The name of a cmdlet can start a sentence, so it has to be used like a command.
        powershellCmdlet
            + #"(?:$|\h*[|;]|\h+["'$(@]|\h+(?:[A-Za-z]:|\.{1,2})\\|[^\n]{0,300}?\h-[A-Z][A-Za-z]+\b)"#,
        #"\$[\w:]+\h*=\h*(?:"# + powershellCmdlet + #"|@[({]|\$(?:env:|true|false|null)|\[\w+\])"#,
        #"\$env:\w+\h*="#,
        #"[^\n|]{1,300}+\|\h*"# + powershellCmdlet,
        #"\[CmdletBinding\("#,
        #"param\h*\(\h*(?:$|\[|\$)"#,
        #"function\h+[A-Z][A-Za-z]+-[A-Z]\w+\h*(?:[({]|$)"#,
        #"(?:if|elseif|while)\h*\([^\n]{0,200}?\$[^\n]{0,200}?\h-(?:eq|ne|gt|lt|ge|le|like|match)\h"#,
    ]

    private static let pythonModule =
        #"(?:os|sys|re|json|csv|io|abc|ast|typing|pathlib|collections|datetime|dataclasses|functools|itertools|subprocess|asyncio|argparse|enum|shutil|sqlite3|tempfile|unittest|urllib|uuid|hashlib|logging|numpy|pandas|matplotlib|scipy|sklearn|torch|tensorflow|flask|django|fastapi|requests|httpx|pydantic|sqlalchemy|pytest|bs4|yaml|__future__)"#

    private static let python = [
        #"import\h+"# + pythonModule + #"(?:\.\w+)*(?:\h+as\h+\w+)?(?:,\h*\w+)*$"#,
        #"from\h+(?:"# + pythonModule + #"(?:\.\w+)*|\.+\w*|\w++(?:\.\w++)++)\h+import\h+[\w*(]"#,
        // The return type excludes `#`: Ruby writes `def name(x) # :nodoc:`.
        #"(?:async\h+)?def\h+\w+\([^\n]{0,400}\)\h*(?:->\h*[^\n#]{1,200})?:(?:$|\h*(?:#|return\b|pass\b|\.{3}))"#,
        #"class\h+[A-Za-z_]\w*+(?:\([^)\n]{0,200}\))?:\n+\h+(?:(?:async\h+)?def\h|pass\b|["']{3}|@|\w+\h*[:=])"#,
        #"if\h+__name__\h*==\h*["']__main__"#,
        #"elif\h[^\n]{1,300}:$"#,
        #"for\h+\w++(?:,\h*\w++)*+\h+in\h+[\w.]+\([^\n]{0,300}:$"#,
        #"except(?:\h+\(?\w*(?:Error|Exception)\b[^\n]{0,100})?:$"#,
        #"with\h+[\w.]+\([^\n]{0,300}\h+as\h+\w+:$"#,
        #"print\(f["']"#,
        #"raise\h+\w*(?:Error|Exception)\("#,
        #"@(?:dataclass|staticmethod|classmethod|property|pytest\.[\w.]+|app\.(?:route|get|post))(?:\(|$)"#,
    ]

    private static let ruby = [
        #"require(?:_relative)?\h+['"][\w./-]+['"]$"#,
        #"gem\h+['"][\w-]+['"](?:,|$)"#,
        #"class\h+[A-Z]\w*(?:::\w+)*\h*<\h*[A-Z][\w:]*$"#,
        #"(?:def\h+[\w.]+[?!=]?(?:\h*\([^\n:]{0,200}\))?|(?:class|module)\h+[A-Z][\w:]*|(?:if|unless|while|until)\h[^\n]{1,200})$(?=[\s\S]*^\h*+end$)"#,
        #"[^\n|]{0,300}+(?<=\bdo )\|[\w, *&()]{1,100}\|$"#,
        #"[^\n{]{1,300}+\{\h*\|\w+(?:,\h*\w+)*\|"#,
        #"attr_(?:accessor|reader|writer)\h+:\w"#,
        #"puts\h+(?:"[^"\n]*+"|'[^'\n]*+')$"#,
    ]

    private static let rust = [
        #"let\h+mut\h+\w"#,
        #"(?:pub(?:\(\w+\))?\h+)?(?:(?:async|const|unsafe)\h+){0,2}fn\h+\w++[(<][^\n]{0,400}(?:\{|\()$"#,
        #"fn\h+\w++\(\)\h*\{"#,
        #"(?:unsafe\h+)?impl(?:<[^\n>]{1,100}>)?\h+[A-Z][\w:<>&', ]{0,200}\{"#,
        #"(?:pub\h+)?use\h+(?:std|core|crate|super|self|serde|tokio|anyhow)::"#,
        #"(?:let|(?:pub\h+)?(?:const|static))\h+\w+\h*:\h*(?:&|[iu](?:8|16|32|64|128|size)\b|f(?:32|64)\b|Vec<|Option<)"#,
        #"#!?\[(?:derive|cfg|test|tokio|allow)\b"#,
        #"(?:println|eprintln|panic|assert|assert_eq|todo|vec|write|writeln)!\h*[(\[]"#,
    ]

    private static let swiftModifiers =
        #"(?:(?:public|private|internal|fileprivate|open|static|final|override|mutating|nonisolated|@\w+)\h+){0,5}"#

    private static let swift = [
        #"import\h+(?:Foundation|SwiftUI|SwiftData|UIKit|AppKit|Combine|Testing|XCTest|CoreData|CoreGraphics|Observation|OSLog|Darwin|CryptoKit)$"#,
        swiftModifiers + #"func\h+\w++(?:<[^\n>]{1,100}>)?\((?:\w++\h+)?\w++:\h*\S"#,
        swiftModifiers + #"func\h+\w++[^\n]{1,300}?\)\h*(?:async\h*)?(?:throws\h*)?->\h*\S"#,
        swiftModifiers + #"func\h+\w+\([^\n)]{0,300}\)\h*(?:async|throws)\b"#,
        swiftModifiers + #"var\h+\w+\h*:\h*(?:some\h+\w|\[[A-Z]|[\w.<>?\[\]: ]{1,100}\{)"#,
        swiftModifiers
            + #"let\h+\w+\h*:\h*(?:(?:Int|Double|Bool|CGFloat|URL|Data|Date)\b|String$|\[[A-Z]|[A-Z]\w*\?)"#,
        #"guard\h+(?:let|var|case)\h+[\w.]"#,
        #"guard\h[^\n]{1,300}\helse\h*\{"#,
        #"if\h+let\h+[a-z]\w*\h*(?:=|,|\{)"#,
        #"@(?:State|Binding|Published|ObservedObject|StateObject|Environment)\b[^\n=]{0,100}\hvar\h"#,
        #"struct\h+\w+\h*:\h*(?:View|App|Codable|Decodable|Encodable|Hashable|Equatable|Identifiable|Sendable)\b"#,
        #"extension\h+[A-Z][\w.]*\h*(?::\h*[A-Z][\w, ]{0,100})?\{"#,
        #"case\h+\.\w+"#,
        #"[^\n"]{0,300}+"[^"\n\\]{0,300}+\\\([\w.]+\)"#,
    ]
}
