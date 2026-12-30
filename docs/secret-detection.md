# Secret detection: known limits

ClipKnot recognises secrets by known token formats, by a key or command that names them, and by
randomness. It reads text only, without knowing which shell or program will run it. The forms below
are deliberately not reported, because reporting them would also flag help texts, paths or ordinary
prose. The rules live in [`Sources/ClipKnotCore/Secrets`](../Sources/ClipKnotCore/Secrets).

## Files of private keys

Besides PEM (`-----BEGIN … PRIVATE KEY-----`), two formats of private keys are recognised, encrypted
or not, with any line break, in a string, indented or quoted in a mail:

- key files of PuTTY, from `PuTTY-User-Key-File-` up to and including `Private-MAC` (`Private-Hash`
  in the oldest version). When that line is missing, the secret ends with the last private line.
- the SSH2 format of commercial SSH servers and `puttygen`, from
  `---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----` to its end, also without `ENCRYPTED`. When the end is
  missing, the secret ends with the last line of Base64.

When the end is missing in either format, a last line of 4, 8 or 12 characters without `=` is not
reported with the rest, because it cannot be told from a word below the key.

Public SSH2 keys and certificates are left alone, and so is a PuTTY file whose private lines are
missing or blacked out. Other formats without a PEM frame are not covered. When the end line of a
PEM key is missing, its first line is reported, and the Base64 below only as far as it is recognised
as a random value of its own.

## Values behind a key

Behind a key such as `password:`, a value that reads like code, a label or markup is left alone.
Known token formats are still recognised in it.

| Not reported | Example | Recognised instead |
| --- | --- | --- |
| Without quotes, a name starting in lower case or with `_`, `$` or `@` that reads as an element or optional member, with no digits outside indexes of one or two digits | `geheim[12]`, `geheim[Welt]`, `geheim?.Welt` | in quotes |
| A passphrase in quotes made of plain words, also with a number as a word of its own | `"correct horse battery staple"`, `"Sommer 2024 Berlin"` | with a word that mixes letters and digits: `"Sommer2024 in Berlin"` |
| A value that opens a markup tag which is closed within 512 characters on the same line | `<a>Geheim2024</a>` | not in quotes either |
| Parentheses that look like a call: no `)` runs straight into a letter or digit, or the value starts with `(` or holds `()`, `((`, `func(` or `.name(` | `"Sommer(2024)"`, `"(Sommer2024)"` | `Ab3(x)Yz9kq` |
| A `)` without a `(`, unless the value is in quotes: it reads as the end of a call | `Sommer2024)` | `"Sommer2024)"` |
| The same in quotes, when the value starts about 1,000 bytes or more into its line | `"Sommer2024)"` at the end of a long line | nearer to the start of the line |
| A template marker such as `{name}` or `%s`, also with `&` and more text behind it | `{summer2024}`, `%s&geheim123` | `{Summer2024}`, `%s&Rest9abc`, `%s\|geheim123` |
| A placeholder in brackets such as `<x>`, `${VAR}`, `$(cmd)` or `{{x}}`, also with `&` or `\|` and more text behind it | `<x>&geheim123`, `${VAR}\|geheim` | `<x>\|Rest9abc` |
| Any text behind such a placeholder and `&` in a query, and the name of an encoding behind `\|` | `?password=<pw>&Rest9abc`, `${PW}\|base64Decode` | `password: <pw>&Rest9abc` |
| `your_` and more, also a technical term such as `S3` or `OAuth2` with capitalised words behind it | `your_api_key`, `your_S3SecretKey` | one other word that mixes upper case, lower case and digits: `your_Abc123X` |
| Without quotes, a name starting with `password`, `passwords`, `changeme`, `example`, `nullable`, `null` or `none` that goes on with a capital letter, or with `_` or `.` and a letter | `passwordSommer2024`, `passwordHash2!` | `"passwordSommer2024"`, `passwordSommer2024!`, `{password: passwordSommer2024!}` |

Behind a placeholder and `&` or `|`, "more text" is anything but one word that mixes upper case,
lower case and digits. Such a word is the rest of a password, except in a query.

## Sentences, tables and short values

What people write to each other counts as well: `Passwort ist …`, `pw …`, `Login: anna / …`,
`… is the new root password`, and the cells below a header such as `Passwort` or `API key` in
Markdown, CSV and aligned columns. The sentence only announces a value; the word itself still has
to look like a password or key.

