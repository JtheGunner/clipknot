import Foundation
import Testing

@testable import ClipKnotCore

/// Fake credentials are assembled at runtime so no secret-shaped literal sits in the repository.
private enum Fake {
    /// Short and without digits: only the position it stands in marks it as a secret.
    static let short = "zq" + "vkw"
    static let mixed = "Qx7" + "KpMmZw"
    static let symbols = "Qx7!" + "Kp#Mm:Zw"
    static let phrase = "correct " + "Hj4Dfg" + " horse"
}

/// A text and the part of it the detector has to match, no more and no less.
private struct Form: Sendable, CustomTestStringConvertible {
    let text: String
    let value: String

    init(_ prefix: String, _ value: String, _ suffix: String = "") {
        text = prefix + value + suffix
        self.value = value
    }

    var testDescription: String { text }
}

/// A text that repeats `unit` `count` times, between `head` and `tail`.
private struct LargeInput: Sendable, CustomTestStringConvertible {
    let unit: String
    let count: Int
    let head: String
    let tail: String

    init(_ unit: String, count: Int, after head: String = "", before tail: String = "") {
        self.unit = unit
        self.count = count
        self.head = head
        self.tail = tail
    }

    func text(times factor: Int) -> String {
        head + String(repeating: unit, count: count * factor) + tail
    }

    /// Short and on one line, unlike the text itself.
    var testDescription: String { "\(head)\(unit.debugDescription) × \(count)\(tail)" }
}

/// A row of a table without separators, in which most cells lie behind the last column.
private let wideRow =
    String(repeating: " ", count: 1_100) + String(repeating: "a  ", count: 990) + "\n"

/// Texts built to make a costly rule show, most by repeating a piece that opens a match and never
/// closes it.
private let largeInputs: [LargeInput] = [
    LargeInput("éPIN", count: 60_000),
    LargeInput("v4.local.-", count: 12_000),
    LargeInput("login", count: 12_000),
    LargeInput(wideRow, count: 40, after: String(repeating: "password  ", count: 99) + "\n"),
    LargeInput("curl ", count: 40_000),
    LargeInput("curl -s url ", count: 15_000),
    LargeInput("-H x ", count: 40_000, after: "curl "),
    LargeInput("curl \"", count: 30_000),
    LargeInput("mysql ", count: 30_000),
    LargeInput("\\\n", count: 60_000, after: "mysql "),
    LargeInput("sshpass -v ", count: 15_000),
    LargeInput("://", count: 60_000),
    LargeInput("a://b:", count: 30_000),
    LargeInput("a://b:c@", count: 25_000),
    LargeInput("\"a://b:", count: 25_000),
    LargeInput("'a://b:'$c ", count: 15_000),
    LargeInput("--password ", count: 15_000),
    LargeInput("—password ", count: 15_000),
    LargeInput("curl —user ", count: 15_000),
    LargeInput("identified by '", count: 12_000),
    LargeInput("identified with a by '", count: 8_000),
    LargeInput("create user a identified by ", count: 6_000),
    LargeInput("grant to ", count: 20_000, before: "identified"),
    LargeInput("password: \"a b ", count: 12_000),
    LargeInput("password=a(", count: 15_000),
    LargeInput("(", count: 100_000, after: "password=a"),
    LargeInput("password=$(abcdefg ", count: 10_000),
    LargeInput("sshpass -p '+x' ", count: 10_000),
    LargeInput("password=a[", count: 15_000),
    LargeInput("password=$a/", count: 15_000),
    LargeInput("password=abcdefg1'", count: 10_000),
    LargeInput("password=abcdefg1'('", count: 10_000),
    LargeInput("password=a'('", count: 12_000),
    LargeInput("password='password=abcdefg1'", count: 6_000),
    LargeInput("password=\\\"a ", count: 12_000),
    LargeInput("\"password=a b ", count: 12_000),
    LargeInput("abcdefg1", count: 20_000, after: "password="),
    LargeInput("mysql -p'a'", count: 12_000),
    LargeInput("password=abcdefg1\\\"x ", count: 12_000),
    LargeInput("mysql -pabc\\\"x ", count: 12_000),
    LargeInput("?password=<x>&Ab1cdefg ", count: 8_000),
    LargeInput("&password=<x>&Ab1cdefg", count: 8_000),
    LargeInput("token=\"abc;d1;", count: 12_000),
    LargeInput("token=\"abc;defgh1234\" ", count: 8_000),
    LargeInput("mysql -p$ENV{'x ", count: 10_000),
    LargeInput("mysql -p$ENV{'PW'} ", count: 10_000),
    LargeInput("a://$env:b:", count: 15_000),
    LargeInput("curl -u a\\$env:b", count: 10_000),
    LargeInput("create user a identified by a_b_c_d ", count: 5_000),
    // Long ordinary text: no rule may do costly work at every position.
    LargeInput("some ordinary words in a line.\n", count: 29_000),
]

private let urlForms: [Form] = [
    Form("postgres://admin:", Fake.short, "@db.local/app"),
    Form("redis://:", Fake.mixed, "@cache:6379/0"),
    Form("mongodb+srv://app:", Fake.symbols, "@cluster.example.net"),
    Form("jdbc:mysql://root:", Fake.mixed, "@127.0.0.1:3306/db"),
    Form("DATABASE_URL=postgres://admin:", Fake.short, "@db.local/app"),
    Form("git clone https://x-access-token:", Fake.mixed, "@github.com/org/repo.git"),
    Form("amqp://guest:", "p@" + Fake.short, "@broker"),
    Form("ftp://me@example.com:", Fake.short, "@files.example.com"),
    Form("psql 'postgres://admin:", "a&b;" + Fake.short, "@db/app'"),
    Form("postgres://admin:", "ab#c?" + Fake.short, "@db/app"),
    Form("https://admin:", Fake.short, "@<host>/path"),
]

private let curlForms: [Form] = [
    Form("curl -u admin:", Fake.short, " https://example.com"),
    Form("curl --user admin:", Fake.symbols),
    Form("curl --user=admin:", Fake.mixed, " url"),
    Form("curl -uadmin:", Fake.mixed, " url"),
    Form("curl -sSu admin:", Fake.mixed, " url"),
    Form("curl -u :", Fake.short, " url"),
    Form("curl -u \"admin:", Fake.phrase, "\" url"),
    Form("curl -u 'admin:", "a;b|" + Fake.short, "' url"),
    Form("curl --user=\"admin:", Fake.short, "\""),
    Form("curl -u admin:\"", Fake.phrase, "\" url"),
    Form("curl -u\"admin:", Fake.short, "\" url"),
    Form("curl -X POST \\\n  -H 'Accept: a; b' \\\n  -u admin:", Fake.short, " \\\n  url"),
    Form("curl -u \\\n  admin:", Fake.short),
    Form("curl \"https://example.com/?a=1&b=2\" -u admin:", Fake.short),
    Form("curl -d '{\n \"a\": 1\n}' -u admin:", Fake.short),
    Form("curl url 2>&1 -u admin:", Fake.short),
    Form("echo $(curl -u admin:", Fake.short, ")"),
    Form("/usr/bin/curl -u admin:", Fake.short, "; echo done"),
]

private let mysqlForms: [Form] = [
    Form("mysql -u root -p", Fake.short, " app"),
    Form("mariadb -p", Fake.mixed),
    Form("mysqldump -h db -p", Fake.symbols, " app > dump.sql"),
    Form("mysqladmin -p", Fake.short, " status"),
    Form("mysqlimport -p", Fake.short, " app data.txt"),
    Form("mysql -p'", Fake.phrase, "' app"),
    Form("mysql -p\"", "a;b " + Fake.short, "\" app"),
    Form("mysql -uroot \\\n  -p", Fake.short, " app"),
    Form("sudo mysql -p", "ab\\;" + Fake.short),
]

private let sshpassForms: [Form] = [
    Form("sshpass -p ", Fake.short, " ssh user@host"),
    Form("sshpass -p", Fake.mixed, " ssh user@host"),
    Form("sshpass -p '", Fake.phrase, "' ssh -p 22 host"),
    Form("sshpass -p \"", Fake.symbols, "\" scp a host:b"),
    Form("sshpass -v -p ", Fake.short, " ssh host"),
    Form("sshpass -P 'assphrase' -p ", Fake.short, " ssh host"),
    Form("sshpass \\\n  -p ", Fake.short),
]

private let passwordOptionForms: [Form] = [
    Form("tool login --password ", Fake.mixed),
    Form("tool --password ", Fake.symbols, " --verbose"),
    Form("tool --password \"", Fake.phrase, "\""),
    Form("tool --password '", Fake.mixed, "'"),
    Form("tool --password \\\n  ", Fake.mixed),
    Form("tool --password ", Fake.mixed, "; echo done"),
]

private let sqlForms: [Form] = [
    Form("CREATE USER app IDENTIFIED BY '", Fake.short, "';"),
    Form("alter user app identified by \"", Fake.mixed, "\""),
    Form("GRANT ALL ON *.* TO app Identified By '", Fake.phrase, "';"),
    Form("SET x IDENTIFIED BY '", Fake.short + "''s " + Fake.short, "';"),
    Form("CREATE USER app IDENTIFIED\n  BY '", Fake.short, "'"),
]

/// `IDENTIFIED WITH <plugin> BY`, with the plugin name bare or in any of the three quotes.
private let sqlPluginForms: [Form] = [
    Form("CREATE USER app IDENTIFIED WITH mysql_native_password BY '", Fake.short, "';"),
    Form("ALTER USER app IDENTIFIED WITH 'caching_sha2_password' BY '", Fake.mixed, "';"),
    Form("alter user app identified with `sha256_password` by \"", Fake.phrase, "\""),
    Form("CREATE USER app IDENTIFIED WITH\n  \"auth_plugin\"\n  BY '", Fake.short, "'"),
]

/// `IDENTIFIED BY PASSWORD`, which takes the hash of the password.
private let sqlHashForms: [Form] = [
    Form("CREATE USER app IDENTIFIED BY PASSWORD '", "*" + Fake.mixed, "';"),
    Form("grant all on *.* to app identified by password \"", Fake.mixed, "\""),
]

