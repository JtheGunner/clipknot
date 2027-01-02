<div align="center">

<h1>
    <p>
        <img src="assets/logo/png/clipknot-icon-512.png" width="180" alt="ClipKnot logo">
    </p>
</h1>

# ClipKnot

**A private, local clipboard history for macOS — searchable, grouped by session, secrets kept out of sight.**

<code>copy</code> &nbsp;→&nbsp; <code>capture</code> &nbsp;→&nbsp; <code>encrypt</code> &nbsp;→&nbsp; <code>find again</code>

![Platform](https://img.shields.io/badge/macOS-14%2B-0ea5e9?style=flat-square&logo=apple)
![Language](https://img.shields.io/badge/Swift-6-f59e0b?style=flat-square&logo=swift)
![Storage](https://img.shields.io/badge/SQLCipher-encrypted-22c55e?style=flat-square)
![Network](https://img.shields.io/badge/network-none-8b5cf6?style=flat-square)

</div>

---

## ✨ What it is

ClipKnot lives in the menu bar and the Dock and remembers what you copy. Copies are grouped into work sessions and topics, so you can find "that snippet from yesterday's Kubernetes debugging" instead of scrolling a flat list.

Everything stays on your Mac. There is no cloud, no account and no AI at runtime.

The interface is available in German and English. It follows the system language (English for every other language) until you pick "Deutsch" or "English" under Settings → General → Language; the choice applies after a restart of the app.

| | Feature | Notes |
|---|---|---|
| 🔎 | Palette | Global hotkey <kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd>, full-text search over your clipboard history, listed by latest copy while the query is empty; <kbd>Return</kbd> pastes the entry into the app you came from (needs Accessibility, otherwise it only copies and says so) and can put your previous clipboard back; <kbd>⌥</kbd><kbd>Return</kbd> pastes it through a filter (case, plain text, URL encode/decode, HTML list or paragraphs, trim) without changing the entry; <kbd>Tab</kbd> leads to "Suggestions", which lists the entries that probably come next, then the pinned ones, then the favourites (starred) (see [Next-paste suggestions](#-next-paste-suggestions)) |
| 📋 | Paste queue | Fill form fields one after another: with the sequence mode on (Settings → Clipboard) every copy is appended, <kbd>⌘</kbd><kbd>Return</kbd> in the palette queues the selected entry, <kbd>Tab</kbd> shows the queue where <kbd>⌥</kbd><kbd>↑</kbd> / <kbd>⌥</kbd><kbd>↓</kbd> reorder it, and <kbd>⌃</kbd><kbd>⌥</kbd><kbd>N</kbd> pastes the next entry into the app in front and moves on; the same settings pane shows the count, opens the queue and can empty it (kept in memory only, needs Accessibility to paste) |
| 🧾 | Snippets | Copied code is collected with secrets replaced by placeholders: Shell, SQL and YAML, and from two lines on also C, C#, C++, Go, Java, JavaScript, Kotlin, PHP, PowerShell, Python, Ruby, Rust, Swift and TypeScript. Shell, SQL and YAML copies that differ only in values such as paths or numbers merge into one snippet that keeps each text as a variant; code in the other languages merges only when the text is the same. By hand a snippet can also be CSS, Dockerfile, HCL (Terraform), HTML, INI, JSON, Markdown, SCSS, TOML, XML or plain text; <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd> opens the palette on them, and the Snippets area of the main window (menu bar menu → "Open snippets") lists them all with filters for language and topic, sortable columns and the variant count, lets you edit a snippet's text (anonymised again on saving), colours the selected snippet's syntax and checks Shell, SQL, YAML and JSON (valid, invalid with a short reason, or no verdict when unsure; nothing is ever run). Add a snippet by typing it in (the plus button in the Snippets area; the language is suggested from the text for all of these languages, plain text when ClipKnot is not sure; secrets are replaced by placeholders and an over-long text or one that still holds a secret is refused), save any clipboard history entry ("Save as snippet", which asks for the language, with the suggestion preselected, unless the entry would be collected automatically) or seed the collection once from the clipboard history, with the same rules ("Adopt snippets from the clipboard …"). Behind a key such as `DB_PASSWORD=` the whole value is replaced; "Clean up password remnants …" in the snippet settings removes, after a confirmation, what earlier versions left behind a placeholder, and replaces what they did not read: values in typographic quotes (`“…”`) and values behind an option whose `--` macOS replaced by a dash (`—password`, and `—user` and `—proxy-user` of `curl`). Where it cannot tell a remnant from ordinary text, it marks the text and you keep or clean each place |
| 📌 | Pasteboards | Named groups of clipboard history entries that no automatic cleanup removes. Create, rename and delete them in the main window (the Pasteboards area), add an entry from the clipboard area, give it a shortcut (conflicts are reported) and type the shortcut or `@Name` in the palette; pinned entries are listed first in palette search results and appear in its "Suggestions" mode, and both palette and clipboard area can filter by pasteboard; image and colour entries show their thumbnail or swatch |
| 🧩 | Templates | Global templates with fields (`{{name}}`, `{{name:date}}`, `{{name:clipboard}}`, `{{name:choice:a\|b\|c}}`), managed in the main window (the Templates area) and found in the palette (<kbd>Tab</kbd> cycles clipboard history, suggestions, snippets, templates, queue); <kbd>Return</kbd> opens a form for the fields and pastes the result, cancelling pastes nothing. Templates never enter the clipboard history or secret handling |
| ⚡ | Abbreviations | Optional and off by default: type an abbreviation in another app and ClipKnot replaces it with its snippet or template; see [Abbreviation expansion](#-abbreviation-expansion) |
| 🗓️ | Clipboard | The first area of the main window: the entries grouped by day with day, topic, entity and pasteboard filters in the header bar, search, entry detail, copy / pin / star / delete with undo, Markdown export |
| 🖼️ | Images | Copied PNG and TIFF images are kept as "Image" entries in the clipboard history and the palette (a label such as "Bild PNG, 12 KB" (the stored label stays German) plus a thumbnail, see Previews); <kbd>Return</kbd> in the palette and the copy button of the clipboard area put the image itself on the clipboard and paste it, never its label (no filters, no paste queue); "Save as file …" in the clipboard area writes the image unchanged to a file you choose; the same image copied again counts as a duplicate, and images over the size limit (default 10 MB, "Capture" › "Maximum image size") are skipped |
| 🖋️ | Formatting | A text copied from a document or page keeps its RTF and HTML next to the plain text; pasting from the palette or copying from the clipboard area puts both on the clipboard, so a word processor gets the formatted text and a terminal the plain one. "Plain Text" in the filter menu pastes without formatting. Search and duplicates stay on the plain text. The formatting is encrypted with the rest, limited in size, and dropped for the whole copy if the markup looks like it holds a secret |
| 🖼️ | Previews | A colour entry shows a swatch and its hex value, an image entry a thumbnail with its pixel size, in the palette, the clipboard area list and (large) in its detail. Thumbnails are made with ImageIO at low priority and cached, so the palette never waits for an image |
| 🪄 | Filter editor | "Manage filters …" under Settings → General opens a window to build your own filters from the built-in ones plus prefix, suffix and replace steps, with a live before/after preview, groups, search and a shortcut per filter (conflicts are reported). Export and import as JSON; invalid files are rejected with the reason. Your filters show up in the palette's filter menu (<kbd>⌥</kbd><kbd>Return</kbd>), where "Enter abbreviation …" applies the filter whose shortcut you type (an unknown one applies nothing and says so); a custom filter you applied is also what <kbd>⌃</kbd><kbd>⌥</kbd><kbd>F</kbd> pastes with next |
| 🔎 | Text in images | The text in a captured image is read on the device (Vision, German and English, no network) and becomes searchable; the entry shows "Text from image" in the palette and the clipboard history. "Recognise text in images" under Settings → Clipboard switches it off and deletes the recognised text. The text passes a stricter secret check than copied text and your ignore rules; if it matches, no text is stored for that image |
| 🔐 | Secret handling | Detected secrets are moved to the Keychain; the clipboard history keeps only a placeholder |
| 🙈 | Safe paste | Optional and off by default (Settings → Clipboard): what goes into an AI chat or a terminal gets a numbered placeholder for every detected secret, and the real values come back when you copy the answer. <kbd>⌃</kbd><kbd>⌥</kbd><kbd>O</kbd> pastes the original and <kbd>⌃</kbd><kbd>⌥</kbd><kbd>L</kbd> the placeholders wherever you are. Needs Accessibility; without it nothing is replaced. macOS 27.3 also asks for Input Monitoring, to hold <kbd>⌘</kbd><kbd>V</kbd> back. The values behind the placeholders are kept in the Keychain; see [Safe paste](docs/safe-paste.md) |
| 🔔 | Copy notifications | Copying from the clipboard, Snippets or Notes areas, with `clipknot copy` or with the Shortcuts action shows a short macOS notification that names the kind of entry, never its content; a new one replaces the previous one and it is withdrawn after a few seconds. Pasting from the palette or with a paste shortcut, and <kbd>⌘</kbd><kbd>C</kbd> on selected text, show none. "Notify when copying" under Settings → General (on by default) switches it off |
| 🎨 | Appearance | The Display section under Settings → General (⌘,) sets light, dark or system, accent colour (tints the type icons in the palette only), text size and row density; the palette follows at once (the areas of the main window use the system look), "Reset" restores the defaults |
| ⌨️ | Shortcuts | Besides <kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd> (palette), <kbd>S</kbd> (snippets), <kbd>N</kbd> (next queued entry) and <kbd>K</kbd> (new note), <kbd>⌃</kbd><kbd>⌥</kbd><kbd>P</kbd> pastes the previous clipboard history entry (the one copied before the newest) and <kbd>⌃</kbd><kbd>⌥</kbd><kbd>F</kbd> pastes the newest entry through the filter you used last in the palette. Both need Accessibility, otherwise they only copy. "Shortcuts …" under Settings → General changes every shortcut; a combination another action or macOS already uses is refused, and the Shortcuts window marks a shortcut that another app holds in orange. |
| 🗒️ | Sticky notes | "New note" in the menu bar menu or <kbd>⌃</kbd><kbd>⌥</kbd><kbd>K</kbd> puts a floating note above other windows; move it by its background, resize it at the edges. Bold, italic, bullet lists, checklists (☐ / ☑, click the box to tick; Return continues the list) and simple tables, in one of five colours. The close button hides a note, "Show all notes" opens the Notes area (where "Detach as floating note" turns a listed note into a floating one again), the trash button deletes. Content, position, size and colour are stored as RTF in the encrypted database and restored at launch (a note that would be off-screen after a display change moves onto the main screen). Notes live in their own table: they are not part of the clipboard history, search, Markdown export or cleanup (the all-data export includes them). Limitation: a table is a tab-separated block with tab stops (columns do not wrap or resize), not a real table object, and a checklist is a text marker line, not a control |
| ⏸️ | Control | Pause capture, ignore apps, add content rules, set trimming and minimum / maximum length |
| 📥 | Import | Split a text file into entries, dated by its date headings (the import sections under Settings → General); an import can be deleted again there, with undo |
| 📤 | Export | A session, a topic or a day as Markdown (clipboard area); all data from Settings → General as a backup ClipKnot can import again (`.clipknot-backup`, with images and formatted notes), as JSON, or as CSV (one file per module). The formatting (RTF, HTML) of copied texts is not part of any of them. These files are readable for your macOS user only, but not encrypted; a volume without access rights, such as a USB stick in exFAT format, cannot protect them. A backup over 1 GB is still written, with a warning that ClipKnot cannot import it. Parked secrets and secrets detected in the clipboard history or in snippets are never exported. Notes, templates and the names and shortcuts of pasteboards are exported as they are; if any of them holds a detected secret, ClipKnot says how many and asks before it writes the file. A backup merges into existing data and importing it twice adds nothing. Snippet variants the import adds keep their copy count and last copy; variants already stored stay as they are. CSV cells that start with `=`, `+`, `-` or `@` get a leading apostrophe so spreadsheets do not run them |
| 🧩 | Modules | Snippets, Notes, Pasteboards and Templates can be switched off in the Settings area, which has an item for each of them. A switched-off module leaves the sidebar, the menus, the palette and the shortcut list, and snippet collection stops; its data stays and returns when the module is switched on again |
| ℹ️ | About | Settings → About, also reached through "About ClipKnot" in the app menu, shows the version and build, copies them with the macOS version and processor for a problem report, links to the project on GitHub and shows the license texts |
| 💻 | Scripting | The `clipknot` command searches, reads and adds clipboard history entries from the terminal and from scripts, and the Shortcuts app gets matching actions. Off by default; see [Scripting](#-scripting) |
| 🧹 | Upkeep | Sessions, topics and ranking are maintained in the background |

---

## ⚡ Abbreviation expansion

Give a snippet or a template an abbreviation such as `;sig`. Typing it in another app replaces it with the text.

- **Set it** in the Snippets area (context menu "Set abbreviation …" or the "Abbreviation" card) or in the "Abbreviation" field of a template. It appears under the title in the list.
- **Rules:** 2 to 32 characters without spaces, case matters; start it with a special character. Snippets and templates share one namespace: two abbreviations must not be equal or contain one another, and the message names the owner.
- **Switch it on** with "Replace abbreviations" under Settings → Clipboard → Pasting. It needs Input Monitoring (to read the keys) and Accessibility (to delete the abbreviation and paste). Without both, nothing happens while you type. macOS may require a restart of ClipKnot after you allow Input Monitoring.
- **When it fires:** with the last character, if the abbreviation follows a space, punctuation or the start of your input. Input starts anew after a click, an app switch, Return, Tab, Escape, a cursor key, a <kbd>⌘</kbd> or <kbd>⌃</kbd> combination or a pause of five seconds.
- **What it pastes:** a snippet with variants gives the text copied last, as plain text. A template with fields opens the same form as the palette; cancelling leaves what you typed. If you type or click outside the form before the replacement is done, nothing is replaced and your text stays. Your previous clipboard is restored after a replacement; a clipboard that held secret content is then left empty. When nothing is replaced, the clipboard is not touched. Locking the screen or putting the Mac to sleep gives up a replacement that is under way.
- **When ClipKnot is busy:** nothing is read or replaced while one of its modal dialogs is open (a template form, a file dialog) or while it pastes.
- **Per app:** nothing is read in excluded apps. Common terminals and password managers are on the list from the start; you can remove them or add others.
- **Export:** backups and the JSON export carry the abbreviations; on import a colliding or invalid one is dropped, and the import summary says how many were not taken over. CSV has no abbreviations.

> [!WARNING]
> While the feature is on, ClipKnot reads what you type in other apps. Only the last few characters stay in memory; nothing is stored or logged. Nothing is evaluated while macOS secure input is on, and nothing is replaced in a password field. In a password field without secure input, the last typed characters are still held in memory and compared with your abbreviations. A password prompt that neither switches on secure input nor presents itself as a password field (for example in some terminals or web pages) cannot be detected.

ClipKnot also forgets the held characters when secure input switches on. Because macOS then reports no key presses, it checks for secure input about ten times a second while characters are held. Secure input that starts and ends between two checks can go unnoticed, and an abbreviation begun before it can then still be completed.

Limits: apps that do not tell macOS which element has the keyboard focus get no expansion (ClipKnot cannot rule out a password field there), input methods that compose text (such as for Japanese or Chinese) are not supported, an abbreviation that contains a character typed with a dead key (wherever it stands) does not fire, and apps that correct or complete text while you type can make the wrong number of characters disappear.

---

## 💡 Next-paste suggestions

The palette always opens on the clipboard history. One <kbd>Tab</kbd> further, "Suggestions" lists up to three entries that probably come next, marked "Suggestion" with the signals behind them, followed by the pinned entries and the favourites (starred); no entry appears twice, and typing searches the whole history. The suggestions come from a count over your local clipboard history, with no model and no network:

| Signal | Label | Meaning |
|---|---|---|
| 🔗 | Folge | It followed the entry you pasted last in earlier pastes (within half an hour of that paste) |
| 🎯 | Ziel-App | You pasted it into the app that is about to receive the paste |
| 🗂️ | Sitzung | It was copied in the session that is still going on |
| 🏷️ | Thema | It was copied in an earlier session of the same topic |

Each paste from the palette is logged with the entry id, the time and the target app, never the text. The setting "Suggest the next paste" under Settings → Clipboard (on by default) switches the suggestions and the logging off; "Suggestions" then lists the pinned entries and favourites only. `./scripts/eval.sh --suggestions` measures the quality on fictional pastes, and `--suggestions --real` on your own clipboard history (read-only, numbers only); see [`eval/README.md`](eval/README.md).

> [!NOTE]
> Apple Intelligence could rank the suggestions better, but it needs macOS 26 and a model at runtime, which ClipKnot does not use. It stays a possible, optional follow-up that would sit behind its own switch, with this heuristic as the fallback.

---

## 💻 Scripting

The `clipknot` command talks to the running app over a local socket. It is **off by default**: switch on "Enable the scripting interface" in the Scripting interface section under Settings → General. The app must be running; while the switch is off or the app is closed, the command exits with code 3.

The command ships inside the app as `ClipKnot.app/Contents/Helpers/clipknot`. To call it as `clipknot`, link it onto your `PATH` (or use a shell alias):

```sh
ln -s /Applications/ClipKnot.app/Contents/Helpers/clipknot /usr/local/bin/clipknot
```

| | Command | Purpose |
|---|---|---|
| 🔎 | `clipknot search <query> [--kind KIND] [--limit N]` | Search the clipboard history. `--kind` is an entry kind such as `text`, `url`, `command` or `json`; `--limit` is 1 to 100 (default 20) |
| 📄 | `clipknot get <id> [--filter NAME]` | Print an entry's text, optionally through a filter |
| ➕ | `clipknot add (--stdin \| <text>)` | Add text as a new entry: `added <id>`, `duplicate <id>` or `not stored: <reason>`. Never changes the paste queue, not even in sequence mode |
| 📋 | `clipknot copy <id> [--filter NAME]` | Put an entry on the system clipboard (prints `copied`). Fails with `invalidArgument` when the app stays busy for two seconds; nothing is copied later then |
| 🪄 | `clipknot filters` | List the filter names, one per line |

`search` prints one line per entry: `id`, kind, date (ISO 8601, UTC) and preview, separated by tabs.

Add `--json` to any command to get the reply as one line of JSON on standard output, with sorted keys and dates in ISO 8601 UTC. When the app answers with an error, standard output is a JSON error object and the message is also printed to standard error. A failure without an answer from the app (ClipKnot not running or the socket missing, a timeout, an unreadable reply, too large input, a usage error) prints nothing on standard output, only a fixed message on standard error.

| Command | JSON on standard output |
|---|---|
| `search` | `{"entries":[{"copiedAt":"2026-11-29T12:00:00Z","id":1,"kind":"text","preview":"…"}]}` |
| `get` | `{"text":"…"}` |
| `add` | `{"duplicate":false,"id":7}` or `{"reason":"secret","stored":false}` |
| `copy` | `{"copied":true}` |
| `filters` | `{"filters":["lowercase","trim"]}` |
| error answered by the app | `{"error":"secret","message":"…"}` (`error` is one of `interfaceOff`, `notFound`, `secret`, `invalidArgument`, `tooLarge`; `interfaceOff` appears only when the app itself answers it, otherwise exit code 3 comes with no JSON) |

```sh
clipknot search "kubectl rollout" --limit 5
clipknot search deploy --kind command --json | jq -r '.entries[0].id'
clipknot get 1234 > snippet.txt
clipknot get 1234 --filter lowercase
pbpaste | clipknot add --stdin
clipknot copy 1234
```

| Exit code | Meaning |
|---|---|
| `0` | Success (also for `add` replies such as `duplicate` or `not stored`) |
| `1` | The request failed: the app answered with an error (for example an unknown id, a secret or an unknown filter), did not answer in time, or sent a reply that could not be read |
| `2` | Usage error: unknown command or option, missing or invalid argument |
| `3` | The interface is switched off or ClipKnot is not running |

Set `CLIPKNOT_SOCKET` to an absolute path to use a different socket than the default one in `~/Library/Application Support/ClipKnot/run/`.

### Shortcuts app

ClipKnot offers four actions to the Shortcuts app, so a shortcut needs no "Run Shell Script" step:

| | Action | Input | Result |
|---|---|---|---|
| 🔎 | Search the clipboard | Search text, maximum count (default 20, at most 100) | A list of entries, each with ID, kind, copy date and a preview of up to 200 characters |
| 📄 | Read entry | ID, optional filter name | The text |
| ➕ | Add entry | Text | The ID of the new entry, or of the existing one for a duplicate |
| 📋 | Copy entry | ID, optional filter name | None; the text is on the clipboard |

- **Same switch, same rules.** The actions are always listed, but each run fails with a fixed message while "Enable the scripting interface" is off. Secrets are never handed out, exactly as for the `clipknot` command. A filter name has to match exactly.
- **Refusals are errors.** `clipknot add` prints `not stored: <reason>` and succeeds; the action fails instead when a text is not stored.
- **The app need not be running.** macOS then starts ClipKnot in the background, without a window, and **clipboard capture starts with it**. This differs from the command line, which exits with code 3. If the database does not open within 15 seconds, the action fails.

> [!NOTE]
> The actions need a build made with Xcode installed, as the releases are. A build with only the Command Line Tools has no actions; "Run Shell Script" with `clipknot` remains the way there. See [`docs/app-intents-spike.md`](docs/app-intents-spike.md).

---

## 🛠️ Build and run

Requirements: macOS 14 or newer and the Xcode Command Line Tools. Full Xcode is only needed for the actions of the [Shortcuts app](#shortcuts-app), and therefore for `./scripts/release.sh`.

```bash
swift build                 # debug build
./scripts/bundle-app.sh     # release build, assembled as build/ClipKnot.app
open build/ClipKnot.app
```

A bundle is required for "launch at login". See [Installation](#-installation) for how the app is signed and installed.

To build a distributable zip and its SHA-256 checksum, run `VERSION=1.0.0 ./scripts/release.sh`. Every build is signed with the hardened runtime, so macOS does not load a library named in `DYLD_INSERT_LIBRARIES` into the app. Builds signed ad hoc or with a self-signed certificate, which includes the releases, also have to switch off library validation to load the embedded SQLCipher. Foreign code can therefore still get in through a replaced `SQLCipher.framework`. That needs no write access to the installed app: a program can copy the bundle, replace the library in the copy and start the copy. Whether such a copy can use the app's Keychain items or permissions has not been verified. With a Developer ID certificate (`CODESIGN_IDENTITY`) library validation stays on and the signature gets a secure timestamp, and with a `notarytool` keychain profile (`NOTARY_PROFILE`) the script also notarises and staples the app. See the header of the script.

| | Command | Purpose |
|---|---|---|
| 🔏 | `./scripts/create-signing-identity.sh` | Create the local code-signing certificate, once |
| 🧪 | `./scripts/test.sh` | Run the test suite |
| 🐞 | `./scripts/test-debug.sh` | Run the debug tests like CI: optimized, with all debug checks |
| 🧪 | `./scripts/test-release.sh` | Run it in an optimized build and enforce the limits on counted work (needs Xcode) |
| 🧫 | `./scripts/sandbox.sh start` | Run a throwaway copy with demo data, see [Sandbox](#-sandbox) |
| 🛡️ | `CLIPKNOT_SANDBOX_DIR=<new dir> ./scripts/check-injection.sh [--replace-framework] <bundle>` | Check whether foreign code can get into a test build, see the header of the script |
| 🎨 | `./scripts/lint.sh` | Check formatting with swift-format (`--fix` rewrites files) |
| 📏 | `./scripts/eval.sh` | Search-quality and next-paste suggestion evaluation, with `--secrets` how much of the history the secret detection finds, see [`eval/README.md`](eval/README.md) |
| ⏱️ | `CLIPKNOT_MEASURE_CONTENTION=1 ./scripts/test.sh -c release -Xswiftc -enable-testing --no-parallel --filter MaintenanceContentionMeasurement` | Measure how long searching and pinning wait during maintenance, with generated data (takes several minutes) |

---

## 🧫 Sandbox

To look at the app without touching your real data, run it as a sandbox: its own data directory, demo data (clipboard entries of every kind, snippets with variants, notes, pasteboards, templates), no Keychain and therefore no password prompts, and preferences apart from the installed app.

```bash
./scripts/sandbox.sh start --fresh   # build, reset the data, start
./scripts/sandbox.sh area 3          # select a sidebar area (1-6)
./scripts/sandbox.sh shot overview   # save a screenshot of the window to build/sandbox/shots/
./scripts/sandbox.sh stop
```

The sandbox is switched on by the environment variable `CLIPKNOT_SANDBOX_DIR` (an absolute path), which only the script sets. The sandbox app refuses to start without it, so it can never open your real data. Selecting an area needs the Accessibility permission and taking screenshots the Screen Recording permission for your terminal.

---

## 📦 Installation

ClipKnot is not notarised (there is no Apple Developer ID yet), so macOS shows a Gatekeeper warning the first time you open a downloaded copy. Two ways to install it:

### Download

1. Download `ClipKnot-<version>.zip` from the [latest release](https://github.com/JtheGunner/clipknot/releases/latest) and unzip it.
2. Move `ClipKnot.app` to `/Applications`.
3. Right-click the app and choose **Open**, then confirm **Open** in the warning dialog. You only need to do this once. If macOS offers no **Open** button, go to System Settings → Privacy & Security and choose **Open Anyway**.
4. Grant the permissions the app asks for (see [Permissions](#-permissions)).

### Homebrew

```sh
brew install --cask JtheGunner/tap/clipknot
```

The cask prints the same Gatekeeper note after the install. Remove the app with `brew uninstall --cask clipknot`. The cask `clipknot` replaces the old cask `clipkeep`; if you installed the old one, see [Upgrading from Clipkeep](#-upgrading-from-clipkeep).

> [!NOTE]
> Releases are signed with a self-signed certificate, which macOS does not trust on other Macs. That is why the first launch needs **Open**. The Keychain approval and the Accessibility and Automation grants are bound to the signing certificate and the bundle identifier, so they survive updates signed with the same certificate. They have to be granted again if a release is ever signed with another identity or the bundle identifier changes, as it did once with the rename to ClipKnot.

### From source

1. **Create a signing certificate once:** `./scripts/create-signing-identity.sh`. It makes a self-signed code-signing certificate in your login keychain and asks for your login password to trust it.
2. **Build and install:** `./scripts/bundle-app.sh`, then copy `build/ClipKnot.app` to `/Applications`. A bundle built on your own Mac has no quarantine flag, so Gatekeeper does not warn.
3. **Rebuild freely:** `bundle-app.sh` signs with that certificate automatically, so the Keychain approval and the privacy grants survive a rebuild. Without the certificate the bundle is signed ad hoc, and macOS asks again after every build.

Maintainers: see [`docs/releasing.md`](docs/releasing.md) for how a release is built and published.

---

## ⬆️ Upgrading from Clipkeep

ClipKnot was called Clipkeep in earlier releases. On the first launch it copies the clipboard history database (`~/Library/Application Support/Clipkeep/` including its write-ahead log files) to `~/Library/Application Support/ClipKnot/clipknot.db` and the database key to its new Keychain service name. The parked secrets are carried over to the new Keychain item the first time ClipKnot uses them. Preferences kept outside the database, such as whether Safari addresses are read, are carried over too; window sizes and positions are not.

The old data is never deleted or changed, so Clipkeep keeps working. Each step runs again whenever its target is missing: the database is copied again if `~/Library/Application Support/ClipKnot/` (or the `clipknot.db` in it) is removed, which replaces everything recorded in ClipKnot since the upgrade with the old Clipkeep clipboard history; the key and the parked secrets are copied again only if their ClipKnot Keychain items are removed. Remove the old app and its data yourself once you are happy with ClipKnot.

1. **Quit Clipkeep first** and turn off its "Beim Anmelden starten". While Clipkeep is running, ClipKnot refuses to migrate and the menu asks you to quit Clipkeep and start ClipKnot again. If Clipkeep still starts at login, both apps record from then on, and Clipkeep keeps writing to the old database and Keychain item, which ClipKnot no longer reads.
2. **Start ClipKnot.** The bundle identifier changed to `li.wuermli.clipknot`. The database key and the parked secrets are separate Keychain items, each approved for Clipkeep only, so macOS may ask for your Keychain password more than once. Before the first prompt ClipKnot shows a short dialog that explains why; it appears once, and only when the old database key is waiting to be copied. The Accessibility, Automation, notification and launch-at-login approvals have to be granted again.
3. **Homebrew:** once ClipKnot shows your clipboard history, run `brew uninstall --cask clipkeep` and `brew install --cask JtheGunner/tap/clipknot`. The cask `clipkeep` is replaced by `clipknot`.

> [!WARNING]
> Do not run `brew uninstall --zap --cask clipkeep` before ClipKnot has migrated. The zap removes `~/Library/Application Support/Clipkeep/`, which is where the migration copies from.

Bitwarden notes that Clipkeep created are still recognised, and files imported in Clipkeep can still be removed in the Imports area under Settings → General.

If the migration cannot finish, the menu shows a message and nothing is copied or installed:

The two key errors show a short menu line ("Recording inactive: Key does not match – details …" and "Recording inactive: Key missing – details …"). Click it to open a dialog with the full explanation and the recovery steps.

| | Menu line says | Cause and fix |
|---|---|---|
| 🔑 | Key does not match – details … (the old database cannot be opened with the key stored for ClipKnot) | A key for ClipKnot already exists but does not match the old database. In Keychain Access delete the item with service `li.wuermli.clipknot` and account `database-key`, then restart ClipKnot. |
| 🔓 | Zugriff erlauben und ClipKnot neu starten | You declined or cancelled the Keychain password prompt for the old database key. Restart ClipKnot and allow the access (preferably "Always Allow"). |
| 🚚 | Key missing – details … (the key of the old database is missing from this Mac's Keychain) | Typical after copying only the data folder to a new Mac: the key is in the login keychain of the old one, and without it the old clipboard history cannot be opened. If you still have that keychain, [copy it to the new Mac](https://support.apple.com/guide/keychain-access/copy-keychains-kyca1121/mac) and restart ClipKnot. Otherwise the only way to continue is to start fresh: remove the folder `~/Library/Application Support/Clipkeep/`. This discards the old clipboard history for good. ClipKnot never deletes it on its own, and the message keeps appearing until the folder is removed or the key is available again. |

> [!NOTE]
> Parked secrets are carried over the first time ClipKnot uses them. If the old Keychain item cannot be read, for example because you declined the Keychain prompt or the keychain is locked, ClipKnot changes nothing: the parked secrets count as unavailable, a newly copied secret is dropped instead of parked (it is never stored as plain text), and the carry-over is tried again the next time ClipKnot needs the parked secrets, at the latest on the next launch. macOS may ask for the password again then.

---

## 🔒 Privacy

- **Local only.** ClipKnot makes no network connections and uses no AI model.
- **Scripting interface, off by default.** While "Enable the scripting interface" is on, every program that runs under your macOS user account can read the non-secret clipboard history and add entries through the socket, and your shortcuts can do the same through the ClipKnot actions. Secrets are never handed out: entries marked as secret or flagged by the secret detector cannot be read or copied, and search leaves flagged entries out. In plain output, control characters are written as escapes such as `\x1B` (on a terminal, also in `get` text), so a copied entry cannot drive your terminal; JSON output uses the standard JSON string escapes. The socket is a local file (directory mode 0700, socket 0600) and is removed when the switch goes off or the app quits; the interface makes no network connection.
- **Encrypted clipboard history.** The database is SQLCipher-encrypted at `~/Library/Application Support/ClipKnot/clipknot.db`. Its key is stored in the macOS Keychain.
- **The Keychain items are not bound to this Mac.** The database key and the parked secrets are in your login keychain, protected by its password (normally your login password) and by the approval macOS asks for when another app wants to read them. According to Apple, the keychain moves along when you migrate to a new Mac. Whoever has a copy of your data with the keychain, for example from a backup, and knows that password can read the clipboard history and the parked secrets.
- **Secrets are parked.** Passwords, tokens and keys that ClipKnot recognises are stored in the Keychain; the database only holds a placeholder and a fingerprint for duplicate detection.
- **Some passwords are not recognised.** A password that reads like code, a placeholder, a path, markup or prose can be left alone, for example a passphrase of plain words. See [Secret detection: known limits](docs/secret-detection.md).
- **Optional Bitwarden transfer.** If the `bw` command-line client is installed, a parked secret can be handed to your Bitwarden vault. If it is missing and Homebrew is available, the Bitwarden section under Settings → Clipboard offers to install it.
- **Images are encrypted too, but not scanned for secrets.** Image bytes are stored in the same encrypted database, and a screenshot that shows a password or token is stored as it is; pause capture or ignore the app for sensitive work. Only the text read from an image is checked: if it looks like a secret, it is not stored or searchable. Text recognition can garble characters, so this check cannot catch every secret.
- **Stored entries are not scanned again.** Clipboard history entries and snippets are checked for secrets when they are stored. A later version that recognises more secrets does not go back over them, so a secret that an earlier version missed stays in the encrypted database until you delete the entry. A deleted snippet is removed at once. A deleted history entry is only hidden at first and is removed for good by the maintenance run after 30 days; an entry in a pasteboard is never removed this way, so take it out of all pasteboards before you delete it. "Clean up password remnants …" in the snippet settings only removes what is left behind a placeholder and replaces values in typographic quotes (`“…”`) and values behind an option whose `--` macOS replaced by a dash (`—password`, and `—user` and `—proxy-user` of `curl`); places it is not sure about stay until you clean them, also those that come in with a backup.
- **Content is never logged.** Error logs contain error descriptions only.
- **Typed text is read only if you switch it on.** [Abbreviation expansion](#-abbreviation-expansion) is off by default. While it is on, the last typed characters stay in memory, never on disk or in a log; secure input and excluded apps are not evaluated, and nothing is replaced in password fields. Password prompts that neither switch on secure input nor present themselves as password fields cannot be detected.

> [!NOTE]
> ClipKnot records everything you copy that it does not recognise as a secret. Use "pause" and the ignore rules for sensitive workflows.

---

## 🧩 Permissions

| | Permission | Why | Required |
|---|---|---|---|
| 🔑 | Keychain | Database key and parked secrets | Yes |
| 🔔 | Notifications | Tell you when a secret was moved out of the clipboard history, and confirm copy actions. Without it copying works the same, and Settings → General says that the permission is missing | Optional |
| ♿ | Accessibility | Paste into other apps, read the title of the front window as context, delete a typed abbreviation, see where safe paste replaces secrets | Optional |
| ⌨️ | Input Monitoring | Notice a typed abbreviation with abbreviation expansion switched on; hold <kbd>⌘</kbd><kbd>V</kbd> back for safe paste on macOS 27.3 | Optional |
| 🌐 | Automation (Apple Events) | Read the address of the active browser tab | Optional |

Reading Safari tab addresses is on by default and can be switched off under Settings → General; Safari cannot tell private windows apart, so their addresses are recorded too.

---

## 🏗️ Architecture

```text
 clipboard ─▶ ClipboardPoller ─▶ CapturePipeline ─▶ ContentStore ─▶ SQLCipher DB
                                   │ normalise                          ▲
                                   │ detect secrets ─▶ Keychain          │
                                   ▼                                    │
                              context (app, window, URL)      MaintenanceService
                                                          sessions · topics · ranking
 menu bar · palette · clipboard area ◀── search / browse ◀────────────┘
```

The code is split into a testable library and thin app targets:

| | Target | Role |
|---|---|---|
| 📦 | `ClipKnotCore` | Capture, storage, sessions, topics, ranking, search, import, export, evaluation |
| 🧩 | `ClipKnotUI` | SwiftUI main window: navigation model and views |
| 🖥️ | `ClipKnot` | macOS app: menu-bar item, Dock icon, main window host |
| ⌨️ | `clipknot-cli` | The `clipknot` command-line tool (product name; installed as `Contents/Helpers/clipknot`) |
| 📏 | `clipknot-eval` | Command-line evaluation harness |

---

## 🤝 Contributing

Issues and pull requests are welcome. See [`CONTRIBUTING.md`](CONTRIBUTING.md) for how to report problems, propose changes and run the project locally.

---

## 📝 Changelog

Notable changes are listed in [`CHANGELOG.md`](CHANGELOG.md).

---

## 📄 License

Released under the [MIT License](LICENSE).

---

<div align="center"><sub>Built for people who copy a lot and want to keep it to themselves.</sub></div>
