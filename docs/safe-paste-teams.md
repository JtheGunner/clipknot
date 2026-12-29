# Safe paste for teams

A team decides once, in one file, how [safe paste](safe-paste.md) behaves on every computer, and can
keep a log that holds counts and never content. ClipKnot opens no network connection for either: the
file comes from device management, the log is collected by the means the team already has.

## The policy

```json
{
  "version": 1,
  "revision": "2026-10-01",
  "organisation": "Example GmbH",
  "enabled": true,
  "locked": true,
  "targets": {
    "ai-chat": { "paste": "protect", "pasteAnswer": "protect" },
    "terminal": { "paste": "protect", "pasteAnswer": "allow" }
  },
  "extraTargets": [
    { "host": "assistant.example.com", "class": "ai-chat", "tool": "Example Assistant" },
    { "app": "com.example.ide", "class": "editor" },
    { "process": "example-agent", "class": "ai-chat" }
  ],
  "exempt": [{ "host": "vault.example.com" }],
  "patterns": [
    { "label": "CUSTOMER_ID", "pattern": "\\bKD-[0-9]{8}\\b" }
  ],
  "allowedValues": [
    "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
  ],
  "original": "reason",
  "vaultLifetimeHours": 24,
  "audit": { "enabled": true, "hosts": false }
}
```

Only `version` is required. A field that is absent keeps the built-in behaviour.

| Field | Meaning |
| --- | --- |
| `version` | Always `1`. A higher number is refused |
| `revision` | Your name for this state of the file: letters, digits, `.`, `_`, `-`. Every log line carries it. Without it the log carries a hash |
| `organisation` | Shown to the user |
| `enabled` | Whether safe paste is on (default: on) |
| `locked` | The user cannot switch it off or loosen anything (default: not locked) |
| `targets` | `protect` or `allow` per target: `ai-chat`, `terminal`, `editor`, `login`, `other`; `paste` for an ordinary clip, `pasteAnswer` for an answer copied from an AI chat |
| `extraTargets` | Places the built-in list does not know, or knows as something else: one of `app` (bundle identifier or name of the `.exe`), `host` (with everything below it, optionally with a port) or `process`, and a `class` |
| `exempt` | Apps and hosts in which nothing is replaced. An exempt terminal stays exempt when an AI agent runs in it |
| `patterns` | Your own secrets, such as customer numbers. The label becomes part of the placeholder, so the AI provider sees it |
| `allowedValues` | SHA-256 of values that are no secrets, such as the key of a public test system. Never list a real secret: the hash of a short password can be guessed |
| `original` | Whether "paste original" is `allowed`, needs a `reason` from a fixed list, or is `forbidden` |
| `vaultLifetimeHours` | How long unused values are kept for the way back: 1 to 2160 (default: 168) |
| `audit` | `enabled` (default: off), `folder`, `hosts`: whether the log may name the host of a web page (default: no) |

**Own patterns** know characters, `.`, `[…]`, `\d \w \s \D \W \S`, `\b`, `^`, `$` (at each line),
groups, `|`, `* + ? {n,m}` and `(?i)` at the start; of several matches the longest wins and all of it is
replaced. Look-around and back references are refused, because they can take unlimited time. At most
50 patterns of 500 bytes, each for at least 4 characters. Should the work for one text ever get out
of hand, the rest of that text is replaced as a whole.

**With the user's settings**: under `locked` a user can add patterns and AI chats and choose stricter
values, nothing else; an AI chat a user adds never gets
less protection than the place had before. Without it the policy is a default the user can change, except for the log.

**A broken file does not switch protection off.** If the policy is no valid JSON, or a field has a
wrong value, the strictest behaviour applies: on, locked, answers with placeholders in terminals and
editors too, no originals, nothing exempt; patterns that were in force stay. ClipKnot shows which field is wrong. Unknown fields are
only reported, so look at the warnings once after each change: `"lockd": true` locks nothing.

## Roll-out

| Where | File | Notes |
| --- | --- | --- |
| macOS | `/Library/Application Support/ClipKnot/safe-paste-policy.json` | Install it as a package or by script with Jamf, Kandji, Intune or Munki. Owner `root:wheel`, file `0644`, folder `0755` |
| Windows | `%ProgramData%\ClipKnot\safe-paste-policy.json` | Install it with Intune or a group policy. Users may create files under `%ProgramData%`, so create the folder first and let only administrators write to it |
| Browser | `chrome.storage.managed` | The same JSON as the value `policy`, set for the ID of the extension |

```bash
sudo install -d -o root -g wheel -m 0755 "/Library/Application Support/ClipKnot"
sudo install -o root -g wheel -m 0644 safe-paste-policy.json "/Library/Application Support/ClipKnot/"
```

```powershell
$folder = "$env:ProgramData\ClipKnot"
New-Item -ItemType Directory -Force $folder
icacls $folder /inheritance:r /grant "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-545:(OI)(CI)RX"
Copy-Item safe-paste-policy.json $folder
```

A host should take a file only if no ordinary user can write to it. A user who is an administrator
can change any of this; so can one who quits ClipKnot. The policy guides people who mean well, it does
not hold back somebody who wants to leak a secret.