/// Oracle takes the password without quotes.
private let sqlUnquotedForms: [Form] = [
    Form("CREATE USER app IDENTIFIED BY ", Fake.short, ";"),
    Form("alter user app identified by ", Fake.mixed),
    Form("ALTER USER app IDENTIFIED BY ", Fake.mixed, " REPLACE old;"),
    Form("CREATE USER c##app IDENTIFIED BY ", Fake.short + "_#$1", "\nDEFAULT TABLESPACE users;"),
    Form("CREATE USER IF NOT EXISTS \"App\" IDENTIFIED BY ", Fake.short, " ACCOUNT UNLOCK;"),
    Form("CREATE ROLE clerk IDENTIFIED BY ", Fake.short, ";"),
    Form("GRANT CONNECT, RESOURCE TO app IDENTIFIED BY ", Fake.short, ";"),
    Form("GRANT ALL ON db.* TO 'app'@'%' IDENTIFIED BY ", Fake.short, " WITH GRANT OPTION;"),
    Form("CREATE DATABASE LINK l CONNECT TO app IDENTIFIED BY ", Fake.short, " USING 'db';"),
    Form("sql = \"ALTER USER app IDENTIFIED BY ", Fake.mixed, "\""),
    // A password that looks like a word needs ";" or a clause no sentence holds.
    Form("CREATE USER app IDENTIFIED BY ", "zebrafish", ";"),
    Form("alter user app identified by ", "Zebrafish", " ;"),
    Form("CREATE USER app IDENTIFIED BY ", "zebrafish", " WITH GRANT OPTION"),
    Form("CREATE USER app IDENTIFIED BY ", "zebrafish", "\nDEFAULT TABLESPACE users"),
    Form("CREATE USER app IDENTIFIED BY ", "zebrafish", " QUOTA UNLIMITED ON users"),
    Form("CREATE USER app IDENTIFIED BY ", "zebrafish", " PASSWORD EXPIRE"),
    Form("CREATE DATABASE LINK l CONNECT TO app IDENTIFIED BY ", "zebrafish", " USING 'db'"),
    Form("CREATE USER app IDENTIFIED BY ", "zebraFish"),
    // Only a word that ends like the name of a column reads like one.
    Form("CREATE USER app IDENTIFIED BY ", "zebra_fish"),
    Form("CREATE USER app IDENTIFIED BY ", "zebra_id", ";"),
    Form("CREATE USER app IDENTIFIED BY ", "zebra2_id"),
    Form("CREATE USER app IDENTIFIED BY ", "user_id", "\nDEFAULT TABLESPACE users"),
]

private let keyForms: [Form] = [
    Form("password: ", "Ab3(x)" + "Yz9kq"),
    Form("DB_PASSWORD=", "Xk9)" + "mP2vLq"),
    Form("password: ", "ab(cd)" + "Ef9gh"),
    Form("password: \"", Fake.phrase, "\""),
    Form("PASSWORD='", "abc " + "defgh1234", "'"),
    Form("{\"password\": \"", "my pass " + "w0rd!x", "\"}"),
    Form("password = \"", "open " + "se$ame now", "\""),
    Form("\"Authorization\": \"Bearer ", "abc " + Fake.mixed, "\""),
    Form("password: ", "password" + "1234X"),
    Form("password: ", "null" + "X9!abcd"),
    Form("token=", "changeme" + "2024X"),
    Form("api_key: ", "<VALUE>" + "Rest9abc"),
    Form("secret=", "$Ab3Cd" + "9Ef7Gh"),
    Form("secret=", "${VAR}" + "Rest9abc"),
]

private let positionPlaceholders = [
    "changeme", "password", "PASSWORD", "null", "none", "example", "your_db_password",
    "${DB_PASS}", "{{pw}}", "{{ pw }}", "$DB_PASSWORD", "$db_password", "$(cat file)",
    "***", "xxx", "XXXXXXXX", "...", "${DB_PASS:-}", "changeme.",
]

private let positions: [(prefix: String, suffix: String)] = [
    ("postgres://user:", "@h/db"),
    ("curl -u user:", " url"),
    ("curl -u \"user:", "\" url"),
    ("mysql -p", " app"),
    ("mysql -p\"", "\" app"),
    ("sshpass -p ", " ssh host"),
    ("sshpass -p \"", "\" ssh host"),
    ("CREATE USER a IDENTIFIED BY '", "';"),
]

private let urlNegatives = [
    "https://host:8080/a@b",
    "https://host:8080?mail=a@b",
    "https://example.com:443#team@b",
    "ssh://git@host:22/x",
    "git@host:org/repo",
    "http://[::1]:8080/a@b",
    "postgres://user:${DB_PASS}@h",
    "https://user:<password>@h",
    "https://x-access-token:${GITHUB_TOKEN}@github.com/org/repo.git",
    "https://x-access-token:$GITHUB_TOKEN@github.com/org/repo.git",
    "https://x-token-auth:<token>@bitbucket.org/org/repo.git",
    "https://user@example.com/a:b",
    "mailto:someone@example.com",
]

private let commandNegatives = [
    "curl -u admin",
    "curl -u admin https://example.com",
    "docker run -u 1000:1000 image",
    "curl url | docker run -u 1000:1000 image",
    "curl url && docker run -u 1000:1000 image",
    "curl url; docker run -u 1000:1000 image",
    "curl url\ndocker run -u 1000:1000 image",
    "curl -H 'x: -u a:b' url",
    "curl -u user:<password> url",
    "libcurl -u 1000:1000",
    "mysql -p dbname",
    "mysql -P3306 -h db",
    "mkdir -p dir",
    "ssh -p22 host",
    "mysql -e 'select 1' | mkdir -pv dir",
    "docker run --name mysql -p3306:3306 mysql:8",
    "mysql -p",
    "sshpass -e ssh host",
    "sshpass -e ssh -p 22 host",
    "sshpass -f file ssh -p22 host",
    "sshpass -p \"$SSHPASS\" ssh host",
    "sshpass -p <password> ssh host",
]

private let passwordOptionNegatives = [
    "docker login --password-stdin",
    "tool --password --verbose",
    "tool --password -Abc12345x",
    "tool --password STRING",
    "use --password to set it",
    "the --password authentication is required",
    "tool --password \"$DB_PASSWORD\"",
    "tool --password <your password>",
    "tool --password $(cat /run/secrets/pw)",
    "args = \"--password \" + value1 + \" now\"",
    "tool --db-password " + Fake.mixed,
]

private let sqlNegatives = [
    "the user is identified by the server",
    "IDENTIFIED BY '<password>'",
    "identified by \"changeme\"",
    "IDENTIFIED BY ''",
    "CREATE USER app IDENTIFIED WITH caching_sha2_password BY '<password>';",
    "CREATE USER app IDENTIFIED WITH caching_sha2_password BY '$DB_PASSWORD';",
    "CREATE USER app IDENTIFIED WITH mysql_native_password BY RANDOM PASSWORD;",
    "CREATE USER app IDENTIFIED WITH auth_socket;",
    "IDENTIFIED BY PASSWORD '<hash>'",
    "IDENTIFIED BY PASSWORD '$PW_HASH'",
    // The quotes of SQL do not tell a shell to take `$name` literally.
    "ALTER USER app IDENTIFIED WITH caching_sha2_password BY '$geheim';",
    "SET x IDENTIFIED BY PASSWORD '$geheim';",
    "CREATE USER app IDENTIFIED BY PASSWORD",
    "CREATE USER app IDENTIFIED BY password;",
    "ALTER USER app IDENTIFIED BY changeme;",
    "CREATE USER app IDENTIFIED BY RANDOM PASSWORD;",
    "CREATE USER app IDENTIFIED BY VALUES 'x';",
    "CREATE USER app IDENTIFIED BY X'';",
    "CREATE USER app IDENTIFIED BY &password;",
    "CREATE USER app IDENTIFIED BY :new_password;",
    "CREATE USER app IDENTIFIED BY $DB_PASSWORD;",
    "CREATE USER app IDENTIFIED BY <password>;",
    "CREATE USER app IDENTIFIED BY {password};",
    "Each user is identified by email",
    "Grant access to users identified by email.",
    "Create user accounts identified by email address.",
    "Connect to the server identified by hostname",
    "Grant access to users identified by email",
    "Create user accounts identified by email",
    "Connect to device identified by name\nThen press OK",
    "Grant access to users identified by UID",
    "Create user accounts identified by Email",
    "Grant access to users identified by badge using the portal",
    "Connect to devices identified by name require a PIN",
    "Grant access to users identified by role enable it",
    "Create user accounts identified by email replace old ones",
    "Create user accounts identified by email profile settings",
    "Grant access to users identified by email -- see below",
    "Create user accounts identified by email\"",
    // The name of a column at the end of a sentence.
    "Create user accounts identified by user_id",
    "Grant access to users identified by account_number",
    "Create user accounts identified by user_id\nThen continue",
    "Create user accounts identified by userId",
    "Grant access to users identified by accountID",
]

private let keyNegatives = [
    "token = request.headers.get(\"Authorization\")",
    "let secret = KeychainSecretStore()",
    "let secret = KeychainStore<String>()",
    "token = this.config?.token(for9).value",
    "token = $this->config->getToken();",
    "token = (user.token2 ?? fallback)",
    "token = \\(accessToken)&x",
    "token: getToken(1)}",
    "try client.login(password: masterPassword)",
    "let x = Session(token: refreshToken2).start()",
    "run(Client(secret: config.clientSecret))",
    "`Parker(secret: SecretDetector())`",
    "send([\"password\": masterPassword])",
    "password: \"Enter your password\"",
    "\"password\": \"Mindestens 8 Zeichen\"",
    "password: \"Neues Passwort (optional)\"",
    "password: \"Enter your password!\"",
    "echo \"Password: \"; read x; echo \"a1 b\"",
    "password: changeme",
    "password: password",
    "password: null",
    "secret: none,",
    "password: \"null\"",
    "token=${GITHUB_TOKEN}",
    "token={{access_token}}",
    "token={{ access_token }}",
    "api_key: <your key>",
    "api_key: <insert-your-key here>",
    "password: \"<your key>\"",
    "DB_PASSWORD=$DB_PASSWORD",
    "token=$(cat file)",
    "token=$(security find-generic-password -w)",
    "api_key=your_api_key_here",
    "<add key=\"x\" value=\"password=<VALUE></add>\"/>",
    "url?password=<VALUE>&user=x",
]

/// Passwords that start like a port in front of a query or fragment.
private let portLikeForms: [Form] = [
    Form("redis://:", "2024#" + Fake.short, "@host"),
    Form("redis://:", "123?db=" + Fake.short, "@db.local"),
    Form("postgres://admin:", "123?" + Fake.short, "@db"),
    Form("postgres://admin:", "2024#" + Fake.short, "@db"),
]

/// Quoted passwords that hold the characters concatenation is written with.
private let operatorForms: [Form] = [
    Form("mysql -p\"", "+" + Fake.short + "+", "\" app"),
    Form("sshpass -p '", "a + " + Fake.short, "' ssh host"),
    Form("IDENTIFIED BY '", "&" + Fake.short + "&", "';"),
    Form("curl -u \"admin:", "." + Fake.short + ".", "\" url"),
]

/// Values that look a little like code or a variable but are none.
private let nearCodeForms: [Form] = [
    Form("password: ", "password" + "1234X"),
    Form("password: ", "null" + "X9!abcd"),
    Form("password: ", "Summer" + "2024!"),
    Form("password: ", "Ab[3]" + "xYz9kq"),
    Form("password: ", "{pw}" + "Rest9abc"),
    Form("password: ", "%s" + "Rest9abcd"),
    Form("password: ", "${HOME}" + "Rest9abc"),
    Form("mysql -p", "$1" + "$abc"),
]

private let templateNegatives = [
    "url = f\"postgresql://{user}:{password}@{host}/db\"",
    "url = f\"postgresql://{cfg.user}:{cfg.password}@{cfg.host}/db\"",
    "\"mongodb://%s:%s@%s\" % (user, pw, host)",
    "\"mongodb://%(user)s:%(password)s@%(host)s\" % config",
    "let url = \"postgres://\\(user):\\(pw)@host\"",
    "let url = \"postgres://\\(user):\\(config.password(for: user))@host\"",
    "url = \"postgres://app:#{pw}@db\"",
    "mysql -u root -p\"$1\"",
    "mysql -p$1 app",
    "curl -u \"admin:$2\" url",
    "sshpass -p \"$1\" ssh host",
    "cursor.execute(\"CREATE USER x IDENTIFIED BY '%s'\" % pw)",
    "IDENTIFIED BY '{password}'",
    "tool --password \"{password}\"",
    "DB_PASSWORD={db_password}",
    "url?password={password}&user={user}",
    "password=%(db_password)s",
]

