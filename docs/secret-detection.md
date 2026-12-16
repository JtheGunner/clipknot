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

## Assignments and quoting

| Not reported | Example | Recognised instead |
| --- | --- | --- |
| `;` in a value, unless the assignment stands alone on its line without spaces around `=` | `export TOKEN=abc;defgh1234 && ./run`, `TOKEN="abc;defgh1234"` | unquoted and alone on its line |
| `!`, `#`, `%`, `^`, `*`, `?`, `~` or `-` and what follows, glued behind the closing quote of a value behind a key | `PASSWORD="Ab3xyz9q"-old` | only the part in quotes; behind a command (`mysql -p"…"-old`) the whole word |
| The first `=` of a password that starts with one, behind `=` or `:`, when the rest alone does not count | `PASSWORD==secretpassword` | `==`, `===` and `:=` are read as operators |
| What is glued behind a value, when the whole word does not count, for example because it reads as code | `PASSWORD=Secret2024'(!)'` | only the part in front of the quotes |
| `=>` | `password => 'Ab3xyz9q'` | with `=` or `:` |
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

## Variables

| Not reported | Example | Why |
| --- | --- | --- |
| `$name` outside single quotes, unless it is one word without `_` in front of three or more digits (`$ummer2024` is reported) or a `!` or `?` follows | `password: $ummer`, `password: $ummer24` | the shell inserts a variable there |
| `$name/…` outside single quotes, behind a key or `--password` | `password: $data/key` | the shell inserts a variable there |
| `'$NAME/…'` in capitals | `'$HOME/.config/token'` | reads as a path |
| `%NAME%` in one letter case and `$env:NAME` | `-p%SECRET%` | cmd and PowerShell insert a variable there |
| `-p$name:1234` where the name says port | `mysql -p$DB_PORT:3306` | reads as a published port |

## Variables in single quotes

A `$name` in single quotes is taken literally, also behind `user:` or a header name. So
`-H 'X-Api-Token:$API_TOKEN'` is reported. It is not reported when double quotes around it make the
shell expand it: `sh -c "psql 'postgres://u:$pass@host'"`. This also holds for code in another
language that only looks that way, such as `"password='$name'"`.