The browser extension declares this schema (`managed_schema.json`). The policy is one text, so the
file is the same on all three:

```text
{ "type": "object", "properties": { "policy": { "type": "string" } } }
```

In Chrome and Edge it is set as `3rdparty` → `extensions` → *extension ID* → `policy`, on Windows
under `Software\Policies\Google\Chrome\3rdparty\extensions\<extension ID>\policy`.

## What counts as an AI chat

- **Known apps and sites**, by exact name. A host stands for itself and everything below it;
  `claude.ai.evil.com` and `notclaude.ai` are not `claude.ai`.
- **A browser tab that cannot be read.** The page writes its own title, so a title never clears it.
- **A terminal or editor in which an agent runs**: `claude`, `codex`, `aider`, `gemini`, `opencode`,
  `goose` and others, also behind `node`, `npx`, `sudo` or `ssh host claude`.
- **Hosts nobody listed** whose first label says so (`chat.`, `ai.`, `gpt`, `llm`), a `.ai` site with
  a chat, and pages signed by a self-hosted tool such as Open WebUI. `chat.example.com` may be a chat
  between people; name it in `extraTargets` with the class `other` then.

**Cursor, Windsurf, Zed, Kiro, Trae, Antigravity and other AI editors** count as `editor`, but an answer
keeps its placeholders there as well: from outside, the AI panel cannot be told from the file next to
it. A team that prefers real values sets `pasteAnswer` of `editor` to `allow`, or, for one app only,
names it in `extraTargets` with the class `editor`.

Login pages and password managers never get placeholders, also on the sites of AI tools.

Not recognised: an agent that was started on another computer after `ssh` or inside `tmux`, unless
the window title names it; the AI side panel of a browser next to an ordinary page; AI features inside
other apps, such as VS Code, Slack, Notion or Word. Name such an app in `extraTargets` where it
matters.

## The log

One JSON object per line, only while `audit.enabled` is set:

```text
{"app":"com.openai.chat","counts":{"GITHUB_TOKEN":2},"engine":"1.0","kind":"protected","n":7,"policy":"2026-10-01","previous":"…","target":"ai-chat","time":"2026-10-01T08:15:00Z","hash":"…"}
```

`kind` is `protected`, `restored`, `withheld`, `blocked`, `original-pasted`, `disabled`, `enabled` or
`policy-changed`. `reason` is `not-a-secret`, `test-value`, `sign-in`, `tool-needs-it` or `other`; free
text would end up holding secrets. A line never holds a value, a placeholder, copied text, a window
title or the path of a page. The engine checks this itself: only labels, apps and sites
that ClipKnot or the policy lists are written, everything else as `unknown` or `OTHER`. The one exception
is a host that looks like an AI tool, such as `chat.example.com`, if `hosts` is on.

**Collecting**: point your log agent, MDM script or backup at the folder. ClipKnot sends nothing. Then
put the files together, for example with `safe-paste-engine`:

```bash
for f in logs/*.jsonl; do
  jq -Rs --arg device "$(basename "$f" .jsonl)" '{device: $device, text: .}' "$f"
done | jq -sc '{op: "report", logs: .}' | safe-paste-engine | jq -r .csv > report.csv
```

`csv` holds day (UTC), device, target, kind, label, events and secrets. An event with two labels
counts once in each of their rows. `integrityCsv` holds one row per device.

### What the log proves, and what not

`hash` is the SHA-256 of the line up to `,"hash":`, and `previous` is the hash of the line before. So
the report finds a line that was changed, removed, added or moved, and an end cut off in mid-line.

There is no key in this, so it does **not** prove:

- that the end is complete: whoever removes the last lines leaves a valid log;
- that the beginning is complete: whoever removes the first lines leaves what looks like a log whose
  old files were deleted. `from_beginning` in `integrityCsv` is `false` for both;
- that it is the original log: whoever can write the file can write a whole new one that fits;
- that everything was logged: nothing is written while ClipKnot is not running, or for a secret it did
  not recognise.

An **anchor** closes the first three for everything before it: note the last hash of a device
(`last_hash` in `integrityCsv`) where its user cannot change it, for example with each collection, and
give it to the next report as `anchors: {"mac-017": "<hash>"}`. The log has to hold that
line or go on right behind it. If it does neither, or there is no log of the device at all, the device
is reported as not intact.

### Data protection

The log holds no content, but it is about the work of a person as soon as a device belongs to one:
time, app and counts. Under the GDPR that is personal data. Decide on purpose, access and how long it
is kept, tell the people concerned, and in Germany involve the works council first (§ 87 (1) no. 6
BetrVG). A report per team instead of per device often serves the purpose; give several logs the name
of the team only after checking them, because the check needs each log on its own. `hosts` stays off
unless you need it. This is a description, not legal advice.

## Promises that stay

Policy and log change nothing about what the [README](../README.md) says: no network connection, no
account, no AI model, no telemetry. The policy is only read, the log is only written to a local folder,
and both exist only where a team puts them. Without a policy file everything stays the choice of the
user, and safe paste stays off until the user switches it on.