private let concatenationNegatives = [
    "\"CREATE USER x IDENTIFIED BY '\" + pw + \"'\"",
    "'CREATE USER x IDENTIFIED BY \"' + pw + '\"'",
    "\"CREATE USER x IDENTIFIED BY '\"+pw+\"'\"",
    "\"CREATE USER x IDENTIFIED BY '\" . $pw . \"'\"",
    "\"mysql -u root -p\" + pw + \" db\"",
    "\"mysql -u root -p\"+pw+\" db\"",
    "\"mysql -u root -p\" + getPassword(\"x\")",
    "\"sshpass -p \" + pw + \" ssh host\"",
    "\"sshpass -p\" + pw + \" ssh \" + host",
    "\"curl -u admin:\" + pw + \" url\"",
    "\"curl -u admin:\"+pw+\" url\"",
    "'curl -u admin:' + pw + ' url'",
    "\"curl -u \\\"admin:\" + pw + \"\\\" url\"",
]

private let nameChainNegatives = [
    "const body = { password: passwordRef.current?.value }",
    "password: passwordRef.current?.value,",
    "password: passwordController.text!,",
    "password: passwordController.text!)",
    "password: passwords[index]",
    "{ password: passwords[index] }",
    "token = tokens[0].value",
    "secret: this.secrets?.[name]",
    "token: session!.accessToken",
]

private let variablePathNegatives = [
    "GOOGLE_APPLICATION_CREDENTIALS=${HOME}/.aws/credentials",
    "GOOGLE_APPLICATION_CREDENTIALS=\"${HOME}/keys/service account 1.json\"",
    "TOKEN_FILE=${XDG_RUNTIME_DIR}/token",
    "TOKEN_FILE=$XDG_RUNTIME_DIR/token",
    "TOKEN_FILE=$HOME/.config/token",
    "export SECRET_PATH=\"$(pwd)/secrets/token.json\"",
]

/// Unquoted URLs with shell separators in the password, where the URL stands on its own.
private let separatorURLForms: [Form] = [
    Form("postgres://admin:", "Ab3&" + "xy9;Qz", "@db/app"),
    Form("DATABASE_URL=postgres://admin:", "Ab3&" + "xy9", "@db/app"),
    Form("export DATABASE_URL=amqp://guest:", "a|" + Fake.short, "@broker"),
    Form("db:\n  url: postgres://admin:", "a;" + Fake.short, "@db/app"),
    Form("# local\n  redis://:", "a&" + Fake.short, "@cache:6379"),
    Form("\"jdbc:mysql://root:", "a&" + Fake.short, "@db/app\""),
    Form("url=jdbc:postgresql://root:", "123&" + Fake.short, "@db/app"),
]

/// Words that stay detected behind `--password`.
private let passwordOptionWordForms: [Form] = [
    Form("tool --password ", "Sommer2024" + "!"),
    Form("tool --password ", "correct-horse-" + "42", " run"),
]

/// Passwords shaped like a member or element: with digits, in quotes or not named like a
/// variable.
private let chainShapedForms: [Form] = [
    Form("password: ", "Hallo." + "Welt2024!"),
    Form("DB_PASSWORD=", "Max." + "Power2024!"),
    Form("password: \"", "Hallo." + "Welt2024!", "\""),
    Form("password: ", "Hallo." + "Welt!"),
    Form("password: ", "hallo." + "welt2024!"),
    Form("password: ", "meine." + "katze!"),
    Form("password: ", "Passwort." + "Welt2024!"),
    Form("password: ", "Pass" + "[2024]"),
    Form("password: ", "geheim" + "[2024]"),
    Form("password: ", "Geheim" + "[Welt]"),
    Form("password: \"", "geheim" + "[welt]x", "\""),
    Form("password: '", "geheim?." + "welt", "'"),
    Form("password: ", "iloveyou." + "Mom!"),
    Form("password: ", "correct.Horse." + "battery!"),
    Form("password: ", "$ecure" + "$ystem1"),
    Form("password: ", "$$ecure" + "$$ystem1"),
    Form("password: ", "{}!}" + "Ab3xyz9"),
    Form("password: ", "%d|" + "Ab3xyz9q"),
]

/// Literals that start with `$`: a `!` or `?` behind the name, single quotes or further words
/// make them more than a variable.
private let dollarPasswordForms: [Form] = [
    Form("password: ", "$ecret" + "123!"),
    Form("DB_PASSWORD='", "$ummer" + "2024!", "'"),
    Form("PASSWORD=", "$WINTER" + "2024!"),
    Form("password: ", "$winter" + "2024?"),
    Form("PASSWORD=", "$$ummer" + "2024!"),
    Form("password='", "$unshine" + "2024", "'"),
    Form("{\"password\": '", "$UNSHINE" + "2024", "'}"),
    Form("password='", "$$unshine" + "2024", "'"),
    Form("password='", "$unshine." + "$ummer", "'"),
    Form("sshpass -p '", "$unshine" + "2024", "' ssh host"),
    Form("password: \"", "$ecret123" + " horse battery", "\""),
    Form("PASSWORD='", "$unshine," + " horse battery", "'"),
]

/// Command-line forms: `--password` values that end in punctuation, proxy credentials, literals
/// in single quotes, quoted URLs and the MySQL clients.
private let commandLineForms: [Form] = [
    Form("tool --password ", "Abcde12" + "!"),
    Form("tool --password ", "Abcde12" + ".", " Then run it."),
    Form("tool --password ", "Sommerzeit" + "!"),
    Form("curl -U admin:", Fake.short, " url"),
    Form("curl -x proxy:8080 -sU admin:", Fake.mixed, " url"),
    Form("curl --proxy-user admin:", Fake.short, " url"),
    Form("curl --proxy-user=admin:", Fake.short),
    Form("curl -u 'admin:", "$geh" + "eim", "' url"),
    Form("'postgres://admin:", "$geh" + "eim", "@h/db'"),
    Form("DATABASE_URL='postgres://admin:", "$geh" + "eim", "@h/db'"),
    Form("curl 'https://admin:", "$geh" + "eim", "@h/x'"),
    Form("password='", "$ummer/" + "2024x", "'"),
    Form("\"postgres://admin:", "ab'" + Fake.short, "@h/db\""),
    Form("'postgres://admin:", "ab\"" + Fake.short, "@db/app'"),
    Form("psql \"postgres://admin:", "a<b>`" + Fake.short, "@db/app\""),
    Form("psql 'postgres://admin:", "a>`|" + Fake.short, "@db/app'"),
    Form("mysql -p", "$geh" + "eim:1234", " app"),
    Form("mysql -p", "$Geh" + "eim:1234"),
    Form("mysql -p'", "$geh" + "eim:1234", "' app"),
    Form("mysql --password=", Fake.short, " app"),
    Form("mariadb --password=\"", Fake.phrase, "\""),
    Form("find . -name mysql -exec mysql -p", Fake.short, " \\;"),
    Form("(run tool --password ", "Abc12345)."),
    Form("(tool --password ", "Abc12345),", " then"),
    Form("tool --password ", "%Winter2024%"),
    Form("mysql -p", "%Winter2024%", " app"),
    Form("sshpass -p ", "%WINTER%!", " ssh h"),
    Form("\"jdbc:postgresql://u:", "ab<" + Fake.short, "@host\""),
    Form("tool --password=", "Sommerzeit" + "?"),
    Form("tool --password '", "supergeheimwort" + "!", "'"),
    Form("docker exec -it shop-name mysql -uroot -p", Fake.short),
    Form("x --service-name mysql -p", Fake.short),
    Form("mysql -p", "$Pass" + "port:2024"),
    Form("mysql -p", "$im" + "port:1234"),
    Form("mysql -p", "$sup" + "port:1234"),
    Form("mysql -p", "$myp" + "ortal:1234"),
    Form("curl -u $env:DB_USER:", Fake.short, " url"),
    Form("curl -u \"$env:DB_USER:", Fake.short, "\" url"),
    Form("curl -u DOMAIN\\$env:USER:", Fake.short, " url"),
    Form("curl -u DOMAIN\\user:", Fake.short, " url"),
    Form("curl -u $env:USERDOMAIN\\user:", Fake.short, " url"),
    Form("\"mysql://$env:DB_USER:", Fake.short, "@localhost\""),
    Form("\"mysql://${env:DB_USER}:", Fake.short, "@localhost\""),
    // `$env` is also an ordinary variable, followed by the password.
    Form("\"mysql://$env:", "Geheim2024", "@localhost\""),
    Form("mysql -p", "$ENV{'PW'}" + Fake.short, " app"),
    Form("mysql -p'", "rune", "' app"),
    Form("mysql -p", "rune" + Fake.short, " app"),
    Form("/usr/bin/mysql -p", Fake.short, " -e status"),
]

