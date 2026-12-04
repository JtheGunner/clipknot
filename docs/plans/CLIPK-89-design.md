# CLIPK-89: Abbreviation expansion for snippets and templates

A typed abbreviation is replaced system-wide by a snippet or a template. Autocorrect is out of
scope.

The feature reads keystrokes of other apps. That is a privacy risk, so the boundaries below come
first and the code follows them.

## Data flow

```text
key / click -> CGEventTap (listen only) -> TextExpander -> AbbreviationDetector (memory)
                                              | match
                                              v
              text_expansions -> checks -> PasteCoordinator: back up -> checks -> backspaces
                                                     -> copy -> Command+V -> restore clipboard
```

## Privacy boundaries

- The feature is optional and **off by default**. Permissions are requested only when it is
  switched on.
- The tap is `listenOnly`: it cannot change or hold back an event.
- The tap runs only while the feature is on, at least one abbreviation is active and both
  permissions are granted. It never starts in a sandbox run.
- While `IsSecureEventInputEnabled()` is true every event is dropped and the buffer is cleared.
- Secure input keeps key presses from the tap, so it can come and go without any event. While the
  buffer is not empty, `IsSecureEventInputEnabled()` is therefore also polled every 100 ms, and
  the buffer is cleared when it is true.
- Before anything is replaced, a focused `AXSecureTextField` aborts the replacement. Without
  secure input, what is typed into such a field is still buffered and compared.
- The checks fail closed. While the app holding the keyboard focus cannot be read, nothing is
  buffered. While the focused element cannot be read, nothing is replaced. Apps that expose no
  accessibility focus therefore get no expansion.
- A password prompt that uses neither marker cannot be detected. The README and the settings say
  so.
- Typed text stays in memory, at most the longest abbreviation plus one character. It is never
  written to the database, a log or an error message.
- The buffer is cleared on a mouse click, app switch, arrow and navigation keys, Escape, Return,
  Tab, Command or Control combinations, Option+Backspace, secure input, sleep or screen lock, and
  after a typing pause of five seconds. Backspace removes one character.
- Excluded apps are never buffered. The list holds bundle identifiers, is preset with common
  terminals and password managers (removable) and always includes ClipKnot itself. Both the
  frontmost app and the app holding the keyboard focus are checked, because panels such as
  Spotlight take the keyboard without becoming frontmost. An app without a bundle identifier
  cannot be listed and is treated as excluded.

## Permissions

Input Monitoring (to read keys, `CGPreflightListenEventAccess` / `CGRequestListenEventAccess`)
and Accessibility (to send backspaces and Command+V, as for pasting). If either is missing,
nothing happens while typing: nothing is deleted and nothing is copied. The settings show the
status of both and a button to allow them. macOS may require a restart of ClipKnot after Input
Monitoring was granted.

## Decisions

### Detection

- An abbreviation has 2 to 32 characters without whitespace; punctuation is allowed; case
  matters. It is stored in Unicode NFC. The UI recommends a leading special character.
- Snippets and templates share one namespace. Two abbreviations conflict when they are equal or
  one contains the other. Saving is rejected and the message names the owner. Pasteboard and
  filter shortcuts do not count.
- The replacement starts with the last character, and only if the abbreviation is preceded by the
  start of the buffer, whitespace or punctuation.
- A truncated buffer and a dead key leave the preceding character unknown, which does not count
  as a boundary. Option combinations type characters (`@ [ {` on a Swiss layout) and do not clear
  the buffer.

### Replacement

- A snippet with several variants uses its representative text (the variant copied last), as
  plain text.
- A template without fields is replaced directly. A template with fields asks for them in the
  same form as the palette; the abbreviation is deleted only after confirming, and cancelling
  leaves the typed text. The form is not offered while a panel of another app holds the keyboard,
  because closing the form would paste into the app behind that panel.
- ClipKnot sends as many backspaces as the abbreviation has characters and pastes through
  `PasteCoordinator`. The pasteboard is written only after the last check, so an aborted
  replacement leaves it untouched. After a replacement the previous clipboard is restored. As for
  every restore, a clipboard that held concealed or secret content is then left empty.
