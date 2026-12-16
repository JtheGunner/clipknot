# Secret detection: known limits

ClipKnot recognises secrets by known token formats, by a key or command that names them, and by
randomness. It reads text only, without knowing which shell or program will run it. The forms below
are deliberately not reported, because reporting them would also flag help texts, paths or ordinary
prose. The rules live in [`Sources/ClipKnotCore/Secrets`](../Sources/ClipKnotCore/Secrets).

## Command lines

| Not reported | Example | Recognised instead |
| --- | --- | --- |
| Values under 8 characters behind `--password` | `--password=Ab1!xy` | `mysql --password=Ab1!xy`, `mysql -pAb1!xy` |
| A plain word behind `--password` and a space, also with `-` or `_` | `--password Summer-House` | in quotes or with `=`, if it holds a `-` and has a capital letter or 12 characters; one unbroken name (`MySecret`, `my_secret_word`) is not reported in any of these forms |
| A word with punctuation behind it, after `--password` and a space (except a capitalised word with `!`) | `--password Sommerzeit?`, `--password supersecretword!` | in quotes or with `=`, if it ends in `!` or `?` and has a capital letter or 12 characters |
| A path behind `--password` and a space | `--password /run/secrets/db` | in quotes, or with `=` |
| A value starting with `-` behind `--password` and a space | `--password -Ab3xyz9q` | with `=` |
| `ath`, `erm`, `rint`, `rint0`, `rintf` or `rune` directly behind `-p` of a MySQL client, as they are options of `find` | `find /var/lib/mysql -print` | `mysql -p'rune'`, `mysql --password=rune` |

## URLs

| Not reported | Example | Why |
| --- | --- | --- |
| `/` or a space in the password | `postgres://u:ab/cd@host` | it cannot be told from a path or from prose |
| `"`, `'`, `<`, `>` or a backtick in a URL that no quote opens (`"…"`, `'…'` and a `jdbc:` URL in either do) | `postgres://u:ab<cd@host` | it ends the URL in text and markup |
| `;`, `&` or a pipe in a URL that is an argument of a command and has no quotes | `git clone https://u:ab&cd@host` | the shell ends the argument there |
| A password in backticks, in a URL in quotes | ``"postgres://u:`Ab3xyz9q`@host"`` | reads as a command whose output is inserted |
| Digits followed by `<` and a letter, when the user name holds a dot | `"postgres://j.doe:2024<x@host"` | reads as a port followed by markup |

Percent-encoded characters (`%2F`, `%20`) are recognised.

## Variables

| Not reported | Example | Why |
| --- | --- | --- |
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

## Variables in single quotes

A `$name` in single quotes is taken literally, also behind `user:` or a header name. So
`-H 'X-Api-Token:$API_TOKEN'` is reported. It is also reported when double quotes around the whole
command make the shell expand it: `sh -c "psql 'postgres://u:$pass@host'"`.