private let commandLineNegatives = [
    "mysql -p$(VAR):3306",
    "mysql -p$(DB_PORT):3306",
    "mysql -p$dbport:3306",
    "mysql -p3306-3310:3306-3310",
    "mysql -p127.0.0.1:3306-3310:3306-3310",
    "docker run --name=mysql -p3306-3310:3306 mysql",
    "find . -name mysql -print",
    "find . -iname mysql -print",
    "find /var -name mariadb -prune -o -print",
    "curl -u admin:$env:DB_PASS url",
    "curl -u \"admin:$env:DB_PASS\" url",
    "curl -u admin:%DB_PASS% url",
    "mysql -p%DB_PASS%",
    "mysql -p\"%DB_PASS%\" app",
    "mysql -p$env:DB_PASS app",
    "mysql --password=$MYSQL_PWD app",
    "sshpass -p %DB_PASS% ssh h",
    "postgres://a:%DB_PASS%@h/db",
    "postgres://a:$env:DB_PASS@h/db",
    "password: %DB_PASS%",
    "TOKEN_FILE='$HOME/.config/token'",
    "curl -u \"admin:$geheim\" url",
    "\"postgres://admin:$geheim@h/db\"",
    "[\"https://example.com:443\", \"a@b\"]",
    "f\"postgresql://user:{os.environ['DB_PASSWORD']}@localhost/db\"",
    "f\"postgresql://user:{config['password']}@h/db\"",
    "f'postgresql://user:{os.getenv(\"PW\")}@h/db'",
    "\"postgres://u:'${PASS}'@h/db\"",
    "\"postgres://u:'$PASS'@h/db\"",
    "'postgres://admin:\"+password+\"@localhost'",
    "tool --password Sommerzeit?",
    "tool --password Sommerzeit.",
    "tool --password supergeheimwort!",
    "mysql -p$DB_PORT:3306",
    "mysql -p$dbPort:3306",
    "mysql -p$hostPort:3306",
    "mysql -p$HOSTPORT:3306",
    "mysql -p$portNumber:3306",
    "\"postgres://u:`get_pw`@h/db\"",
    "\"https://example.com:443<br>sales@example.com\"",
    "git clone https://u:ab&cd@host/r",
    "\"mysql://root:{$config['pw']}@localhost\"",
    "\"mysql://root:{$_ENV['PW']}@localhost\"",
    "\"mysql://root:{$config[\"db\"]['pw']}@localhost\"",
    "\"mysql://root:{$this->config->pw}@localhost\"",
    "\"mysql://root:$ENV{'PW'}@localhost\"",
    "\"mysql://root:$ENV{PW}@localhost\"",
    "mysql -p$myport:3306",
    "mysql -p$MYPORT:3306",
    "curl -u $env:DB_USER:$env:DB_PASS url",
    "curl -u \"$env:DB_USER:$env:DB_PASS\" url",
    "curl -u ${env:DB_USER}:${env:DB_PASS} url",
    "curl -u $env:DB_CREDENTIALS url",
    "curl -u DOMAIN\\$env:USER:$env:DB_PASS url",
    "curl -u \"DOMAIN\\$env:USER:$env:DB_PASS\" url",
    "curl -u $env:USERDOMAIN\\$env:USERNAME:$env:DB_PASS url",
    "curl -u DOMAIN\\${env:USER}:${env:DB_PASS} url",
    "\"mysql://$env:DB_USER:$env:DB_PASS@localhost\"",
    "\"mysql://${env:DB_USER}:${env:DB_PASS}@localhost\"",
    "mysql://$env:DB_USER:$env:DB_PASS@localhost",
    "mysql -p$ENV{'PW'}",
    "mysql -p$ENV{'PW'} app",
    "mysql -p$ENV{\"PW\"} app",
    "sshpass -p $ENV{'PW'} ssh h",
    "curl -u admin:$ENV{'PW'} url",
    "tool --password $ENV{'DB_PASSWORD'} x",
    "find /var/lib/mysql -print",
    "find /var/lib/mysql -print0 | xargs -0 ls",
    "find /var/lib/mysql -type f -printf '%p'",
    "find /var/lib/mysql -perm 600",
    "find . -path ./mysql -prune",
    "find . -path ./mysql -prune -o -print",
    "find /etc/mysql -path '*/conf.d'",
    "(find /var/lib/mariadb -print)",
    "sh -c \"find /var/lib/mysql -print\"",
    "ssh host 'find . -path ./mysql -prune'",
    "Run `find /var/lib/mysql -print0` first.",
]

/// Passwords that begin like a placeholder name: quoted, or starting with an uppercase letter.
private let placeholderNamePasswordForms: [Form] = [
    Form("DB_PASSWORD=\"", "Password" + "Summer2024!", "\""),
    Form("password: ", "Password" + "Neu2024!"),
    Form("password: ", "Password." + "Welt2024!"),
    Form("password='", "password_" + "Prod2024", "'"),
    Form("PASSWORD='", "Changeme" + "Sommer2024!", "'"),
    Form("secret: \"", "example" + "Secret2024!", "\""),
]

/// A `$` in front of one word and a number of three or more digits is a password, not a variable.
private let dollarNumberForms: [Form] =
    ["", ".", ":", "]", "}", ">", "="].flatMap { end in
        [
            Form("password: ", "$ummer" + "2024" + end),
            Form("password: \"", "$ummer" + "2024" + end, "\""),
        ]
    } + [
        Form("PASSWORD=", "$ummer" + "2024"),
        Form("password: ", "$ummer" + "2024="),
        Form("mysql -p", "$ummer" + "2024", " app"),
    ]

/// Shell words glued together from quoted and unquoted parts, ANSI-C quoting included.
private let shellWordForms: [Form] = [
    Form("mysql -p", "abc'def'", " app"),
    Form("mysql -p'", "ab'\\''cd", "' app"),
    Form("mysql -p", "abcdefgh'def'", " app"),
    Form("sshpass -p ", "abc'def'", " ssh h"),
    Form("sshpass -p '", "ab'\\''cd", "' ssh h"),
    Form("sshpass -p ", "\"ab\"cd", " ssh h"),
    Form("tool --password ", "abc1'def2'", " x"),
    Form("tool --password '", "abcd1234'\\''efgh", "' x"),
    Form("curl -u a:'", "ab'\\''cd", "' url"),
    Form("curl -u 'a:", "ab'\\''cd", "' url"),
    Form("PASSWORD='", "abcd1234'\\''efgh", "'"),
    Form("PASSWORD=", "abcd1234'efgh'"),
    Form("PASSWORD=", "abc'defgh1234'"),
    Form("PASSWORD='", "ab'\\''cdefgh12", "'"),
    Form("mysql -p$'", "ab cd", "' app"),
    Form("mysql -p$'", "ab\\'cd", "' app"),
    Form("sshpass -p $'", "abcd", "' ssh h"),
    Form("tool --password $'", "Abcd1234", "' x"),
    Form("curl -u a:$'", "abcd", "' url"),
    Form("curl -u $'a:", "abcd", "' url"),
    Form("PASSWORD=$'", "Abcd1234xy", "'"),
    Form("PASSWORD=$'", "abc def 1234", "'"),
    // A short start in double quotes, glued to more quotes or to a plain word.
    Form("PASSWORD=\"", "abc\"'defgh1234'"),
    Form("export PASSWORD=\"", "ab\"cdefgh12"),
    // `.`, `/`, `=` and `:` between a quote and a letter or digit carry the word on.
    Form("mysql -p", "'Abcd1234'.efgh", " app"),
    Form("mysql -p", "\"ab\"/cdefgh", " app"),
    Form("mysql -p", "\"ab\"=cdefgh", " app"),
    Form("mysql -p", "'Abcd1234':efgh1", " app"),
]

/// Assignments other than a single `:` or `=`, and `;` in an assignment on its own line.
private let assignmentForms: [Form] = [
    Form("PASSWORD=", "abc;defgh1234"),
    Form("export PASSWORD=", "abc;defgh1234"),
    Form("# env\nDB_PASSWORD=", "abcd1234;efgh", "\nUSER=a"),
    Form("PASSWORD:=", "Abcd1234x"),
    Form("PASSWORD := ", "Abcd1234x"),
    Form("PASSWORD::=", "Abcd1234x"),
    Form("password := \"", "Abcd1234x", "\""),
    Form("PASSWORD==", "Abcd1234x"),
    Form("password == \"", "Abcd1234x", "\""),
    Form("if password === '", "Abcd1234x", "' {"),
]

/// `;` in a quoted value whose start alone is too short for the key/value rule.
private let quotedSemicolonForms: [Form] = [
    Form("TOKEN=\"", "abc;defgh1234", "\""),
    Form("TOKEN='", "abc;defgh1234", "'"),
    Form("export TOKEN=\"", "abc;defgh1234", "\" && ./run"),
    Form("token: \"", "abc;defgh1234", "\""),
    Form("{\"password\": \"", "Ab;1x;9z", "\"}"),
]

/// `;` in a quoted text that is code, markup or a list of parameters.
private let quotedSemicolonNegatives = [
    "password: \"&Uuml;ber&nbsp;1234\"",
    "password: \"&lt;Passwort2&gt;\"",
    "password: \"$PW;$OTHER1234\"",
    "token: \"a;Path=/;Max=3600\"",
    "a=\"password=\"+p;b1=\"c\"",
    "password: \"changeme;changeme2\"",
]

/// Comparisons without spaces and a doubled `=` in a string: the operator is not part of the value.
private let comparisonForms: [Form] = [
    Form("password==\"", "Abcd1234x", "\""),
    Form("password==='", "Abcd1234x", "'"),
    Form("if token==\"", "Abcd1234x", "\":"),
    Form("password=='", "Abcd1234x", "';"),
    Form("\"password==", "Abcd1234x", "\""),
    Form("PASSWORD==", "abcd;efgh1234"),
    Form("PASSWORD==", "abc'defgh1234'"),
]

/// A quoted value that reads as an assignment itself is matched as a whole.
private let assignmentInValueForms: [Form] = [
    Form("password='", "token=Abcd1234x{", "'"),
    Form("password=\"", "secret=Abcd1234x", "\""),
    Form("password: \"", "password=Abcd1234x", "\""),
]

/// A word that is not judged a secret as a whole leaves the part in front of its quotes.
private let failedWordForms: [Form] = [
    Form("PASSWORD=", "Secret2024", "'(!)'"),
    Form("PASSWORD=", "Hunter2024", "'('"),
]

/// Quotes escaped inside a string, as in JSON held by JSON.
private let escapedQuoteForms: [Form] = [
    Form("{\\\"password\\\": \\\"", "Abcd1234x", "\\\"}"),
    Form("{\\\"password\\\":\\\"", "Abcd1234x", "\\\"}"),
    Form("\"{\\\"password\\\": \\\"", "correct horse 42x", "\\\"}\""),
    Form("password=\\\"", "Abcd1234x", "\\\""),
    Form("{\\\"Authorization\\\": \\\"Bearer ", "Abcd1234x", "\\\"}"),
]

/// Unquoted values with spaces that an outer string ends.
private let outerStringForms: [Form] = [
    Form("\"Server=x;Password=", "my pass w0rd", ";Db=y\""),
    Form("\"PASSWORD=", "correct horse 42x", "\""),
    Form("-e 'DB_PASSWORD=", "abc defgh1234", "'"),
    Form("\"password=", "abcd1234 efgh5678", "\""),
]

private let longValue = String(repeating: "aB3x", count: 200)

private let longForms: [Form] = [
    Form("password=", longValue),
    Form("mysql -p", longValue, " app"),
    Form("tool --password ", longValue),
    Form("curl -u a:", longValue, " url"),
    Form("sshpass -p ", longValue, " h"),
    Form("password: \"", longValue, "\""),
    Form("\"password=", longValue, "\""),
]

/// Values inside a command substitution: its closing parenthesis is not part of them.
private let substitutionForms: [Form] = [
    Form("x=$(mysql -p", "abc'def'", ")"),
    Form("x=$(curl -u a:", "abc'def'", ")"),
    Form("x=$(sshpass -p ", "\"ab\"cd", ") && y"),
    Form("x=\"$(mysql -p", "abc'def'", ")\""),
    Form("x=$(echo $(mysql -p", "abc'def'", "))"),
    Form("x=$(mysql -p$'", "ab cd", "')"),
    Form("x=$(mysql -p", "ab'(cd'", ")"),
    Form("x=$(cmd PASSWORD=", "abcd1234'efgh'", ")"),
    Form("x=$(mysql -p", longValue, ")"),
    Form("x=$(curl -u a:", longValue, ")"),
    Form("x=$(cmd password=", longValue, ")"),
    // Parentheses the value opened itself, or holds in quotes, stay.
    Form("x=$(mysql -p", "ab(c)'def'", ")"),
    Form("x=$(mysql -p", "abc'de)'", ")"),
    Form("mysql -p", "abc'def'(g)", " app"),
]

/// A string that ends in front of code, as in minified sources.
private let codeBehindStringForms: [Form] =
    ["?b:c", "%2", "!==b", "#x", "-1", "*n", "^m", "~m"].flatMap { code in
        [
            Form("password=\"", "abc12345", "\"" + code),
            Form("x='?token=", "abc12345", "'" + code),
        ]
    } + [Form("password=\"", longValue, "\"?b:c")]

