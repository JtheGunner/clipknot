# Secret detection: known limits

ClipKnot recognises secrets by known token formats, by a key or command that names them, and by
randomness. It reads text only, without knowing which shell or program will run it. The forms below
are deliberately not reported, because reporting them would also flag help texts, paths or ordinary
prose. The rules live in [`Sources/ClipKnotCore/Secrets`](../Sources/ClipKnotCore/Secrets).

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
| A template marker such as `{name}` or `%s`, also with `&` and a plain word behind it | `{summer2024}`, `%s&geheim` | `{Summer2024}`, `%s&Rest9abc` |
| Without quotes, a name starting with `password`, `passwords`, `changeme`, `example`, `nullable`, `null` or `none` that goes on with a capital letter, or with `_` or `.` and a letter | `passwordSommer2024`, `passwordHash2!` | `"passwordSommer2024"`, `passwordSommer2024!` |

## Command lines

| Not reported | Example | Recognised instead |
| --- | --- | --- |
| Values under 8 characters behind `--password` | `--password=Ab1!xy` | `mysql --password=Ab1!xy`, `mysql -pAb1!xy` |
| A plain word behind `--password` and a space, also with `-` or `_` | `--password Summer-House` | in quotes or with `=`, if it holds a `-` and has a capital letter or 12 characters; one unbroken name (`MySecret`, `my_secret_word`) is not reported in any of these forms |
| A word with punctuation behind it, after `--password` and a space (except a capitalised word with `!`) | `--password Sommerzeit?`, `--password supersecretword!` | in quotes or with `=`, if it ends in `!` or `?` and has a capital letter or 12 characters |
| A path behind `--password` and a space | `--password /run/secrets/db` | in quotes, or with `=` |
| A value starting with `-` behind `--password` and a space | `--password -Ab3xyz9q` | with `=` |

## URLs

| Not reported | Example | Why |
| --- | --- | --- |
| `/` or a space in the password | `postgres://u:ab/cd@host` | it cannot be told from a path or from prose |
| `"`, `'`, `<`, `>` or a backtick in a URL that no quote opens (`"…"`, `'…'` and a `jdbc:` URL in either do) | `postgres://u:ab<cd@host` | it ends the URL in text and markup |
| `;`, `&` or a pipe in a URL that is an argument of a command and has no quotes | `git clone https://u:ab&cd@host` | the shell ends the argument there |
| A password in backticks, in a URL in quotes | ``"postgres://u:`Ab3xyz9q`@host"`` | reads as a command whose output is inserted |
| Digits followed by `<` and a letter, when the user name holds a dot | `"postgres://j.doe:2024<x@host"` | reads as a port followed by markup |

Percent-encoded characters (`%2F`, `%20`) are recognised.

## SQL statements

A quoted password is recognised behind `IDENTIFIED BY`, `IDENTIFIED WITH <plugin> BY` and
`IDENTIFIED BY PASSWORD`. One without quotes is recognised behind `CREATE` or `ALTER USER` or
`ROLE`, `GRANT … TO` and `CONNECT TO` with the name right in front of `IDENTIFIED BY`, when the
statement or line ends behind the password or a clause such as `REPLACE` follows. A password that
looks like a word (`secret`, `Secret`, `SECRET`) only counts with `;` behind it or before a clause
such as `DEFAULT TABLESPACE`, `ACCOUNT UNLOCK` or `USING '…'`.

| Not reported | Example | Why |
| --- | --- | --- |
| A password without quotes and without such a statement | `IDENTIFIED BY Ab3xyz9q` | prose says "identified by" too |
| A password that looks like a word, without quotes, `;` or such a clause | `ALTER USER u IDENTIFIED BY secret` | a sentence such as "create user accounts identified by email" ends the same way |
| A password without quotes that holds other characters than letters, digits, `_`, `$` and `#` | `ALTER USER u IDENTIFIED BY Ab3!xyz9` | SQL needs quotes there |
| The hash behind `IDENTIFIED WITH <plugin> AS` or `IDENTIFIED BY VALUES` | `IDENTIFIED BY VALUES 'S:3F2A…'` | not covered |
| The old password behind `REPLACE` | `IDENTIFIED BY 'new' REPLACE 'old'` | not covered |
| `'$name'` | `IDENTIFIED BY '$password'` | the quotes belong to SQL, a script may insert a variable there |

## Variables

| Not reported | Example | Why |
| --- | --- | --- |
| `$name/…` outside single quotes, behind a key or `--password` | `password: $data/key` | the shell inserts a variable there |
| `'$NAME/…'` in capitals | `'$HOME/.config/token'` | reads as a path |
| `%NAME%` in one letter case and `$env:NAME` | `-p%SECRET%` | cmd and PowerShell insert a variable there |
| `-p$name:1234` where the name says port | `mysql -p$DB_PORT:3306` | reads as a published port |

## Variables in single quotes

A `$name` in single quotes is taken literally, also behind `user:` or a header name. So
`-H 'X-Api-Token:$API_TOKEN'` is reported. It is also reported when double quotes around the whole
command make the shell expand it: `sh -c "psql 'postgres://u:$pass@host'"`.