- A password of 4 characters or more counts behind a clear label (`Passwort: `, `pw: `,
  `Kennwort = `, `Das Passwort ist `) when it holds a digit or a symbol, but only in texts below
  2,000 bytes. `Passwort: falsch` or `password: string` stay plain text.
- `PIN`, `PUK` and `TAN` with 4 to 8 digits count, `code` only behind a word such as
  `verification` or `Sicherheits-`. Years and `pin: 13` do not.

| Not reported | Example | Why |
| --- | --- | --- |
| A short value or PIN in a call or in markup, as for longer values; brackets around label and value, as in `Karte (PIN: 4821)`, do not matter | `login(pin: 4821)`, `<b>Ab12</b>` | reads as code |
| A short value glued to its name, unless it stands alone on its line and is less simple, such as `pass=garten42` | `pass=hund77` | code writes arguments that way |
| A value no word announces; a password named before in the same short text is enough, and so is a value [alone on its line](#values-alone-on-their-line) that only a generator writes | `try Ab3xyz9q instead` | nothing says that it is a credential |
| A short password behind `login` | `login: River61!` | it may be the name of the user |
| A password of plain letters that could be a word or a name in code | `Passwort: Sommerregen` | reads like prose; letters no language spells count from 8 on |
| A password without quotes that reads as code, as it holds brackets or words joined by a `.`, when `,`, `;` or `)` follows it | `password: Hallo.Welt!, please keep it`, `password: Geheim[Welt7], …` | at the end of the line, in quotes, or with a number of two to four digits at its end and no mark but the `.`: `password: tiger.Regen12, …` |
| A password that names a credential itself, in several words or with a single digit, when `,`, `;` or `)` follows it or the text uses it again | `password: refreshToken2, …`, `pw: Passwort1, …` | at the end of the line |
| The answer to a question that is not on one of the next three lines | | it may answer something else |

A key may stand in front of its name: `<value> is the API key`, `revoke <value>, it's the old deploy
token`. The name has to be the last noun there, not `the token refresh`. The key of a Wi-Fi network
is judged like a password: `SSID Garden, key …`, `WLAN-Schlüssel: …`.

In a table with a header, a column whose name is clearly one of a credential, such as `API key`, may
also hold hexadecimal digits from 20 on. In HTML, the cell behind `<td>Passwort</td>` or
`<dt>API key</dt>` and the cells below such a `<th>` count too.

| Not reported | Example | Why |
| --- | --- | --- |
| Values in a table without a header | `nas,anna,Ab3xyz9qLm2X` | nothing names the column |
| Hexadecimal digits in a column named only `key` | `key,name` | IDs of records look the same |
| A value in quotes in the middle of a sentence that names only the network | `Mit „Ab3xyz9qLm2X“ ins WLAN` | it may be the name of the network |

## Values alone on their line

A value that stands alone on its line counts, with or without a line break behind it, when one of
these says what it is:

- a heading or label above it, at most two blank lines or the start of a code block in between:
  `## API key`, `# db password`, `Here is the token for the mailer:`. This is the only one that
  counts in texts of 2,000 bytes and more.
- a command above it that prints it: `$ openssl rand -hex 32`, `$ cat db-password.txt`.
- the name of an account above it: `user: anna`, a mail address, or a name below an address.
- the line below it: `that's the new wifi password`.

Without any of them, a value counts only when it looks like nothing but a generated password: 10 to
64 characters with both letter cases, digits and a mark such as `!`, `#` or `$` inside, which spell
no word.

| Not reported | Example | Why |
| --- | --- | --- |
| A value alone on its line that lacks one of these signs | `Copper-Lantern4821`, `Ab3xyz9qLm2X` | names, titles and IDs look the same |
| Two such lines without a label | `anna`, below it `Ab3xyz9qLm2X` | the same |
| Below the name of an account, words joined by `.`, `-` or `_` with a number | `user: anna`, below it `Cactus.Garten1866` | it may be a file, host or project |
| Hexadecimal digits without the name of a credential | `Commit:`, below it the digits | reads as a checksum |

## Mail, VPN and network settings

A password also counts in the place that these formats give it: the keys of Cisco and OpenWrt
(`crypto isakmp key …`, `radius-server … key …`, `wireless.….key=…`), `ipsec.secrets` and
`chap-secrets`, SNMP communities and users, the address map of Postfix, users of Dovecot
(`{PLAIN}…`), `AUTH PLAIN` and `LOGIN` in a mail log, the code that opens a Wi-Fi network
(`WIFI:…;P:…;;`), addresses such as `trojan://…@host`, and commands such as `net user`,
`htpasswd -b`, `rabbitmqctl add_user`, `snmpwalk -c`, `zip -P` or `7z -p…`. Pairs count in
`anna@example.ch:…`, `anna@example.ch / …`, `Wi-Fi: Garden / …` and `user=anna:…`.

| Not reported | Example | Why |
| --- | --- | --- |
| A word without the look of a password in such a place | `rocommunity public`, `anna@example.ch / Accounting2024` | settings and signatures are full of names |
| The value of `useradd -p` | `useradd -p … anna` | the option takes a hash |
| A digest of hexadecimal digits behind a header whose name does not speak of a credential | `X-Access: <digits>` | reads as a checksum |

## Redacted values and names of things

A value that says by its build that somebody removed the secret is left alone, also behind
`password:` and in configurations:

- `REDACTED`, `sanitized`, `anonymized` and the like, with names or short numbers behind them:
  `REDACTED_1a2b3c`. `MASKED`, `HIDDEN` and `REMOVED` count only when the whole value is in capitals.
- a mask with at most eight visible characters: `****5678`, `sk-...a1B2`.
- a reference to the place of the secret: `process.env.DB_PASSWORD`, `vault:secret/data/db#password`,
  `@@DB_PASSWORD2@@`.

The names that clusters and clouds give to things are left alone as well when no name of a
credential stands in front: `mail-writer-6d9f7c8b54-qx7mz`, `pvc-<UUID>`, `vpc-0d7a…`, and so are
the IDs of requests and versions (`REQUEST_ID=…`, `x-amz-version-id: …`).

| Still reported | Example | Why |
| --- | --- | --- |
| Words that describe a removed value in lower case | `password: hidden-by-admin-2024` | it may be a passphrase |

A random value from 20 characters on behind a name that says nothing about it is reported when the
name is in one letter case: `SERVICE_X=<value>`. Shorter ones are not.

## Long texts and source files

From 2,000 bytes on, a text is judged as a file or a manual; from 500 on, if it is clearly a test.
Such texts are full of random characters that are no secret, and of passwords somebody made up for
an example.

| Not reported | Example | Recognised instead |
| --- | --- | --- |
| A weak or made-up password in source code or a manual, even if it is a real one | `let password = "welcome123"` | a password that looks generated; the same line in a short text |
| A value that only repeats the name in front of it, with up to three digits or `!` behind it | `Passwort: Passwort123` | in a shorter text |
| In any long text, also settings and notes: a common default password, also with a usual number or `!` behind it, a row of characters, and a value marked as an example | `password: Admin123!`, `password: abcd1234efgh5678` | in a shorter text |
| A random run that no word around it calls a credential | `open("<id>")` | with such a word on its line or the line before |
| A random run without a name that stands in the text three times or more | an ID each entry repeats | behind the name of a credential, however often: `ENCRYPTION_KEY=<value>` |
| Four or more random values under the same name, if that does not speak of a credential | `"vector": "<value>"` | behind the name of a credential |
| In source code and manuals: words with a number of which the text lists eight or more (in any long text if the numbers count up) | `token: "disk57"`, `token: "disk58"` | other numbers in settings and notes |
| In source code and manuals: a word that stands in two other places as well, whatever the name in front of it | `password: acme`, `user: acme`, `database: acme` | in settings and notes |
| In source code and manuals: a password that stands there four times or more and does not clearly look generated; that is about one in six random ones with 12 characters and one in twenty with 16 | | in settings and notes; up to three times |

## Command lines

| Not reported | Example | Recognised instead |
| --- | --- | --- |
| Values under 8 characters behind `--password` | `tool --password=Ab1!xy run` | alone on its line, `mysql --password=Ab1!xy`, `mysql -pAb1!xy` |
| A plain word behind `--password` and a space, also with `-` or `_` | `--password Summer-House` | in quotes or with `=`, if it holds a `-` and has a capital letter or 12 characters; one unbroken name (`MySecret`, `my_secret_word`) is not reported in any of these forms |
| A word with punctuation behind it, after `--password` and a space (except a capitalised word with `!`) | `--password Sommerzeit?`, `--password supersecretword!` | in quotes or with `=`, if it ends in `!` or `?` and has a capital letter or 12 characters |
| A path behind `--password` and a space | `--password /run/secrets/db` | in quotes, or with `=` |
| A value starting with `-` behind `--password` and a space | `--password -Ab3xyz9q` | with `=` |
| `ath`, `erm`, `rint`, `rint0`, `rintf` or `rune` directly behind `-p` of a MySQL client, as they are options of `find` | `find /var/lib/mysql -print` | `mysql -p'rune'`, `mysql --password=rune` |

## Assignments and quoting

| Not reported | Example | Recognised instead |
| --- | --- | --- |
| `;` in a value without quotes whose start has fewer than 8 characters, unless the assignment stands alone on its line without spaces around `=` | `export TOKEN=abc;defgh1234 && ./run` | in quotes, or alone on its line |
| The same in quotes, with `;name=` or a character reference such as `&amp;` in the value | `TOKEN="abc;defgh=1234"`, `TOKEN="abc&amp;defgh1234"` | `TOKEN="abc;defgh1234"` |
| `,` in a value without spaces whose start has fewer than 8 characters | `TOKEN="abc,defgh1234"` | with 8 or more characters in front of the `,` |
| `!`, `#`, `%`, `^`, `*`, `?`, `~` or `-` and what follows, glued behind the closing quote of a value behind a key | `PASSWORD="Ab3xyz9q"-old` | only the part in quotes; behind a command (`mysql -p"…"-old`) the whole word |
| `.`, `/`, `=` or `:` glued behind the closing quote of a value behind a key, and a full stop, `/`, `=` or `:` that no letter or digit follows | `PASSWORD="Ab3xyz9q".old`, `mysql -p'Ab3xyz9q'.` | only the part in quotes; behind a command, with a letter or digit after it (`mysql -p'…'.old`, `-p"…"/old`), the whole word |
| The first `=` of a password that starts with one, behind `=` or `:`, when the rest alone does not count | `PASSWORD==secretpassword` | `==`, `===` and `:=` are read as operators |
| What is glued behind a value, when the whole word does not count, for example because it reads as code | `PASSWORD=Secret2024'(!)'` | only the part in front of the quotes |
| A value with spaces in a string, behind `:` | `"password: correct horse 42"` | behind `=`, or with quotes of its own |
| A value with spaces in a string that reads as a command: a variable first, or options or paths behind it | `"PASSWORD=$PW psql -h db"` | |
| A whole `$name` as a word of a quoted phrase, also in escaped quotes | `password: \"open $esame1 now\"` | a phrase with another word that mixes letters and digits or symbols |
| A value over 512 characters in quotes behind a command, or as the password of a URL | `mysql -p"…"` | unquoted, or behind a key |

## URLs

| Not reported | Example | Why |
| --- | --- | --- |
| `/` or a space in the password | `postgres://u:ab/cd@host` | it cannot be told from a path or from prose |
| `"`, `'`, `<`, `>` or a backtick in a URL that no quote opens (`"…"`, `'…'` and a `jdbc:` URL in either do) | `postgres://u:ab<cd@host` | it ends the URL in text and markup |
| `;`, `&` or a pipe in a URL that is an argument of a command and has no quotes | `git clone https://u:ab&cd@host` | the shell ends the argument there |
| A password in backticks, in a URL in quotes | ``"postgres://u:`Ab3xyz9q`@host"`` | reads as a command whose output is inserted |
| Digits followed by `<` and a letter, when the user name holds a dot | `"postgres://j.doe:2024<x@host"` | reads as a port followed by markup |

Percent-encoded characters (`%2F`, `%20`) are recognised.

A random value in an `http` or `https` URL is judged by its place, because ordinary links are full
of click IDs, document IDs and the like. Known token formats are recognised everywhere in a URL,
and so is a value behind a key such as `token=`, `password=` or `api_key=`.

| Not reported | Example | Recognised instead |
| --- | --- | --- |
| A random value in the path, also when it alone grants access, as in a link for sharing a file | `https://docs.google.com/document/d/<id>/edit` | behind a segment that starts with `webhook` or is `hook` or `hooks`, on a host that starts with `hook.` or `hooks.`, in the path of a Telegram bot, and in a path with a word such as `reset`, `password`, `verify`, `confirm`, `activate`, `invite`, `magic` or `token`, also joined or in the plural; directly behind a segment that opens something for whoever has the link, such as `share`, `join`, `sub`, `subscribe`, `feed`, `ical`, `calendar`, `guest`, `push` or `ping`: `/share/<value>`; at the end of the URL behind a version, from 32 characters on (`/v2/<value>`), or behind two IDs in a row (`/<id>/<id>/<value>`); and on the hosts of services that take their key in the path |
| A random value behind a single `:` in the path, or in a last segment that starts with `urn:` | `/login:<id>`, `/urn:li:<id>` | behind the second of exactly two `:` in the last segment: `/login:user:<value>` |
| A random value of a parameter whose name does not speak of a credential, or without a name | `?gclid=<id>`, `&list=<id>` | behind a name with a word such as `sig`, `signature`, `key`, `code`, `auth`, `session`, `sid`, `ticket`, `license` or `pwd`, also at the end of a joined word or with a number (`dbpass`, `sig2`), and behind one of the path words above: `X-Amz-Signature=<value>`, `?invitation=<value>` |
| A random value in the fragment of an ordinary link, also when it is the key of an encrypted share | `https://host/d/<id>#<value>` | behind a path that speaks of a credential: `/invite#<value>` |
| 32 hexadecimal digits as the user of an address whose path is a number, as Sentry gives out | `https://<digits>@host/34` | with another path: `https://<digits>@host/a/b.git` |
| A random value in a fragment that starts with `/` | `#/reset/<id>` | with `?` in front of a parameter: `#/reset?code=<value>` |
| The parameters `rlkey` and `resourcekey` of links that share a file | `?rlkey=<id>` | |
| The parameter that names the next page of a list | `?page_token=<id>`, `&nextPageToken=<id>` | outside a query: `page_token: <id>` |

A parameter that holds another URL or query, percent-encoded or not, counts when that one holds a
credential: `?url=https%3A%2F%2Fhost%2F%3Fsig%3D<value>`. A value of hexadecimal digits only reads as
a checksum there.

In a link whose path speaks of a credential, a random value of any parameter counts too, as in
`/verify?id=<value>`, except behind the names of click IDs, `utm_…` and page tokens. With the same
exceptions, this also holds for:

- the parameters behind an unencoded URL whose host or path speaks of a credential:
  `?url=https://host/reset?id=<value>`. Parameters in front of it are judged by their names, and so
  are those next to an encoded URL: `?ei=<id>&url=https://host/reset`, `?next=%2Freset&ei=<id>`.
- the parameters in front of a fragment with such a path: `/?id=<value>#/reset-password`. The path in
  front of the `?` is judged on its own (`/d/<id>#/tokens`), and an anchor without `/`, such as
  `#password`, does not count. Neither does a fragment behind a bracket, `,`, `;` or `|`, because the
  URL may be over there.

In a path or value, what follows a bracket, `,`, `;` or `|` is judged like any other text, because
these characters also separate a URL from a token next to it. A long random value behind one is
therefore reported in an ordinary link as well: `?ids=1,<id>`. The next parameter is judged by its
name again; a part without a name is not cleared behind such a character. In the value of a parameter
that holds no URL, a `:` counts as such a character as well: `?ref=1:<id>`.

A URL escaped for JSON is not read as one, so an ordinary link in it may still be reported:
`https:\/\/host\/<id>`, `?a=1\u0026gclid=<id>`.

## SQL statements

A quoted password is recognised behind `IDENTIFIED BY`, `IDENTIFIED WITH <plugin> BY` and
`IDENTIFIED BY PASSWORD`. One without quotes is recognised behind `CREATE` or `ALTER USER` or
`ROLE`, `GRANT … TO` and `CONNECT TO` with the name right in front of `IDENTIFIED BY`, when the
statement or line ends behind the password or a clause such as `REPLACE` follows. A password that
looks like a word (`secret`, `Secret`, `SECRET`) or ends like the name of a column (`user_id`,
`userName`) only counts with `;` behind it or before a clause such as `DEFAULT TABLESPACE`,
`ACCOUNT UNLOCK` or `USING '…'`.

| Not reported | Example | Why |
| --- | --- | --- |
| A password without quotes and without such a statement | `IDENTIFIED BY Ab3xyz9q` | prose says "identified by" too |
| A password that looks like a word or a column name, without quotes, `;` or such a clause | `ALTER USER u IDENTIFIED BY secret`, `… IDENTIFIED BY user_id` | a sentence such as "create user accounts identified by email" ends the same way |
| A password without quotes that holds other characters than letters, digits, `_`, `$` and `#` | `ALTER USER u IDENTIFIED BY Ab3!xyz9` | SQL needs quotes there |
| The hash behind `IDENTIFIED WITH <plugin> AS` or `IDENTIFIED BY VALUES` | `IDENTIFIED BY VALUES 'S:3F2A…'` | not covered |
| The old password behind `REPLACE` | `IDENTIFIED BY 'new' REPLACE 'old'` | not covered |
| `'$name'` | `IDENTIFIED BY '$password'` | the quotes belong to SQL, a script may insert a variable there |

## Variables

| Not reported | Example | Why |
| --- | --- | --- |
| `$name` outside single quotes, unless it is one word without `_` in front of three or more digits (`$ummer2024` is reported) or a `!` or `?` follows | `password: $ummer`, `password: $ummer24` | the shell inserts a variable there |
| `$name/…` outside single quotes, behind a key or `--password` | `password: $data/key` | the shell inserts a variable there |
| `'$NAME/…'` in capitals | `'$HOME/.config/token'` | reads as a path |
| `%NAME%` in one letter case and `$env:NAME` | `-p%SECRET%` | cmd and PowerShell insert a variable there |
| `$ENV{'NAME'}` and PHP's `{$name['key']}` or `{$name->property}` | `"mysql://u:{$config['pw']}@host"` | Perl and PHP insert a variable there |
| `-p$name:1234` where the name is a [port name](#port-names) | `mysql -p$DB_PORT:3306` | reads as a published port |

### Port names

A variable name counts as a port name when it starts with the word `port`, or holds it in one of
these places:

| Form | Examples |
| --- | --- |
| at the start, in any letter case | `PORT`, `port`, `portNumber` |
| behind `db`, `host`, `my`, `mysql`, `sql`, `server`, `local` or `container` at the start, in any letter case | `dbport`, `MYPORT`, `HOSTPORT` |
| behind `_`, also with one of these prefixes in between | `DB_PORT`, `app_port`, `app_dbport` |
| as a camel-case word with a capital `P` | `dbPort`, `appPort` |

No lowercase letter may follow `port`. So `$ports`, `$Passport`, `$import`, `$support` and
`$appport` are no port names, and `-p$Passport:2024` is reported as a password.

## Messages and UI texts

A quoted phrase behind a key, such as `"password_hint": "…"`, is reported when one of its words
mixes letters with digits or symbols. Format and template slots (`%d`, `%{count}`, `{user}@{host}`,
`$(cmd)`) do not count. Slots joined to one word count as slots only if their `$name`s are in
capitals without digits (`$USER@$HOST`, not `$user@$host`).

"Words follow" below means: only words without digits, symbols or inner capitals stand behind the
value, up to the closing quote or the end of the line. Without quotes, a space has to stand in front
of the value, so `DB_PASSWORD=Password* docker compose up` is reported.

| Not reported | Example | Why |
| --- | --- | --- |
| A first word that is a variable in capitals with `_`, also with a single digit behind its parts (`$OAUTH2_CLIENT_SECRET`), outside single quotes, in a phrase with a word such as `is`, `not`, `missing`, `nicht` or `fehlt` | `"$DATABASE_USER is missing"` | reads as a sentence about a configuration variable, also if a passphrase starts like it |
| The terms `OAuth1`, `OAuth2`, `2FA`, `Base64`, `SHA-1`/`256`/`512`, `IPv4`, `IPv6` and `S3` in a phrase | `"Paste your OAuth2 token"` | names of standards, not parts of a password |
| `Password*`, `Passwort*`, `Kennwort*`, `Passphrase*` when words follow, and anywhere in a quoted phrase | `"Password* required"`, `"My Password*"`, also a passphrase such as `password: Password* horse battery` | the label of a required field |
| A number format with a word when words follow | `"%d-stelliger Code"` | a message with a slot |
| `{name}@{name}`, also joined with `:` or `/`, when words follow | `"{user}@{host}'s password"`, also a passphrase such as `"{summer}:{winter} horse battery"` | a prompt |
| `process.env.NAME!` and `import.meta.env.NAME!` without quotes, when no word with a digit or symbol follows on the line | `token: process.env.API_TOKEN!` | TypeScript code |
| The name behind `$(` in a phrase, also with digits, when arguments and `)` follow; the arguments are still judged | `"$(sha256sum file)"`, also a passphrase such as `"horse $(tr0ub4dor x) battery"` | reads as a command substitution |

| Still reported | Example | Why |
| --- | --- | --- |
| Another word with a digit or symbol in a message | `"Token for the iOS17 app"` | it cannot be told from a passphrase |
| A first word of 8 or more characters that is another `$name`, or a variable in front of words that do not read as a sentence | `"$HOSTNAME is missing"`, `"$API_USER and token"` | it may be the start of a passphrase |
| A label or format with nothing, or something like a password, behind it | `password: "Password*"`, `password=%d-Geheimnis!` | it may be a password |

Snippets are stricter: the anonymiser replaces a quoted value behind a key with `<VALUE>` also when
it is a message (`"token": "Paste your OAuth2 token"`), because a passphrase of plain words looks
the same. Not every message is replaced: a value with parentheses reads as code, so
`"Passwort* (Pflichtfeld)"` stays unchanged.

## Anonymised snippets

- The anonymiser shares the limits above, so it leaves the value in `'password' => 'geheim'`
  unchanged. Code in a programming language is therefore not captured automatically and not adopted
  from the clipboard history when the name of a credential stands near a literal value. "Save as
  snippet" asks for the language of such code and then stores it as it is. This rule is a heuristic
  and does not replace checking snippets before you share them.
  - Near means a string on the same line, in front of the name or behind it, or one that starts on
    one of the next five lines; blank lines do not count. The length of a line does not matter, and
    how the two belong together only does for the exceptions below. This leaves out harmless code
    as well, for example a view name below `$password = …` or a message such as
    `"Invalid password"`.
  - Names are those of the key/value rule of the secret detection and others such as `pwd`,
    `DB_PASS`, `passphrase` and `private_key`. They count in strings and comments too.
  - Strings inside an interpolation are judged like any other, up to four levels deep:
    `"Bearer ${token ?? '…'}"` counts, `"Bearer ${token}"` does not.
  - A string over several lines counts with its whole content when quotes or, in PHP and Ruby, a
    heredoc enclose it, also as a raw string of C++ or with a backslash at the end of its lines. A
    string that is cut off counts up to the end of its line.
  - A whole decimal number of four or more digits, also with a suffix such as `L` or `u64`, counts
    behind the name on the same line, or at the start of the next one when the line ends in an operator such as
    `=` or an opening bracket. The name has to end in `password`, `passwd`, `pwd`, `passphrase`,
    `passwort` or `kennwort`: `$password = 123456;`, but not `TOKEN_LENGTH = 2048` or
    `$passwordExpiry = 86400`.
  - Otherwise a string near a name counts, except when it
    - is empty or has no letter or digit besides escapes such as `\n`,
    - is a placeholder, a mask or made of references only (`"$password"`),
    - is a type or validation rule (`'required|string|min:8'`, `'hashed'`),
    - repeats a name that stands nearby outside strings (`accessToken = "access_token"`),
    - is only the name of a credential, without digits, blanks, hyphens or punctuation other than the
      colon of a label and dots inside the name (`config('mail.password')`), and stands by itself as
      an argument, list element or index: `input('password')`, `['password', 'remember_token']`,
      `row["token"]`. Anywhere else it counts unless another exception applies:
      `'password' => 'secret'`, `$given ?? 'secret'`, `{ "secret" }`, also in
      `setPassword('secret')`,
    - is only a key: `$row['name']`, `{ 'name': … }` or, in arrays and hashes of PHP and Ruby,
      `'name' => …`. In the braces of a `match` or `switch` the string in front of `=>`
      counts.
  - Not covered are
    - a value more than five lines below the name, or above it on another line
      (`[DefaultValue("…")]` over a property),
    - the further lines of a string over several lines whose opening quote is the first character on
      its line, when a stray quote stands further up,
    - a number in front of the name: `login(12345678, $password)`,
    - values without quotes other than such numbers and heredocs, and names that do not
      speak of a credential,
    - a string in brackets right behind a type name, which reads as an index: `Set["…"]`,
    - the name of a credential as a value in an argument or list: `Hash::make('secret')`,
      `env('DB_PASSWORD', 'secret')`, `$passwords = ['secret']`,
    - a value that reads as a placeholder or rule (`'changeme'`, `'$ummer'`, `'hidden'`) or repeats a
      name nearby.
  - Shell, SQL and YAML are captured as before, also with such a value.
- What is glued to the closing quote of a value goes with it, because it may be the rest of a
  password. This also takes code: `password="Ab3xyz9q"?b:c` becomes `password="<VALUE>"`. When the
  quote was opened in front of the key, as in `x='?token=Ab3xyz9q'?b:c`, it goes too.
- Replacing a value can make what is left read as a secret, so a text is read up to eight times.
  The time grows in line with the length of the text, but contrived text takes all eight rounds:
  `password="` followed by `$(token: "` again and again up to 128 KiB, the largest size of a
  snippet, takes about 3 to 4 seconds. In such text, a value may be left after the last round.

## Typographic quotes

Pairs of typographic quotes on one line (`“…”`, `„…“`, `‘…’`, `‚…‘`, `«…»`, `‹…›`) are read like
straight ones, and the text keeps its own quotes: `DB_PASSWORD=“Ab3 pass phrase”` becomes
`DB_PASSWORD=“<VALUE>”`. A pair in another pair is read too, up to four levels deep, and a text that
also has straight quotes is read once more as it stands. The limits of straight quotes apply as
well. Not read as quotes are

- a pair whose content holds both `"` and `'`, or one of them inside a string in the other, unless
  the pair stands behind `=`, `:` or an option such as `-p` or `--password`; pairs in its content
  are read,
- a quote without a partner on its line, except one right behind `=` or `:`, whose value ends with
  the line,
- the pairs behind a pair that was left out for that reason, when its closing mark can open one too
  and stands behind an option: `”"it's" -n” DB_PASSWORD=”…”`,
- a pair of the same opening marks, such as `“…“`, unless it stands behind `=` or `:`.

Earlier versions took the opening mark for a letter. When the first word was long enough, they
replaced only that word and kept the rest: `DB_PASSWORD=<VALUE> battery staple”`. Only the closing
mark tells such a rest, and it does not tell it for certain. So ClipKnot decides nothing here:
"Clean up password remnants …" shows the text between a placeholder and such a mark on the same
line, and you keep or clean each place. These places are shown:

- a closing mark that nothing in front of it opens. It can end a rest or be a stray one in ordinary
  text,
- a `’` behind an `s` that nothing on its line opens: `battery horses’` is a rest, `the users’
  login` is not,
- a closing mark whose opening mark stands on an earlier line. That one may never have been closed,
  or the two belong together, as in a script over several lines behind `bash -c “`.

Marks that belong together on one line and apostrophes inside a word (`don’t`) are not shown. So a
rest stays unnoticed when an opening mark in front of the placeholder on the same line was never
closed: `echo “a; DB_PASSWORD=<VALUE> battery staple”`. The same holds when a complete pair stands
between the placeholder and the closing mark: `DB_PASSWORD=<VALUE> battery “x” staple”`. A place you
keep is shown again the next time. If a snippet changes while its places are shown, it is left as it is and its places count as
open.

The import of a backup removes nothing at such a place. It imports the snippet unchanged and says
how many of the new snippets have one, in the text, the comment or the topic. A backup from which
such a place was imported and then cleaned brings the uncleaned text back when it is imported again.

macOS also replaces a typed `--` by an em dash. `—password`, and `—user` and `—proxy-user` of `curl`,
are read like `--password`, `--user` and `--proxy-user`, with the same limits, and the text keeps its
dash: `tool —password “Ab3 pass phrase”` becomes `tool —password “<VALUE>”`. "Clean up password
remnants …" and the import of a backup replace a value directly behind such an option too, whichever
quotes it has. Not read as an option are

- a dash with a blank behind it, or with a letter, digit, `_` or `-` in front:
  `Login — password`, `word—password`,
- the shorter en dash: `–password`,
- other options, such as `—api-key` or `—master-user-password`. A value behind them is still found
  when it stands behind `=` or is recognised without the option.

Behind `—password` and a blank, `—` and a small letter is taken for the next option
(`—password —username me`), not for a value, unless it is recognised without the option. Behind the
real `--password` it counts as a value.

## Variables in single quotes

A `$name` in single quotes is taken literally, also behind `user:` or a header name. So
`-H 'X-Api-Token:$API_TOKEN'` is reported. It is not reported when double quotes around it make the
shell expand it: `sh -c "psql 'postgres://u:$pass@host'"`. This also holds for code in another
language that only looks that way, such as `"password='$name'"`.