/// Variables a surrounding string expands, `$$(…)` of Makefiles, and code that only looks like
/// glued shell words.
private let expansionNegatives = [
    "sh -c \"mysql -p'$MYSQL_PWD' app\"",
    "sh -c \"mysql -p'$pw' app\"",
    "bash -c \"curl -u 'admin:$PASS' url\"",
    "ssh h \"sshpass -p '$PASS' ssh x\"",
    "sh -c \"PASSWORD='$DB_PASSWORD' ./run\"",
    "\"password='$PASSWORD'\"",
    "\"Password='$db_password';\"",
    "sh -c \"psql 'postgres://u:$pass@host'\"",
    "eval \"export TOKEN='$GITHUB_TOKEN'\"",
    "mysql -p$$(cat /run/secrets/pw)",
    "mysql -p\"$$(cat pw)\" app",
    "sshpass -p $$(cat pw) ssh h",
    "sshpass -p \"$$(cat pw)\" ssh h",
    "curl -u a:$$(cat pw) url",
    "curl -u \"a:$$(cat pw)\" url",
    "DB_PASSWORD=\"$$(openssl rand -hex 16)\"",
    "mysql -p$$(PW)",
    "mysql -p\"$DB_PORT\":3306",
    "password=\"+password+\"",
    "url = 'x?password=' + encodeURIComponent(pw1)",
    "password=\"\"",
    "if password == confirmPassword {",
    "token = TOKEN_PREFIX::default()",
    "TOKEN=$TOKEN_1;run",
    "Server=x;Password=abc;Timeout=30",
    "\"token = ? AND user_id = 1\"",
    "\"password=abc user=bob1\"",
    "sh -c \"PGPASSWORD=$PGPASS psql -h db1\"",
    "ssh h \"TOKEN=${TOKEN} ./deploy.sh v2\"",
    "sh -c \"PGPASSWORD=abc psql -h db1\"",
    "f\"password={pw} for host1\"",
    "echo \"x\" token=abc run1 \"y\"",
    "{\"url\":\"?token=abc\",\"b\":\"c1\"}",
    String(repeating: " ", count: 1_100) + "{\"url\":\"?token=abc\",\"b\":\"c1\"}",
    "x = \"token=abc\"+suffix1+\"&y\"",
]

/// Passwords that stand close to the messages with values: a placeholder, a variable, a
/// technical term or a required-field mark must not hide the rest.
private let nearMessageForms: [Form] = [
    Form("password: \"", "OAuth2 " + "Summer2024 horse", "\""),
    Form("password: \"", "%d-stellig " + "Ab3xyz9q", "\""),
    Form("password: \"", "$DATABASE_USER " + "Ab3xyz9q", "\""),
    Form("password='", "$DATABASE_USER " + "horse battery", "'"),
    Form("password: \"", "$SOMMERZEIT " + "horse battery", "\""),
    Form("password: \"", "horse " + "$geh@$Eim2 battery", "\""),
    Form("password: \"", "say $(echo " + "Ab3xyz9q) twice", "\""),
    Form("password: ", "Password*" + "Ab3xyz9q"),
    Form("password: ", "process.env.X!" + "Ab3xyz9q"),
    // Braces and `$name` chains that are not clear placeholders.
    Form("DB_PASSWORD=", "{summer2024}" + "{winter2025}"),
    Form("postgres://admin:", "{summer}" + "{winter}", "@db.local/app"),
    Form("mysql -p", "{summer}" + "{winter}", " app"),
    Form("password: \"", "horse " + "$pass1@$word2 battery", "\""),
    Form("password: \"", "horse " + "$open@$sesame battery", "\""),
    Form("password: \"", "horse " + "$(sesame2024 battery", "\""),
    // A leading variable in capitals in front of words that do not read as a sentence.
    Form("password: \"", "$SECRET_WORD " + "horse battery", "\""),
    Form("password: \"", "$SUMMER2024_PW " + "is not mine", "\""),
    Form("password: \"", "$OAUTH2_SECRET " + "horse battery", "\""),
]

/// Passwords that look like a template marker, a placeholder or a name in code, but are none.
private let lookalikeForms: [Form] = [
    Form("password: ", "{Summer" + "2024}"),
    Form("password: \"", "{Sommer" + "2024}!", "\""),
    Form("password: ", "%s&" + "Rest9abc"),
    Form("password: ", "{x}&" + "Rest9abc"),
    Form("password: ", "<x>|" + "Rest9abc"),
    Form("password: \"", "${VAR}|" + "Rest9abc", "\""),
    Form("password: ", "your_" + "Abc123X"),
    Form("password: ", "password" + "Sommer2024!"),
    Form("{password: ", "password" + "Sommer2024!}"),
    Form("[password: ", "password" + "Sommer2024!]"),
    Form("password: ", "password" + "Sommer2024!:"),
    Form("api_key: ", "your_" + "S3cretKey"),
    Form("api_key: ", "your_" + "S3Summer2024"),
    Form("password=", "${PW}|" + "base64Decode7"),
    Form("password=", "{x}&" + "useTLSv1"),
    Form("password: \"", "Sommer" + "2024)", "\""),
    Form("password='", "Sommer" + "2024)!", "'"),
    Form("{\"user\": \"a\", \"password\": \"", "Sommer" + "2024)", "\"}"),
]

/// What still looks like a placeholder or code next to the forms above.
private let lookalikeNegatives = [
    "password: {password}",
    "password: {param1}",
    "password: {SHA256}",
    "password=%s&user=x",
    "url?password={password}&page=2",
    "url?password=<VALUE>&userId=Ab12",
    "password=${DB_PASS}|base64",
    "password={{pw}}&&Retry2x()",
    "api_key: your_api_key_here",
    "api_key: your_OAuth2_Token",
    "api_key: your_S3SecretKey",
    "token=your_OAuth2Token",
    "url?password=<pw>&useTLSv1",
    "url?user=a&password=${PW}&useTLSv1",
    "url?password={password}&useTLSv1",
    "password=${PW}|base64Decode",
    "password={{pw}}|sha256",
    "password: \"$OAUTH2_CLIENT_SECRET is not set\"",
    "password: \"$DB1_USER is missing\"",
    "password: passwordHash2!",
    "password: passwordHash2024",
    "login(password: passwordField2024!)",
    "password: refreshToken2)",
    "password: \"%env(APP_SECRET)%\"",
    // The first quote closes one string, the second opens the next: code between two strings.
    "f(\"password=\"+userPwd)+\"&a=1\"",
    "f('password='+userPwd)+'&a=1'",
    "q(x?\"password=\":p.value)+\"&a=1\"",
]

/// Passwords the detector misses, as docs/secret-detection.md says.
private let knownLimits = [
    "password: geheim[Welt]",
    "password: geheim[12]",
    "password: geheim?.Welt",
    "password: \"correct horse battery staple\"",
    "password: \"Sommer 2024 Berlin\"",
    "password: <a>Geheim2024</a>",
    "password: Sommer2024)",
    "password: \"Sommer(2024)\"",
    "password: \"(Sommer2024)\"",
    "password: {summer2024}",
    "password: %s&geheim",
    "password: passwordSommer2024",
    "password: passwordHash2!",
    "login(password: passwordSommer2024!)",
    "password: %s&geheim123",
    "password: {name}&geheim123",
    "password: <x>&geheim123",
    "password: ${VAR}|geheim",
    "url?password={x}&Rest9abc",
    "CREATE USER app IDENTIFIED BY user_id",
    "password: \\\"open $esame1 now\\\"",
    "password: \"open $esame1 now\"",
    "password: \"{summer}@{winter} horse battery\"",
    "password: \"{summer}:{winter} horse battery\"",
    "password: \"{summer}/{winter} horse battery\"",
    "password: {summer}:{winter} horse battery",
    "password: \"My Password*\"",
    "TOKEN=\"abc;defgh=1234\"",
    "TOKEN=\"abc&amp;defgh1234\"",
    "TOKEN=\"abc,defgh1234\"",
    "api_key: your_S3Geheim",
    "export TOKEN=abc;defgh1234 && ./run",
]

/// What docs/secret-detection.md says is recognised next to those limits.
private let besideKnownLimits = [
    "password: \"geheim[Welt]\"",
    "password: \"geheim[12]\"",
    "password: \"geheim?.Welt\"",
    "password: \"Sommer2024 in Berlin\"",
    "password: Ab3(x)Yz9kq",
    "password: \"passwordSommer2024\"",
    "{password: passwordSommer2024!}",
    "password: %s&Rest9abc",
    "password: %s|geheim123",
    "password: {name}|geheim",
    "password: \"Password*\"",
    "CREATE USER app IDENTIFIED BY user_id;",
]

private let positiveForms: [Form] = [
    dollarNumberForms, shellWordForms, assignmentForms, escapedQuoteForms, outerStringForms,
    longForms, substitutionForms, codeBehindStringForms, comparisonForms, failedWordForms,
    assignmentInValueForms, quotedSemicolonForms,
    urlForms, curlForms, mysqlForms, sshpassForms, passwordOptionForms, sqlForms, sqlPluginForms,
    sqlHashForms, sqlUnquotedForms, keyForms,
    portLikeForms, operatorForms, nearCodeForms, separatorURLForms,
    passwordOptionWordForms, chainShapedForms, dollarPasswordForms, commandLineForms,
    placeholderNamePasswordForms, nearMessageForms, lookalikeForms,
].flatMap { $0 }

@Suite struct SecretDetectorFormTests {
    private let detector = SecretDetector()

    private func values(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    @Test(arguments: positiveForms)
    fileprivate func matchesExactlyTheValue(form: Form) {
        let matches = detector.detect(in: form.text)

        #expect(matches.map { String(form.text[$0.range]) } == [form.value])
        #expect(matches.map(\.kind) == [.keyValueSecret])
        #expect(matches.map(\.confidence) == [.medium])
    }

    @Test(arguments: [urlNegatives, commandNegatives].flatMap { $0 })
    func ignoresURLsAndCommandsWithoutAPassword(text: String) {
        #expect(values(text) == [])
    }

    @Test(arguments: [
        ("curl -U proxy:", " -u admin:", " url"),
        ("curl -u admin:", " -U proxy:", " url"),
        ("curl --proxy-user proxy:", " --user admin:", " url"),
    ])
    func findsBothCredentialsOfOneCurlCommand(first: String, second: String, end: String) {
        let text = first + Fake.short + second + Fake.mixed + end

        #expect(values(text) == [Fake.short, Fake.mixed])
    }

    private static let filler = String(
        repeating: "some ordinary words in a line.\n", count: 100)

    /// macOS put `—` in place of a typed `--`. The same counts behind it, in short and long texts.
    @Test(
        arguments: [
            positiveForms.map(\.text), commandNegatives, commandLineNegatives,
            passwordOptionNegatives,
            [
                "tool --password qwrtzpsdf x", "[\"tool\", \"--password\", \"Ab12cdef\"]",
                "tool --password 'Gr33n!Tree' \\", "tool --password --port=5432 --host=db1",
            ],
        ].flatMap { $0 }.filter { text in
            ["--password", "--user", "--proxy-user"].contains(where: text.contains)
        })
    func anEmDashIsReadLikeTwoHyphens(text: String) {
        let replaced = text.replacing("--", with: "—")
        #expect(values(replaced) == values(text))
        #expect(values(Self.filler + replaced) == values(Self.filler + text))
        #expect(
            values(Self.filler + replaced + "\n" + Self.filler)
                == values(Self.filler + text + "\n" + Self.filler))
    }

