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
| `-p$name:1234` where the name says port | `mysql -p$DB_PORT:3306` | reads as a published port |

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
| A first word that is a variable in capitals with `_`, outside single quotes, in a phrase with a word such as `is`, `not`, `missing`, `nicht` or `fehlt` | `"$DATABASE_USER is missing"` | reads as a sentence about a configuration variable, also if a passphrase starts like it |
| The terms `OAuth1`, `OAuth2`, `2FA`, `Base64`, `SHA-1`/`256`/`512`, `IPv4`, `IPv6` and `S3` in a phrase | `"Paste your OAuth2 token"` | names of standards, not parts of a password |
| `Password*`, `Passwort*`, `Kennwort*`, `Passphrase*` when words follow | `"Password* required"`, also a passphrase such as `password: Password* horse battery` | the label of a required field |
| A number format with a word when words follow | `"%d-stelliger Code"` | a message with a slot |
| `{name}@{name}` when words follow | `"{user}@{host}'s password"` | a prompt |
| `process.env.NAME!` and `import.meta.env.NAME!` without quotes, when no word with a digit or symbol follows on the line | `token: process.env.API_TOKEN!` | TypeScript code |
| The name behind `$(` in a phrase, when arguments and `)` follow; the arguments are still judged | `"$(sha256sum file)"`, also a passphrase such as `"horse $(tr0ub4dor x) battery"` | reads as a command substitution |

| Still reported | Example | Why |
| --- | --- | --- |
| Another word with a digit or symbol in a message | `"Token for the iOS17 app"` | it cannot be told from a passphrase |
| A first word of 8 or more characters that is another `$name`, or a variable in front of words that do not read as a sentence | `"$HOSTNAME is missing"`, `"$API_USER and token"` | it may be the start of a passphrase |
| A label or format with nothing, or something like a password, behind it | `password: "Password*"`, `password=%d-Geheimnis!` | it may be a password |

Snippets are stricter: the anonymiser replaces a quoted value behind a key with `<VALUE>` also when
it is a message (`"token": "Paste your OAuth2 token"`), because a passphrase of plain words looks
the same. Not every message is replaced: a value with parentheses reads as code, so
`"Passwort* (Pflichtfeld)"` stays unchanged.

## Variables in single quotes

A `$name` in single quotes is taken literally, also behind `user:` or a header name. So
`-H 'X-Api-Token:$API_TOKEN'` is reported. It is also reported when double quotes around the whole
command make the shell expand it: `sh -c "psql 'postgres://u:$pass@host'"`.