- The checks (permissions, secure input, secure field, target app still frontmost, keyboard focus
  still in the app the abbreviation was typed in, nothing typed in the meantime) run again right
  before the backspaces. The focus check covers a panel that closes or appears without any input
  while the frontmost app stays the same.
- "Nothing typed in the meantime" does not rely on the tap alone: its callback runs on the main
  run loop, which the replacement keeps busy while it reads the pasteboard. The key and mouse
  button counters of `CGEventSource` must not have changed since the match (since the form closed
  for a template with fields), and the replacement waits 30 ms before the checks so that input
  pressed before the match was handled gets reported. A template with fields waits the same way
  before its form opens, and opens it only if nothing was typed or clicked and the target app and
  the keyboard focus are unchanged.
- Keys still go to the target app until the form has the keyboard. The counters must therefore
  also be unchanged at the moment the form window is key and ClipKnot is active. A form that never
  gets there replaces nothing.
- The template forms, also the palette's, are opened from the run loop, not from the main queue,
  so the typing pause and the app switch, sleep and lock observers keep working while one is open.
- Independently of that, nothing is read and the buffer is cleared while any modal dialog of
  ClipKnot is open (`NSApp.modalWindow`) or while ClipKnot pastes from the palette, the quick
  paste shortcuts or the paste queue. No form opens and no backspaces are sent then.
- All pastes on a pasteboard share one state. A paste that starts while another one has its copy
  on the pasteboard restores the content the other one set aside. A replacement does not start
  while a paste is under way, and deletes nothing once something else took the pasteboard.
- Sleep or screen lock gives up a replacement that is under way.
- A change of an abbreviation, also by deleting its owner or by an import, is reported by the
  database and starts or stops the tap right away.
- ClipKnot marks its own synthetic events (`eventSourceUserData`) and the tap ignores them.
- Typing or clicking between the match and the backspaces aborts the replacement. While the
  template form is open, only input into ClipKnot's own windows is allowed: a key counts as such
  while one of them has the keyboard, a mouse click when the window under it belongs to ClipKnot.
  The click location decides because a click can leave the form before the form loses the keyboard
  and before the target app is reported in front. So looking something up in another app while the
  form is open aborts as well, as soon as it is clicked or typed there.
- A cursor moved by anything else, for example by the app itself, cannot be detected; the
  backspaces then apply at its new position.

### Storage

- Migration 24 adds `text_expansions` with a unique `abbreviation` and exactly one of
  `snippet_id` or `template_id`, each unique and `ON DELETE CASCADE`.
- "Pause capture" does not affect expansion. When the snippets or templates module is off, its
  abbreviations are inactive but stay stored and reserved.
- Settings: `expansion.enabled` and `expansion.excludedApps`. If they cannot be read, the feature
  is off and switching it on is refused with a message.

### Export and backup

- Snippets and templates in `ExportDocument` get an optional `abbreviation`, without a version
  bump. The JSON export and the backup carry it, CSV is unchanged.
- An abbreviation that looks like a secret is neither exported nor imported.
- On import a colliding or invalid abbreviation is dropped and the element is imported without
  it. An abbreviation the element already has is never replaced. The import summary counts the
  abbreviations of imported elements that were not taken over.

### Code layout

- `ClipKnotCore/Expansion/`: buffer, detection, conflict check, store, settings and the
  replacement rules. Secure input, focused app, key events and the tap are behind protocols, like
  `PasteSystem`.
- `ClipKnot` target: the event tap, the backspaces, the system checks and the observers for app
  switch, sleep and lock.
- The feature is a switch in the paste section of the settings, not an `AppModule`.

## Limits

- Input methods that compose text (for example for Japanese or Chinese) are not supported.
- Abbreviations that contain a character typed with a dead key of the keyboard layout do not
  trigger.
- Apps that complete or correct text while typing can make the number of backspaces wrong.
- Apps that expose no accessibility focus get no expansion.
- A key pressed between the last check and the backspaces cannot be caught.
- Secure input that starts and ends between two polls, or while a poll is delayed (busy main
  thread, timer throttling by macOS), goes unnoticed unless an event arrives meanwhile. The
  buffer then survives, and an abbreviation begun before can be completed after it.