    /// Among them values so short that only the option in front gives them away.
    @Test(arguments: [
        Form("mysql —password=", "Ab1" + "!xy"),
        Form("mysql -u root —password='", "Ab1" + "!xy", "' app"),
        Form("curl —user admin:", Fake.short, " url"),
        Form("curl —user=\"admin:", Fake.short, "\" url"),
        Form("curl —proxy-user admin:", Fake.short, " url"),
        Form("tool —password ", Fake.mixed, " x"),
        Form("tool —password \"", Fake.phrase, "\" x"),
        Form("(—password '", Fake.phrase, "')"),
    ])
    fileprivate func findsTheValueBehindAnEmDash(form: Form) {
        #expect(values(form.text) == [form.value])
        #expect(values(Self.filler + form.text) == [form.value])
    }

    /// The dash of a sentence, one within a word, and the shorter en dash.
    @Test(arguments: [
        "tool — password \"\(Fake.phrase)\"", "word—password \"\(Fake.phrase)\"",
        "Menü—password \"\(Fake.phrase)\"", "x_—password \"\(Fake.phrase)\"",
        "-—password \"\(Fake.phrase)\"", "7—password \"\(Fake.phrase)\"",
        "tool –password \"\(Fake.phrase)\"", "mysql –password=\(Fake.short)",
        "curl — user admin:\(Fake.short) url", "curl –user admin:\(Fake.short) url",
        "tool —password —username admin", "tool —password —winter7river x",
        "tool —password \\\n  —winter7river",
    ])
    func anotherDashIsNoOption(text: String) {
        #expect(values(text) == [])
    }

    /// Only behind `—password` is a `—` in front of a small letter the next option.
    @Test(arguments: [
        ("", "—winter7river", " x"), ("\"", "—winter7river", "\" x"),
        ("\"", "—winter7 river stone", "\" x"), ("'", "—winter7 river stone", "' x"),
        ("\\\n  ", "—winter7river", ""),
    ])
    func aValueWithAnEmDashInFrontCountsBehindTwoHyphens(
        before: String, value: String, after: String
    ) {
        let text = "tool --password " + before + value + after

        #expect(values(text) == [value])
        #expect(values(Self.filler + text) == [value])
    }

    @Test func aProxyPlaceholderDoesNotHideTheUserPassword() {
        #expect(values("curl -U proxy:<password> -u admin:\(Fake.short) url") == [Fake.short])
    }

    @Test(arguments: commandLineNegatives)
    func ignoresCommandLinesWithoutAPassword(text: String) {
        #expect(values(text) == [])
        #expect(SnippetAnonymizer().anonymize(text) == text)
    }

    @Test(arguments: [passwordOptionNegatives, sqlNegatives].flatMap { $0 })
    func ignoresOptionsAndStatementsWithoutAPassword(text: String) {
        #expect(values(text) == [])
    }

    @Test(arguments: keyNegatives)
    func ignoresCodeProseAndPlaceholdersBehindAKey(text: String) {
        #expect(values(text) == [])
    }

    @Test(arguments: [templateNegatives, concatenationNegatives].flatMap { $0 })
    func ignoresTemplatesAndConcatenation(text: String) {
        #expect(values(text) == [])
    }

    @Test(arguments: [nameChainNegatives, variablePathNegatives].flatMap { $0 })
    func ignoresNameChainsAndVariablePaths(text: String) {
        #expect(values(text) == [])
        #expect(SnippetAnonymizer().anonymize(text) == text)
    }

    @Test(arguments: expansionNegatives)
    func ignoresExpandedVariablesAndCodeThatLooksGlued(text: String) {
        #expect(values(text) == [])
        #expect(SnippetAnonymizer().anonymize(text) == text)
    }

    @Test(arguments: quotedSemicolonNegatives)
    func ignoresSemicolonsInQuotedCodeAndMarkup(text: String) {
        #expect(values(text) == [])
    }

    @Test(arguments: lookalikeNegatives)
    func ignoresWhatStillReadsLikeAPlaceholderOrCode(text: String) {
        #expect(values(text) == [])
    }

    /// Further back than the quotes are counted, a quote may as well close a string.
    @Test func ignoresCodeBetweenTwoStringsFarDownALongLine() {
        let filler = "s=\"" + String(repeating: "a", count: 2_000) + "\";"

        #expect(values(filler + "f(\"password=\"+userPwd)+\"&a=1\"") == [])
    }

    @Test func endsTheValueAtAQuoteWhenNoLetterOrDigitFollowsPunctuation() {
        #expect(values("mysql -p'Abcd1234'.") == ["Abcd1234"])
        #expect(values("mysql -p\"abcdefgh\"/ app") == ["abcdefgh"])
        #expect(values("mysql -p'Abcd1234'= app") == ["Abcd1234"])
    }

    @Test(arguments: knownLimits)
    func missesTheDocumentedLimits(text: String) {
        #expect(values(text) == [])
    }

    @Test(arguments: besideKnownLimits)
    func reportsWhatStandsBesideTheDocumentedLimits(text: String) {
        #expect(values(text).count == 1)
    }

    @Test func missesAnUnopenedParenthesisFarDownALongLine() {
        let filler = String(repeating: "a", count: 1_100)

        #expect(values(filler + " password: \"Sommer2024)\"") == [])
    }

    @Test(arguments: positionPlaceholders)
    func ignoresPlaceholdersAndMasksInUnambiguousPositions(placeholder: String) {
        for position in positions {
            let text = position.prefix + placeholder + position.suffix

            #expect(values(text) == [], "\(text)")
        }
    }

    @Test func aWordThatIsNotJudgedASecretDoesNotHideTheNextAssignment() {
        let text = "PASSWORD=" + Fake.mixed + "1'('token=" + Fake.mixed + "2"

        #expect(values(text) == [Fake.mixed + "1", Fake.mixed + "2"])
    }

    @Test func anInnerAssignmentDoesNotHideTheStartOfTheValue() {
        let value = Fake.mixed + "&token=" + Fake.mixed + "1"

        #expect(values("password=" + value + "'y'") == [value + "'y'"])
    }

    @Test func aValueGluedToATokenIsStillFound() {
        let token = "gh" + "p_" + String(repeating: "aB3dE5fG7hJ9", count: 3)
        let text = "PASSWORD=" + Fake.mixed + "1'" + token + "'"

        #expect(values(text) == [Fake.mixed + "1", token])
    }

    @Test(arguments: [
        "[[ $password==\"$EXPECTED\" ]]",
        "password==\"Password\"",
        "password==\"<VALUE>\"",
        "if token==\"Abc123\":",
        "password==='changeme'",
        "\"password==$PASSWORD\"",
        "token=0;exit",
        "secret=1;x",
        "token=1'x'",
        "mysql -p\"$PASS\"$SUFFIX app",
        "mysql -p\"$A\"\"$B\" app",
        "mysql -p\"$A\"-\"$B\"",
        "sshpass -p \"$PASS\"$SUFFIX ssh h",
        "curl -u a:\"$A\"\"$B\" url",
        "tool --password \"$PASS\"$SUFFIX",
    ])
    func ignoresComparisonsShortAssignmentsAndComposedVariables(text: String) {
        #expect(values(text) == [])
        #expect(SnippetAnonymizer().anonymize(text) == text)
    }

    @Test func aTokenKeepsItsOwnKindInsideAURL() {
        let token = "gh" + "p_" + String(repeating: "aB3dE5fG7hJ9", count: 3)
        let text = "https://user:\(token)@github.com/o/r"

        #expect(detector.detect(in: text).map(\.kind) == [.githubToken])
        #expect(values(text) == [token])
    }

    @Test func theRestOfAPasswordAroundATokenIsMatchedToo() {
        let token = "gh" + "p_" + String(repeating: "aB3dE5fG7hJ9", count: 3)
        let rest = "!" + Fake.short

        #expect(values("sshpass -p \(token)\(rest) ssh host") == [token, rest])
    }

    @Test func aValueTheUserAllowedStaysAllowed() {
        let allowing = SecretDetector(allowedHashes: [ContentHashing.exactHash(Fake.mixed)])

        #expect(allowing.detect(in: "mysql -p\(Fake.mixed) app").isEmpty)
        #expect(allowing.detect(in: "https://u:\(Fake.mixed)@h").isEmpty)
    }

    /// Further back than the quotes are counted, their parity says nothing.
    @Test func aPasswordFarDownALongLineIsStillFound() {
        let filler = "'" + String(repeating: "a", count: 2_000) + "' "
        let value = "+" + Fake.short

        #expect(values(filler + "sshpass -p '\(value)' ssh host") == [value])
        for padding in 0..<8 {
            let text = String(repeating: " ", count: padding) + filler
            let line = String(repeating: "sshpass -p '\(value)' ", count: 200)

            #expect(values(text + line).count == 200)
        }
    }

    @Test func formsAreFoundWithoutEntropyTokens() {
        #expect(detector.containsSecret(in: "mysql -p\(Fake.short)", includingEntropyTokens: false))
    }

    /// Compares the text with one twice its size, so the check does not depend on how fast the
    /// machine is.
    @Test(arguments: largeInputs)
    fileprivate func timeGrowsLinearlyWithTheInput(input: LargeInput) {
        WorkMeter.expectLinearGrowth(
            from: input.text(times: 1), to: input.text(times: 2),
            atMost: WorkCount(
                regions: 1_700_000_000, regexCharacters: 13_000_000, regexBacktracking: 250_000,
                allocatedBytes: 1_600_000_000)
        ) {
            _ = detector.detect(in: $0)
        }
    }

    /// The margin in front of the words grows as well.
    @Test(arguments: [" ", ",", "\""])
    func timeGrowsLinearlyWithTheMargin(margin: String) {
        func text(_ count: Int) -> String {
            String(repeating: margin, count: count * 18)
                + String(repeating: String(repeating: "a", count: 17) + " ", count: count)
        }
        WorkMeter.expectLinearGrowth(
            from: text(12_000), to: text(24_000),
            atMost: WorkCount(
                regions: 26_000_000, regexCharacters: 1_000, regexBacktracking: 100,
                allocatedBytes: 100_000)
        ) {
            _ = detector.detect(in: $0)
        }
    }

    @Test(arguments: positiveForms)
    fileprivate func anonymisingLeavesNoPartOfTheValue(form: Form) {
        let anonymizer = SnippetAnonymizer()
        let once = anonymizer.anonymize(form.text)

        for fragment in [Fake.short, Fake.mixed, "Hj4Dfg", form.value] {
            #expect(!once.contains(fragment), "\(once)")
        }
        #expect(anonymizer.anonymize(once) == once)
        #expect(detector.detect(in: once).isEmpty, "\(once)")
    }

