# Safe paste in the browser

The extension in [`extension/`](../extension) does in the browser what [safe paste](safe-paste.md)
does on the Mac: a secret that is pasted into an AI chat becomes a placeholder, and the real value
comes back when the answer is copied. It works in Chrome, Edge and other Chromium browsers from
version 119, and in Firefox from version 128. It makes no network connection and has no account.

## Load it

```bash
./scripts/build-safe-paste-wasm.sh          # the engine, about 5 minutes; see the script for its needs
node extension/tools/build.mjs dist         # dist/chrome and dist/firefox
```

- **Chrome, Edge**: `chrome://extensions`, switch on *Developer mode*, *Load unpacked*, choose
  `dist/chrome`. For development, `extension/` itself can be loaded as well.
- **Firefox**: `about:debugging#/runtime/this-firefox`, *Load Temporary Add-on*, choose
  `dist/firefox/manifest.json`. Firefox asks for access to the sites: allow it in `about:addons`.

## What it does

| In an AI chat | Result |
| --- | --- |
| Paste, or drop text | Placeholders are inserted, and undo works. Formatting is kept only if no flavour holds a secret |
| Text file (paste, drop, file dialog) | One with secrets waits: attach a protected copy, attach the original, or neither |
| Image, PDF, archive | Goes through, with the remark that it was not checked |
| Type a secret | A notice offers to replace it. Enter and the send button wait until the text is checked |
| Copy, cut, the site's own copy button | The clipboard gets the real values. A link to an unknown host does not |
| Paste a restored answer again | The same placeholders as before |
| Login fields (`type=password`, `autocomplete=username`, …) | Left alone, so that a login works |

**Fail closed**: while the engine loads, a paste waits. If the engine does not run, or a text cannot be
made safe, nothing is inserted and a notice says why. A crashed engine is started again with the
vault it had.

**Sites**: [`shared/sites.js`](../extension/shared/sites.js) lists them. *Protect this site* in the
popup adds any other, such as a self-hosted Open WebUI. Not in the list are app builders with a form
for secrets of their own (Replit, Lovable, Bolt), and chats inside a larger site
(`github.com/copilot`), because the permission would cover all of that site.

**Popup**: on and off, counts of today, labels of the last secrets, *Paste original once* (this tab, one
minute), *Forget all values*, and as options: explain the placeholders to the AI once per conversation,
keep values after closing the browser, keep a log.

## How it is built

```text
page world        content/page-hook.js      the site's calls of navigator.clipboard
                       │ text the page wrote, protected text
extension world   content/guard.js          holds paste, drop, files, Enter, send; notices
                       │ messages
service worker    background/core.js        policy, settings, vault, counts, log
                       │ messages
offscreen page    background/engine-host.js the engine (WebAssembly) and the clipboard
```

In Firefox the background page does the work of the last two.

- **Real values never come back to the page.** The offscreen document writes the clipboard; the
  content script learns only how many values it put in. A page that breaks out of its own world finds
  neither the vault nor a way to ask for it: storage is closed to content scripts, and the engine
  answers the service worker alone.
- **The vault** is in `chrome.storage.session`: in memory, gone when the browser is closed. It is stored
  before a placeholder is handed out. With *Keep values* it is also in the browser profile, **not
  encrypted**; a locked policy rules that out.
- **Half-typed text** is checked with a copy of the vault that is thrown away.

| Permission | Why |
| --- | --- |
| The listed sites | To hold what is pasted there. Other sites get no script |
| `clipboardWrite`, `offscreen` | To put the real values into the clipboard |
| `storage` | Settings, counts, vault |
| `scripting`, optional access to further sites | *Protect this site* |
| `activeTab` | To show in the popup which site is open |

There is no permission to read the clipboard, and none for the network.

## A hostile page

A chat page is not trusted: it may be hijacked, or show an answer that carries out somebody else's
instruction.

- It cannot see the original: the extension listens before any script of the page and stops the event.
- It cannot have values restored by itself: that needs a real click or key press (`userActivation`). It
  can use a real click to put a restored text into the **clipboard**. The value then leaves only if
  the page can also read the clipboard, or if the person pastes it somewhere.
- **Reading the clipboard** needs a permission that the browser asks for. If the site has it, the
  extension leaves placeholders in the clipboard and asks before it puts in real values. The page's own
  reading (`readText`, `read`) returns protected text; a hostile page can get around that hook, for
  whatever else is in the clipboard. Do not give the permission to a chat: *Site settings →
  Clipboard → Block*.
- It cannot try out guesses: whether a text is a *known* secret shows only when a message is sent or the
  clipboard is read, once per click or key press.
- A page that holds both the placeholder and the person's trust can still ask them to paste the
  answer into its own password field. No tool prevents that.

## For teams

The policy of [safe paste for teams](safe-paste-teams.md) is one text in `chrome.storage.managed` under
the name `policy`. Example for Chrome on Linux, `/etc/opt/chrome/policies/managed/safe-paste.json`:

```json
{
  "ExtensionSettings": {
    "<extension ID>": {
      "installation_mode": "force_installed",
      "update_url": "https://clients2.google.com/service/update2/crx"
    }
  },
  "3rdparty": {
    "extensions": {
      "<extension ID>": { "policy": "{\"version\":1,\"organisation\":\"Example GmbH\",\"locked\":true}" }
    }
  }
}
```

- A broken policy protects as strictly as possible, and the popup names the wrong field.
- With `"original": "reason"` the popup asks for a reason before *Paste original once*. The notices then
  offer no original.
- A host in `extraTargets` is only covered once the extension has access to it: the browser lets no
  policy grant that, so the person presses *Protect this site* there once.
- The log is in the browser, and *Export log* in the popup saves it as the `.jsonl` file that `report` reads.
  `audit.folder` has no effect: an extension cannot write to a folder.
- An extension can be switched off by whoever may switch off extensions; `force_installed` prevents it.
  In a private window it runs only if that is allowed.

## Not covered

- Secrets in images, PDF, Office files and archives; text files over 4 MB are held back.
- Files a page opens with `showOpenFilePicker`, and whole folders dropped onto it.
- What a page reads from other sources, such as a connected drive or repository.
- The AI panel of the browser itself (Copilot in Edge, Gemini in Chrome) and other extensions.
- Text a secret hides in that the engine does not recognise.
- A closed shadow root: paste is protected there, but typed text cannot be read.
- A secret that is split over two messages.

## Tests

```bash
cd extension/test && npm install && npm test
```

The engine is compared with the native build by the build script (`NATIVE=…`). The browser tests
run Chromium with the extension against pages that stand in for the sites under their real host
names: a `textarea`, a React field, `contenteditable`, ProseMirror and
Lexical. They check what the server of the page would have received.

**The real sites are not part of the tests**, and Firefox was only checked with `addons-linter`. Before a release, try on each
site: paste a test key, undo, send, copy the answer with the site's button and with the keyboard, drop
an `.env`.