    @Test(arguments: [
        (
            "postgres://admin:\(Fake.short)@db.local/app",
            "postgres://admin:<VALUE>@db.local/app"
        ),
        ("curl -u admin:\(Fake.short) url", "curl -u admin:<VALUE> url"),
        ("curl -u \"admin:\(Fake.phrase)\" url", "curl -u \"admin:<VALUE>\" url"),
        ("mysql -u root -p\(Fake.short) app", "mysql -u root -p<VALUE> app"),
        ("sshpass -p '\(Fake.phrase)' ssh host", "sshpass -p '<VALUE>' ssh host"),
        ("tool --password \(Fake.mixed) run", "tool --password <VALUE> run"),
        ("IDENTIFIED BY '\(Fake.short)''s';", "IDENTIFIED BY '<VALUE>';"),
        ("password: \"\(Fake.phrase)\"", "password: \"<VALUE>\""),
        ("x=$(mysql -pabc'def')", "x=$(mysql -p<VALUE>)"),
        ("x=$(curl -u a:abc'def')", "x=$(curl -u a:<VALUE>)"),
        ("x=$(mysql -p\(longValue))", "x=$(mysql -p<VALUE>)"),
        ("ALTER USER a IDENTIFIED BY \(Fake.short);", "ALTER USER a IDENTIFIED BY <VALUE>;"),
    ])
    func anonymisingKeepsTheSurroundingCommand(input: String, expected: String) {
        #expect(SnippetAnonymizer().anonymize(input) == expected)
    }

    @Test(arguments: [urlNegatives, commandNegatives].flatMap { $0 })
    func anonymisingLeavesURLsAndCommandsWithoutAPasswordAlone(text: String) {
        #expect(SnippetAnonymizer().anonymize(text) == text)
    }
}

/// A word at which `SecretDirectives` starts to read, with a text for it that holds a password in
/// the place of `%`, and texts that only look like it.
private struct StartWord: CustomTestStringConvertible, Sendable {
    let word: String
    let template: String
    let value: String
    let harmless: [String]

    init(_ word: String, _ template: String, _ value: String, harmless: [String]) {
        self.word = word
        self.template = template
        self.value = value
        self.harmless = harmless
    }

    var testDescription: String { template }

    /// Values that nothing but their place gives away.
    static let plain = "Copper-Lantern" + "4821"
    static let joined = "Copper_Lantern" + "4821"
    static let short = "vT7qLm2X" + "bR9wKd"
    static let hex = "9acf34ff1e738bcd" + "6d5daf102a8cfcb8"
    static let pair = Data(("\0anna\0Tiger" + "!42").utf8).base64EncodedString()

    static let all: [StartWord] = network + commands + files + snmp

    private static let network: [StartWord] = [
        StartWord(
            "crypto isakmp key ", "crypto isakmp key % address 192.0.2.7", plain,
            harmless: [
                "crypto isakmp key <removed> address 192.0.2.7",
                "crypto isakmp key ****** address 192.0.2.7",
                "crypto isakmp key $PSK address 192.0.2.7",
            ]),
        StartWord(
            "pre-shared-key", "pre-shared-key local %", plain,
            harmless: ["pre-shared-key local [REDACTED]", "authentication pre-shared-key"]),
        StartWord(
            "wpa-psk ascii ", "wpa-psk ascii 0 %", plain,
            harmless: ["wpa-psk ascii 0 REDACTED_1a2b3c"]),
        StartWord(
            "-l2tppsk ", "Add-VpnConnection -Name Office -L2tpPsk % -Force", plain,
            harmless: [
                "Add-VpnConnection -Name Office -L2tpPsk <removed> -Force",
                "Add-VpnConnection -Name Office -L2tpPsk $psk -Force",
            ]),
        StartWord(
            "option key ", "option key '%'", plain,
            harmless: ["option key '********'", "option key '1'"]),
        StartWord(
            "message-digest-key ", "ip ospf message-digest-key 1 md5 %", plain,
            harmless: [
                "ip ospf message-digest-key 1 md5 <removed>",
                "ip ospf message-digest-key 1 md5 ********",
            ]),
        StartWord(
            "tacacs-server ", "tacacs-server host 192.0.2.7 key %", plain,
            harmless: [
                "tacacs-server host 192.0.2.7 key <removed>",
                "tacacs-server host 192.0.2.7 timeout 5",
            ]),
        StartWord(
            "radius-server ", "radius-server host 192.0.2.7 key 7 %", plain,
            harmless: [
                "radius-server host 192.0.2.7 key 7 <removed>",
                "radius-server host 192.0.2.7 timeout 5",
            ]),
        StartWord(
            "pre-shared-key address ", "pre-shared-key address 192.0.2.7 key %", plain,
            harmless: ["pre-shared-key address 192.0.2.7 key <removed>"]),
        StartWord(
            "uci set wireless.", "uci set wireless.radio0.key='%'", plain,
            harmless: [
                "uci set wireless.radio0.key='$KEY'", "uci set wireless.radio0.key='********'",
                "uci set wireless.radio0.ssid='Garden-Office2024'",
            ]),
        StartWord(
            ": psk ", "anna : PSK \"%\"", plain,
            harmless: ["anna : PSK \"<your-psk>\""]),
        StartWord(
            ": eap ", "anna : EAP \"%\"", plain,
            harmless: ["anna : EAP \"<password>\"", "anna : EAP \"********\""]),
        StartWord(
            ": xauth ", "anna : XAUTH \"%\"", plain,
            harmless: ["anna : XAUTH \"[REDACTED]\""]),
        StartWord(
            ": ntlm ", "anna : NTLM \"%\"", plain,
            harmless: ["anna : NTLM \"********\""]),
        StartWord(
            "rocommunity ", "rocommunity % 192.0.2.0/24", plain,
            harmless: [
                "rocommunity public", "rocommunity <removed> 192.0.2.0/24", "rocommunity directive",
            ]),
        StartWord(
            "rwcommunity ", "rwcommunity % 192.0.2.0/24", plain,
            harmless: ["rwcommunity private", "rwcommunity ******** 192.0.2.0/24"]),
        StartWord(
            "snmp-server user ", "snmp-server user anna admins v3 auth sha % priv aes 128 x", plain,
            harmless: [
                "snmp-server user anna admins v3 auth sha <removed> priv aes 128 <removed>",
                "snmp-server user anna admins v3 auth sha ******** priv aes 128 ********",
                "snmp-server user anna Admins-Office2024 v3",
            ]),
        StartWord(
            "createuser ", "createUser anna SHA \"%\" AES x", plain,
            harmless: [
                "createUser anna SHA <removed> AES <removed>",
                "createUser anna SHA \"********\" AES", "createuser --pwprompt anna",
            ]),
        StartWord(
            "key content", "    Key Content            : %", plain,
            harmless: [
                "    Key Content            : ********", "    Key Content            : <removed>",
                "    Key Content            : Absent", "The key content is missing",
            ]),
        StartWord(
            "schlüsselinhalt", "    Schlüsselinhalt            : %", plain,
            harmless: [
                "    Schlüsselinhalt            : ********",
                "    Schlüsselinhalt            : [REDACTED]", "Der Schlüsselinhalt fehlt",
            ]),
        StartWord(
            "wifi:", "WIFI:T:WPA;S:Garden;P:%;;", plain,
            harmless: [
                "WIFI:T:WPA;S:Garden;P:<password>;;", "WIFI:T:WPA;S:Garden;P:********;;",
                "WIFI:T:nopass;S:Garden-Office2024;;",
            ]),
        StartWord(
            "trojan://", "trojan://%@vpn.example.ch:443", short,
            harmless: ["trojan://<password>@vpn.example.ch:443", "trojan://vpn.example.ch:443"]),
        StartWord(
            "hysteria2://", "hysteria2://%@vpn.example.ch:443", short,
            harmless: ["hysteria2://[REDACTED]@vpn.example.ch:443"]),
        StartWord(
            "hy2://", "hy2://%@vpn.example.ch:443", short,
            harmless: ["hy2://<password>@vpn.example.ch:443"]),
    ]

    private static let commands: [StartWord] = [
        StartWord(
            "rabbitmqctl add_user ", "rabbitmqctl add_user anna %", plain,
            harmless: [
                "rabbitmqctl add_user anna $PASSWORD", "rabbitmqctl add_user anna <password>",
            ]),
        StartWord(
            "rabbitmqctl change_password ", "rabbitmqctl change_password anna %", plain,
            harmless: ["rabbitmqctl change_password anna '<new-password>'"]),
        StartWord(
            "net user ", "net user anna % /add", plain,
            harmless: [
                "net user anna /delete", "net user anna * /add", "net user anna <password> /add",
            ]),
        StartWord(
            "wpa_passphrase ", "wpa_passphrase Garden %", plain,
            harmless: ["wpa_passphrase Garden $PSK", "wpa_passphrase Garden <passphrase>"]),
        StartWord(
            "rasdial ", "rasdial Office anna %", plain,
            harmless: [
                "rasdial Office anna *", "rasdial Office anna <password>",
                "rasdial Office /disconnect",
            ]),
        StartWord(
            "-setairportnetwork ", "networksetup -setairportnetwork en0 Garden %", plain,
            harmless: [
                "networksetup -setairportnetwork en0 Garden $PASSWORD",
                "networksetup -setairportnetwork en0 Garden <password>",
            ]),
        StartWord(
            "htpasswd -nb ", "htpasswd -nb anna %", joined,
            harmless: ["htpasswd -nb anna <password>", "htpasswd -nb anna $PASSWORD"]),
        StartWord(
            "htpasswd -b ", "htpasswd -b users.txt anna %", joined,
            harmless: ["htpasswd -b users.txt anna <password>"]),
        StartWord(
            "htpasswd -bc ", "htpasswd -bc users.txt anna %", joined,
            harmless: ["htpasswd -bc users.txt anna ********"]),
        StartWord(
            "htpasswd -cb ", "htpasswd -cb users.txt anna %", joined,
            harmless: ["htpasswd -cb users.txt anna $PASSWORD"]),
        StartWord(
            "mosquitto_passwd -b ", "mosquitto_passwd -b users.txt anna %", joined,
            harmless: [
                "mosquitto_passwd -b users.txt anna <password>",
                "mosquitto_passwd -b users.txt anna $PASSWORD",
            ]),
        StartWord(
            "--passphrase ", "gpg --batch --passphrase % -d a.gpg", joined,
            harmless: [
                "gpg --batch --passphrase <passphrase> -d a.gpg",
                "gpg --passphrase-file pass-2024.txt -d a.gpg",
            ]),
        StartWord(
            "-storepass ", "keytool -list -keystore a.jks -storepass %", plain,
            harmless: ["keytool -list -keystore a.jks -storepass <password>"]),
        StartWord(
            "-keypass ", "keytool -genkey -alias a -keypass %", plain,
            harmless: ["keytool -genkey -alias a -keypass $KEY_PASSWORD"]),
        StartWord(
            "zip ", "zip -r -P % files.zip files", plain,
            harmless: [
                "zip -r files-2024.zip files", "unzip -P $ZIP_PASSWORD a.zip",
                "zip -r -P <password> files.zip files",
            ]),
        StartWord(
            "7z ", "7z x -p% files.7z", plain,
            harmless: ["7z x -p files2.7z", "7z x -p<password> files.7z"]),
        StartWord(
            "openssl enc ", "openssl enc -aes-256-cbc -k % -in a -out b", plain,
            harmless: [
                "openssl enc -d -aes-256-cbc -in a.enc -out a.txt",
                "openssl enc -aes-256-cbc -k $PASSWORD -in a -out b",
            ]),
        StartWord(
            "openssl enc ", "openssl enc -aes-128-cbc -K % -iv 0 -in a -out b", hex,
            harmless: [
                "openssl enc -aes-128-cbc -K $KEY -iv 0 -in a -out b",
                "openssl enc -aes-128-cbc -K <key> -iv 0 -in a -out b",
            ]),
        StartWord(
            "mosquitto_pub ", "mosquitto_pub -h mqtt.example.ch -u anna -P % -t a -m b", plain,
            harmless: [
                "mosquitto_pub -h mqtt.example.ch -u anna -P $PASSWORD -t a -m b",
                "mosquitto_pub -h mqtt.example.ch -p 8883 -t office/Sensor-2024 -m b",
            ]),
        StartWord(
            "mosquitto_sub ", "mosquitto_sub -h mqtt.example.ch -u anna -P % -t a", plain,
            harmless: ["mosquitto_sub -h mqtt.example.ch -u anna -P <password> -t a"]),
    ]

    private static let files: [StartWord] = [
        StartWord(
            "{plain}", "anna:{PLAIN}%:1000:1000::/home/anna", plain,
            harmless: [
                "anna:{PLAIN}<password>:1000:1000::/home/anna",
                "anna:{PLAIN}********:1000:1000::/home/anna",
                "The scheme is {PLAIN} or {SHA512-CRYPT}",
            ]),
        StartWord(
            "{cleartext}", "anna:{CLEARTEXT}%:1000:1000::/home/anna", plain,
            harmless: [
                "anna:{CLEARTEXT}[REDACTED]:1000:1000::/home/anna",
                "anna:{CLEARTEXT}REDACTED_1a2b3c:1000:1000::/home/anna",
            ]),
        StartWord(
            "auth plain ", "AUTH PLAIN %", pair,
            harmless: [
                "AUTH PLAIN LOGIN CRAM-MD5", "AUTH PLAIN <removed>", "AUTH PLAIN ****************",
            ]),
        StartWord(
            "user=", "user=anna:%", plain,
            harmless: ["user=anna:admin", "user=anna:<password>", "user=anna:********"]),
        StartWord(
            "user = ", "user = anna:%", plain,
            harmless: ["user = anna:$PASSWORD", "user = anna:[REDACTED]"]),
        StartWord(
            "auth=", "auth=anna:%", plain,
            harmless: ["auth=anna:<password>", "auth=basic:enabled"]),
        StartWord(
            "credentials=", "credentials=anna:%", "Lantern_Copper" + "821",
            harmless: ["credentials=anna:<password>"]),
        StartWord(
            "creds=", "creds=anna:%", plain,
            harmless: ["creds=anna:********"]),
        StartWord(
            "login=", "login=anna:%", plain,
            harmless: ["login=anna:<password>", "login=anna:$PASSWORD"]),
        StartWord(
            "</td>", "<tr><td>Passwort</td><td>%</td></tr>", plain,
            harmless: [
                "<tr><td>Passwort</td><td>[REDACTED]</td></tr>",
                "<tr><td>Passwort</td><td>required</td></tr>",
            ]),
        StartWord(
            "</th>", "<tr><th>Host</th><th>Password</th></tr><tr><td>nas</td><td>%</td></tr>",
            plain,
            harmless: [
                "<tr><th>Host</th><th>Password</th></tr><tr><td>nas</td><td>********</td></tr>",
                "<tr><th>Host</th><th>Password</th></tr><tr><td>nas</td><td>unknown</td></tr>",
            ]),
        StartWord(
            "</dt>", "<dl><dt>Password</dt><dd>%</dd></dl>", plain,
            harmless: [
                "<dl><dt>Password</dt><dd>&lt;removed&gt;</dd></dl>",
                "<dl><dt>Password</dt><dd>a string</dd></dl>",
            ]),
    ]

    /// Each command takes the community and the two passwords of version 3.
    private static let snmp: [StartWord] = [
        "snmpwalk ", "snmpget ", "snmpset ", "snmpbulkwalk ", "snmpbulkget ", "snmpgetnext ",
    ].flatMap { command in
        ["-c", "-A", "-X"].map { option in
            StartWord(
                command, "\(command)-v3 -u anna \(option) % 192.0.2.7", plain,
                harmless: [
                    "\(command)-v3 -u anna \(option) $SECRET 192.0.2.7",
                    "\(command)-v3 -u anna \(option) <removed> 192.0.2.7",
                    "\(command)-v2c -C p1 192.0.2.7 Office-2024",
                ])
        }
    }
}

/// Passwords whose place a command, a configuration or the form of a line fixes.
@Suite struct SecretDetectorDirectiveTests {
    private let detector = SecretDetector()

    private func values(_ text: String) -> [String] {
        detector.detect(in: text).map { String(text[$0.range]) }
    }

    private static let words = "Copper!Lantern" + "4821"
    private static let random = "vT7qL!m2" + "XbR9w#Kd"
    private static let key = "hR8tK2vQ9m" + "Xz4LpW7bNc"
    private static let plain = "Copper-Lantern" + "4821"

    private func expectFound(_ template: String, _ value: String) {
        let text = template.replacingOccurrences(of: "%", with: value)
        for text in [text, text + "\n"] { #expect(values(text) == [value], "\(text)") }
    }

    @Test(arguments: StartWord.all)
    fileprivate func findsThePasswordBehindAStartWord(example: StartWord) {
        #expect(example.template.lowercased().contains(example.word))
        expectFound(example.template, example.value)
    }

    @Test(arguments: StartWord.all)
    fileprivate func aStartWordAloneMakesNoSecret(example: StartWord) {
        #expect(!example.harmless.isEmpty)
        for text in example.harmless.flatMap({ [$0, $0 + "\n"] }) {
            #expect(values(text) == [], "\(text)")
        }
    }

    /// A start word without an example could hold a typo or count the words of the line wrongly.
    @Test func everyStartWordHasExamples() {
        let words = SecretDirectives.anchors.map(\.0)

        #expect(Set(words) == Set(StartWord.all.map(\.word)))
        #expect(words.count == StartWord.all.count)
    }

    @Test func findsBothPasswordsOfAnSNMPUser() {
        let line =
            "snmp-server user anna admins v3 auth sha \(Self.plain) priv aes 128 \(Self.random)"

        #expect(values(line) == [Self.plain, Self.random])
    }

    /// Forms without a start word of their own in `SecretDirectives`.
    private static let lines: [(template: String, value: String)] = [
        ("SERVICE_X=%", key), ("anna l2tpd \"%\" *", random),
        ("\"anna@isp.example\" * \"%\"", random), ("[smtp.example.ch]:587 anna:%", random),
        ("smtp.example.ch anna:%", random), ("a1 LOGIN anna %", random),
        ("anna@example.ch:%", random), ("anna@example.ch / %", random),
        ("anna@example.ch | %", random), ("Wi-Fi: Garden / %", random),
        ("WLAN: Garden / %", random), ("SSID: Garden | %", random), ("Creds: admin %", random),
        ("Credentials: admin %", random), ("Login: admin %", random), ("Logins: admin %", random),
        ("Zugang: admin %", random), ("Zugangsdaten: admin %", random),
        ("Logindaten: admin %", random), ("PSK     = %", "Copper.Lantern" + "4821"),
        ("echo % | openconnect vpn.example.ch", random),
        ("echo % | cryptsetup open /dev/sdb1 data", random),
    ]

    @Test(arguments: lines)
    func findsThePasswordTheFormOfALineGives(template: String, value: String) {
        expectFound(template, value)
    }

    @Test(arguments: [
        "remotepass", "localpass", "smtppass", "imappass", "mailpass", "vpnpass", "ftppass",
        "wifipass", "sharedsecret",
    ])
    func readsAJoinedNameOfAPassword(name: String) {
        for name in [name, name.uppercased()] {
            for template in ["\(name) = %", "export \(name)=%"] {
                expectFound(template, Self.words)
                for value in ["<password>", "********", "$SECRET", "REDACTED_1a2b3c", ""] {
                    let text = template.replacingOccurrences(of: "%", with: value)
                    #expect(values(text) == [], "\(text)")
                }
            }
        }
    }

    /// 32 random bytes in Base64 may start with `/` and are no path.
    @Test func findsAnEncodedKeyThatStartsLikeAPath() {
        let value = "/Dv4zYoFt/8Lw2Rk" + "Xb7NcQ9m/z5HsJ1gVa3" + "PeUy6KdU="

        #expect(value.count == 44)
        expectFound("The WireGuard key is %", value)
        expectFound("$ wg genkey\n%", value)
    }

    private static let harmless: [String] = [
        // A placeholder, a mask or a name in the place of the password.
        "anna l2tpd \"********\" *", "anna l2tpd \"<secret>\" *",
        "\"anna@isp.example\" * \"<password>\"", "[smtp.example.ch]:587 anna:<password>",
        "smtp.example.ch anna:********", "a1 LOGIN anna ****", "a1 LOGIN anna <password>",
        "anna@example.ch:<password>", "anna@example.ch / +41 44 000 00 00",
        "anna@example.ch / Accounting2024", "anna@example.ch | [REDACTED]",
        "Wi-Fi: Garden / Office", "Wi-Fi: Garden / ********", "SSID: Garden | <password>",
        "Creds: admin [REDACTED]", "Zugangsdaten: admin <passwort>", "Login: admin ********",
        "PSK     = ********", "PSK     = <removed>", "PSK     = $PSK",
        "mysql -u anna -p'process.env.DB_PASSWORD' shop",
        "mysql -u anna -p'import.meta.env.DB_PASSWORD' shop",
        "git@github.com:team/project-2024", "echo $PW | openconnect vpn.example.ch",
        "echo <password> | openconnect vpn.example.ch", "echo $PW | cryptsetup open /dev/sdb1 data",
        "echo <passphrase> | cryptsetup open /dev/sdb1 data",
        // Names, addresses and paths.
        "SERVICE_X=mail-writer-2024", "SERVICE_X=REDACTED_1a2b3c", "SERVICE_X=<value>",
        "/usr/local/share/doc/packages/Mailer2024/a=", "The WireGuard key is /etc/wireguard/key=",
        "The WireGuard key is <key>",
    ]

    @Test(arguments: harmless)
    func whatLooksAlikeHoldsNoSecret(text: String) {
        for text in [text, text + "\n"] { #expect(values(text) == [], "\(text)") }
    }

    private static let repeated: [String] = [
        "crypto isakmp key ", "radius-server host key ", "uci set wireless.a", "WIFI:S:a;",
        "zip -P ",
        "7z -p", "snmpwalk -A ", "snmp-server user auth sha ", "trojan://a", "user=a:",
        "<th>Password</th>", "<tr><th>Token</th></tr>", "<td>Password</td>", "auth plain ",
        "key content : ", "[a.example.ch]:25 a:b\n",
    ]

    @Test(arguments: repeated)
    func scanStaysLinear(unit: String) {
        func text(_ halves: Int) -> String {
            String(repeating: unit, count: halves * 80_000 / unit.utf8.count)
        }
        WorkMeter.expectLinearGrowth(
            from: text(1), to: text(2),
            atMost: WorkCount(
                regions: 200_000_000, regexCharacters: 1_000, regexBacktracking: 100,
                allocatedBytes: 48_000_000)
        ) { _ = detector.detect(in: $0) }
    }
}
