# Manual end-to-end checklist

Automated tests cover the core library. These checks need the real app, real macOS permission
dialogs or a real Bitwarden vault, so they are done by hand before a release.

Which steps a robot could take over is listed in [`e2e-robot.md`](e2e-robot.md). After changing a step
here, run `./scripts/e2e-steps.py`.

Menu and dialog labels are quoted as they appear in the English UI; the German texts are in `Resources/Localization/Localizable.xcstrings`.

## How to run

1. Build the bundle: `./scripts/bundle-app.sh`, then `open build/ClipKnot.app`.
2. Use a test Mac user or accept that the clipboard history will contain your test copies.
3. For permission checks, reset the app's grants first: `tccutil reset All li.wuermli.clipknot`.
4. Tick each box; write down any deviation as its own issue and link it here.

A bundle signed ad hoc (the default of `bundle-app.sh`) gets a new signature with every build.
macOS then treats each build as a different app: the Keychain approval and the Accessibility and
Automation grants have to be given again after a rebuild.

Record the macOS version, the app version and the date next to each run.

## 1. First launch and permissions

- [ ] The menu bar icon and the Dock icon appear, and no window opens at launch (also not when the app is started at login).
- [ ] The app has its own menu bar (ClipKnot, Edit, Display, Window) while it is active.
- [ ] The menu bar icon is the ClipKnot logo and reads well in a light and a dark menu bar (it is a template image, so macOS tints it).
- [ ] `build/ClipKnot.app` shows the ClipKnot icon in Finder and Launchpad, and in the dialogs and notifications the app shows.
- [ ] The first launch of a fresh install shows no Keychain prompt, because the app created the key itself. After a rebuild with a different signature the prompt appears once; "Always allow" stops it for that build.
- [ ] The menu bar menu has exactly these entries, each with an icon: Open clipboard, Open snippets, New note, Show all notes, Pause capturing/Resume capturing, Settings, Quit ClipKnot. Status lines (a capture problem, the clipboard access hint) appear above the quit entry only while they apply.
- [ ] Settings > General > "Launch at login" toggles; after a re-login the app starts.
- [ ] Settings > General > System permissions > Window titles (Accessibility): "Allow …" shows the system prompt on the first click and opens Settings on later clicks. Afterwards the row reads "Allowed".
- [ ] Settings > General > System permissions > Browser addresses (Automation) asks for each running browser; after a denial the button opens the Automation pane.
- [ ] Denying every optional permission still records copies (without window title or address).

## 1a. Language

- [ ] On a Mac whose system language is German, a fresh install shows the window, menus, settings, palette, dialogs and notifications in German; with the system language English, in English; with any other system language (for example French), in English.
- [ ] Settings > General > Language offers "System", "Deutsch" and "English". Choosing another language shows "Restart ClipKnot to apply the language." with "Restart now"; nothing changes until then. Choosing the language the app already runs in removes the hint.
- [ ] "Restart now" asks about unsaved work first, then quits and starts one new ClipKnot (never two at once); afterwards every visible text is in the chosen language and the choice survives another quit and start.
- [ ] In both languages, no text is cut off in the sidebar, the table headers, the settings panes, the palette and the dialogs; relative dates ("3 h ago" / "vor 3 Std.") and counts ("1 entry" / "1 Eintrag", "2 entries" / "2 Einträge") follow the language and its plural rules.
- [ ] The Shortcuts app lists the four ClipKnot actions and their parameters in the app language.
- [ ] Rows written before the language was changed (topic reasons, session names) keep their text; nothing breaks when they are shown.

## 1b. Main window

- [ ] Clicking the Dock icon opens the main window with a sidebar (Clipboard, Snippets, Notes, Pasteboards, Templates, Settings) and a placeholder for the selected area. "Open clipboard", "Open snippets", "Show all notes" and "Settings" in the menu bar menu open the window on the matching area.
- [ ] Clipboard, Snippets, Notes, Pasteboards and Templates share one layout: the sidebar with the areas on the far left, the list on top over the full width of the rest, the detail below, and a horizontal divider between them. On a first start (no stored height) the list of Clipboard and Snippets takes about 45 % of the window height, the other areas a smaller fixed height. Drag the divider in each area: the list height stays between a minimum and a maximum, the detail keeps a minimum height, and each area remembers its own height after a restart. Making the window short never pushes the detail out of view.
- [ ] Walk through all six areas: hints, counts and secondary lines use the same small size, notes the same medium size, block titles the same bold size, code the same monospaced font; editors and cards (snippet text, template text, import and clipboard detail cards) share one corner radius; the Settings form sits on the same background as the other areas.
- [ ] Snippets, Notes, Pasteboards and Templates show their list as a table with the same row height, a leading symbol, tile or dot, rounded selection and a quiet header; Clipboard is the same table with its day headings ("Today", …) as lines of their own that cannot be selected. Sort a column in Snippets and change a column width, then restart: both are kept. Each row's icon buttons (rename, delete, window) still work and the Delete key and the context menu act on the right row.
- [ ] Opening the window right after launch shows "Opening the database …" until the database is open (for example while the Keychain prompt is up), then the area.
- [ ] Each Clipboard row has the type icon, swatch or thumbnail, the title with a line under it (characters of a text, hex value of a colour, pixel size of an image once its thumbnail shows, then "pinned", "marked" and "Secret" when they apply), and the columns Entity (the repo, ticket or domain found in the content, "+N" when there are more, empty for plain text) and Copied. The table header looks like the one of the Snippets. The date reads like "02.12.2026 13:35" without a comma and follows the region and 12/24-hour settings of macOS (change them in System Settings > General > Language & Region and check that the dates follow). Pin and star an entry: the line under its title shows it. Scroll to the end of the list: more days still load.
- [ ] If the database cannot be opened, the window shows "Clipboard unavailable" with the same problem text the menu bar menu shows.
- [ ] The sidebar reaches the top of the window and contains the close, minimise and zoom buttons; its corners follow the window's, like in System Settings.
- [ ] The window title shows the selected area's name; the sidebar can be hidden and shown with the toolbar button and with Display → Show or hide the sidebar.
- [ ] ⌘1 to ⌘6 select the areas in sidebar order; ⌘, selects Settings.
- [ ] Closing the window (red button, ⌘W) keeps the app running: the menu bar icon stays and a new copy is still recorded.
- [ ] A click on the Dock icon brings the open window forward; "Open clipboard" in the menu bar menu does the same; there is never a second main window.
- [ ] A window minimised into the Dock comes back with a click on the Dock icon and with any area entry of the menu bar menu.
- [ ] After quitting and starting again the window opens on the same area, with the same size and position.
- [ ] Background operation: the app starts without a Dock icon (also when started at login) and no window. Opening the window from the menu bar menu makes the Dock icon and the application menu appear and the window takes focus; ⌘1 to ⌘6, ⌘, and ⌘W work. Closing the window (red button or ⌘W) removes the Dock icon, the menu bar icon stays and a new copy is still recorded.
- [ ] Settings → About (last item): icon, name, version and build; "Copy" puts app version, macOS version and processor on the clipboard; each link opens in the browser; "Show …" opens both license texts and <kbd>Esc</kbd> closes the sheet; Tab reaches the buttons and links, VoiceOver reads them. "About ClipKnot" in the app menu opens the pane, also with the window closed. In German the pane reads "Über".
- [ ] ⌘Q with the window open closes only the window (the app menu entry reads "Close Window"); the Dock icon goes and capture keeps running. With the window closed ⌘Q does nothing.
- [ ] "Quit ClipKnot" in the menu bar menu ends the app; no process remains and the Dock icon is gone. A window minimised into the Dock keeps the Dock icon until it is closed.

- [ ] Title on a cold window: close the main window (red button), then open it from the menu bar menu with "Open clipboard" (title "Clipboard"), "Open snippets" ("Snippets"), "Show all notes" ("Notes") and "Settings" ("Settings"). The title is right at once, never "Untitled". For Templates and Pasteboards, select the area in the sidebar, close the window and reopen it from the menu bar menu: it reopens on that area with its title. Import is a section of the Settings area, so it shows "Settings". Switching areas in the sidebar still changes the title.
- [ ] Switching areas: going back to an area already visited shows it at once, with its scroll position kept; the toolbar follows just after the content and looks as before.
- [ ] Type into a note and into a snippet comment and switch the area at once (⌘1 to ⌘6): both texts are saved.
- [ ] Click Edit on a snippet, change its text and switch the area (⌘1 to ⌘6), press ⌘S and Esc there, then come back: the edit is still open with the typed text and nothing was saved. Close and reopen the main window: the same. Quit ClipKnot with the edit open: it asks before discarding "1 snippet text"; with the text unchanged it does not ask.
- [ ] Switch by keyboard (⌘1 to ⌘6, ⌘[, ⌘]) while a sheet, dialog or help popover is open: nothing stays open or reappears later, and the Bitwarden password field is empty again.
- [ ] After switching, Delete, ⌘F, ⌘S and ⌘⇧C act on the shown area only, and hovering shows no tooltip of a hidden area.
- [ ] Visit every area, then press <kbd>Tab</kbd> and <kbd>⇧</kbd><kbd>Tab</kbd> many times (<kbd>⌃</kbd><kbd>Tab</kbd> out of a text editor), also with keyboard navigation switched on in the system settings: the focus stays in the sidebar, the toolbar and the shown area. Typing, <kbd>Space</kbd> and <kbd>Delete</kbd> never change something in another area.
- [ ] After visiting every area the window can still be made as small as before and resizes smoothly. A module switched off and on again leaves the sidebar and returns.

## 1c. Templates area

- [ ] The Templates area opens from the sidebar (⌘5); there is no separate templates window any more.
- [ ] The list shows the templates by name; with none stored it reads "No templates". Selecting one fills name and text; "New template" (plus in the toolbar) turns to the new template.
- [ ] Unsaved text is kept: change name and text of a template, click another row or "New template" and come back: both are as you left them, also after switching areas or closing the window. The same holds for a half written new template. While the text differs from the stored one, "Discard" stands next to "Save" and the row has the line "Not saved"; both go after "Save", after "Discard" (which shows the stored template again) and after undoing the change by hand. The palette keeps offering the stored text until "Save".
- [ ] "Save" (<kbd>⌘</kbd><kbd>S</kbd>) adds a new template or updates the selected one; an empty or too long name or text shows the problem in red and keeps what was typed.
- [ ] The trash button asks "Delete template?" and removes the template only after "Delete"; "Cancel" keeps it.
- [ ] Snippet detail: below the table the buttons stand on top, the code on the left (syntax status and variant menu above it) and an info column on the right with the cards "Details" (Created, Last used, Frequency, Origin, App), "Classification" (Language, Topic, Suggestions, Automatic) and "Comment". The code card takes the free height instead of a fixed one and scrolls; the gap to the bottom equals the gap to the sides. Drag the divider between the parts: the width is remembered. In a narrow and a wide window nothing is cut off. Changing the language or topic, the syntax status, the variants, Edit, saving a comment and the notices work as before.
- [ ] Note colours: Settings > Notes > Note colours lists the colours you created; "Add colour" adds one (up to 12, then the button is off), the colour well and the name field change it, the trash button deletes it. The new colour is in the colour menu (paint palette button) of a note after the five built-in ones, under its name ("Custom colour" when the name is empty); choosing it paints the note window and the dot in the notes list. A dark colour shows the orange hint about poor readability. Restart: the colours and the notes that use them are kept. Existing notes keep their colour. Recolour or delete a colour while a note with it is open: the note window follows at once. An export or backup writes a note with a custom colour as yellow (the colour is defined on this Mac only). After deleting a colour its notes show yellow; new notes still cycle through the five built-in colours only.
- [ ] Hover shape: in the palette and in every list the hover is as wide and as rounded as the selection, on both sides; a day header of the clipboard list gets no hover; in the light palette hover and keyboard selection are easy to tell apart.
- [ ] Palette hover: in every palette view (clipboard, suggestions, snippets, templates, queue) the row under the mouse pointer is softly highlighted, never more than one row. The highlight leaves with the pointer, follows the row under a resting pointer while scrolling, searching or switching the view, and shows in light and dark mode. The keyboard selection does not move with the mouse, <kbd>Return</kbd> still runs the selected entry, and the larger image preview still appears beside the palette.
- [ ] List hover: in every list of the main window (clipboard, snippets, templates, pasteboards, notes) the whole row under the mouse pointer is softly highlighted, never more than one row per list, in the same look as in the palette. The highlight leaves with the pointer and follows the row under a resting pointer while scrolling, sorting or filtering. It does not change the selection; click, double click, the context menu and the buttons inside a row work as before.
- [ ] Templates saved here show up in the palette (<kbd>Tab</kbd> to the templates view); <kbd>Return</kbd> opens the form: one input per field, the first text field has the focus, <kbd>Tab</kbd> moves on, a choice field is a pop-up, a date field a date picker, a clipboard field is pre-filled (empty when the clipboard holds a secret), "Insert" pastes the result and "Cancel" or <kbd>Esc</kbd> pastes nothing.

## 1d. Settings area

- [ ] "Settings" in the menu bar menu and ⌘, open the main window on Settings. There is no separate appearance window; limits, retention, permissions, exceptions, the queue and Bitwarden are not in the menu bar menu.
- [ ] The Settings area has its own list on the left with General, Clipboard, Snippets, Notes, Pasteboards and Templates. General shows Launch, Notifications, "Palette, shortcuts and filters", Display, System permissions, Scripting interface, Import text file, Imports, Export and Import backup; Clipboard shows Pasting, Capture, Retention, Ignore, Secrets and Bitwarden. Each pane starts at its top.
- [ ] Select a pane, switch to another area and back, then quit and start again: the same pane is selected. On a fresh install it is General.
- [ ] Snippets, Notes, Pasteboards and Templates start with the module's switch. Switched off, the pane stays in the list and its other options are greyed out (Snippets: automatic capture and backfill; Notes: Note colours, also the colour wells and name fields); switched on again they show their earlier values.
- [ ] After updating from a version with the single settings page, every setting shows the value it had before.
- [ ] With the window at its smallest size and the main sidebar at its widest, every settings pane scrolls and its buttons stay usable.
- [ ] Every switch and picker takes effect at once and survives a restart: Pause recording, Launch at login, Restore the clipboard after pasting, Suggest the next paste, Sequence mode, the capture limits, Recognise text in images, Capture snippets automatically, Read Safari context (private windows cannot be detected). A setting that cannot be saved shows a red line at the top.
- [ ] Retention: choosing a period that would delete entries asks first ("N Entries …"); "Cancel" leaves the picker on the old period; "Clean up" saves it and the question does not come again for that period. A period that deletes nothing is saved without asking.
- [ ] System permissions: the Accessibility and Automation rows show "Allowed" or a button that asks; the rows update when the app comes back to the front after changing the permission in System Settings.
- [ ] Secrets: a secret exception is listed with its label; the minus button removes the exception and the clipboard history entry stays. Without exceptions the list says "No exceptions".
- [ ] Input labels: "Content rule" (Ignore) and "Text that is not a secret" (Secrets) stand above their fields, the placeholder ("e.g. ^internal-", "Enter text") shows inside, typing starts at the left edge, and a click anywhere on the capsule, also on its margin, places the cursor. In the template form of the palette each text field has its name as the label in front and, while empty, as the placeholder inside.
- [ ] Display: mode, accent colour, text size and row density change the palette at once; "Reset" restores the defaults and is greyed out on the defaults. The main window itself keeps the system look.
- [ ] The Settings area follows changes made elsewhere (for example the sequence mode count from copying) within a couple of seconds, without losing a text being typed in "Content rule" (Clipboard).

## 1e. Filter editor

- [ ] Settings > General > "Manage filters …" opens the filter window; the list shows the group "Built-in" with the built-in filters and, once saved, your own groups; the search field narrows the list by name or shortcut.
- [ ] Selecting a built-in filter shows its step read-only; "Copy as custom filter" starts a new filter from it.
- [ ] Adding steps (built-in, Prefix, Suffix, Replace) and reordering them with the arrows changes "After" at once; the "Before" text can be edited.
- [ ] "Save" (<kbd>⌘</kbd><kbd>S</kbd>) stores the filter; an empty name, no steps or an empty "Find" text shows the problem in red and keeps the input; the delete button asks "Delete filter?".
- [ ] A shortcut that another filter or a built-in filter (for example "lowercase") uses turns red while typing and is refused on save, naming the holder.
- [ ] "Export …" saves a JSON file; "Import …" of that file on a clean database adds the filters again. A text file, a JSON file of another kind, a file with a taken shortcut or a broken filter is rejected with a red message and adds nothing.
- [ ] After a restart the filters are still there, and <kbd>⌥</kbd><kbd>Return</kbd> in the palette lists them below the built-in filters and pastes the entry through the chosen one.
- [ ] Open the filter window and close the main window: the filter window stays in front with the keyboard focus, and the Dock icon and the application menu stay, also while the filter window is minimised. ⌘Q does not end the app and leaves the filter window open. Closing the filter window removes the Dock icon. The same holds for the window behind Settings > General > "Shortcuts …" (it cannot be minimised). With no window open, the palette, a floating note and a notice show no Dock icon.

## 1f. Scriptable interface

Run these with the bundle from `./scripts/bundle-app.sh`; the helper is `build/ClipKnot.app/Contents/Helpers/clipknot` (below `clipknot`).

- [ ] The bundle contains an executable `Contents/Helpers/clipknot`.
- [ ] Settings > General > Scripting interface: "Enable the scripting interface" is off on a fresh install. With it off, `clipknot filters` prints a message on standard error and exits with 3 (`echo $?`), and there is no `~/Library/Application Support/ClipKnot/run/clipknot.sock`.
- [ ] Switch it on: the socket appears, the `run` directory has mode 0700 and the socket 0600 (`ls -ld`, `ls -l`).
- [ ] `clipknot search <word from a recent copy>` lists the entry as `id`, kind, date and preview separated by tabs; `--limit 1` and `--kind text` narrow the list; `--json` prints JSON that `jq` can read.
- [ ] `clipknot get <id>` prints the entry's text; `clipknot get <id> > file` reproduces it byte for byte; `--filter` with a name from `clipknot filters` applies that filter.
- [ ] `echo hello | clipknot add --stdin` prints `added <id>`; running it again prints `duplicate <id>` with the same id. The entry shows up in the clipboard area.
- [ ] `clipknot copy <id>` prints `copied`; <kbd>⌘</kbd><kbd>V</kbd> in a text editor pastes that text, and the clipboard history does not gain a duplicate of the entry.
- [ ] A secret (copy a token) is listed by `search` with its placeholder text only; `clipknot get <id>` and `clipknot copy <id>` for it print an error and exit with 1.
- [ ] A text with control characters (for example `printf 'a\033[31mb' | clipknot add --stdin`, then `clipknot get <id>` and `clipknot search` in the terminal) is shown with `\x1B` instead of changing the terminal's colour.
- [ ] A bad command line (`clipknot`, `clipknot get abc`) prints the usage and exits with 2.
- [ ] Switching the toggle off removes the socket file at once and `clipknot filters` exits with 3; switching it on again restores it.
- [ ] Quitting the app (⌘Q) while the switch is on removes the socket file, and `clipknot filters` exits with 3. After a restart with the switch still on, the socket is back.

## 1g. Actions in the Shortcuts app

Needs a bundle built with Xcode installed, copied to `/Applications` and opened once, so macOS registers its actions. Check once with a local build and once with a release from GitHub.

- [ ] The bundle contains `Contents/Resources/Metadata.appintents`.
- [ ] The Shortcuts app (Shortcuts) lists four ClipKnot actions: "Search the clipboard", "Read entry", "Add entry" and "Copy entry", with German parameter names.
- [ ] With "Enable the scripting interface" off, each of the four actions fails with the message that the interface is switched off, and nothing is added or copied.
- [ ] Switch it on. "Search the clipboard" returns entries whose "ID", "Art", "Copied on" and "Preview" can be used in later actions; the maximum count defaults to 20 and cannot exceed 100.
- [ ] "Read entry" with an ID from the search returns the text; with a filter name it returns the filtered text; a filter name spelled differently fails.
- [ ] "Add entry" returns an ID; the same text again returns the same ID. The entry shows up in the clipboard area.
- [ ] "Copy entry" puts the text on the clipboard without adding a duplicate to the history.
- [ ] A secret is listed with its placeholder only; reading and copying it fail. No error message shows the input, the search text or the filter name.
- [ ] Adding a secret, or adding while capture is paused, fails with a German message that does not show the text.
- [ ] Quit ClipKnot and run a shortcut: the action succeeds, ClipKnot runs afterwards with its menu bar icon and without a window, and a new copy is captured.
- [ ] After quitting ClipKnot again, `clipknot filters` still exits with 3.

## 1h. Hardened runtime

Automated checks only cover an ad hoc signed sandbox. Run these once with a build signed with the real release identity, as an update over an installed release signed with the same identity.

- [ ] `codesign --display --verbose=2` shows `runtime` in the flags of `ClipKnot.app` and of `Contents/Helpers/clipknot`.
- [ ] The app starts, the clipboard history opens and `clipknot filters` answers while the script interface is on.
- [ ] The database key and a parked secret are read from the Keychain. Write down every prompt that appears.
- [ ] A copy from Safari and from another supported browser records the address of the tab, after the Automation prompt on a fresh grant.
- [ ] <kbd>Return</kbd> in the palette pastes into the app in front (Accessibility). Write down whether the grant had to be given again.
- [ ] Bitwarden: unlocking, transferring a parked secret to a test vault and locking work.
- [ ] Notifications appear for a parked secret (with "Kein Secret") and for a copy.
- [ ] "Beim Anmelden starten" can be switched on and off, and the app starts after a re-login.
- [ ] The global hotkeys open the palette, and the actions run in the Shortcuts app.
- [ ] Unverified so far: can a copy of the app outside `/Applications` with a replaced `SQLCipher.framework` read the Keychain items, or use the Accessibility and Automation grants, with or without a prompt? Use test data only and write down the answer.

## 2. Clipboard access (macOS 15.4 and later)

Settings → Privacy & Security → Paste from Other Apps → ClipKnot. Only macOS versions that offer this setting can run this section; if it is missing, note the macOS version and skip the section.

- [ ] "Allow": copies are recorded, no hint in the menu or in the Settings area.
- [ ] "Ask": the menu and the Settings area (General > System permissions) show the hint about the per-read question; copying still works or the hint explains why not.
- [ ] "Deny": the menu and the Settings area show the "Clipboard: reading is denied" hint; clicking it opens System Settings (in the menu it opens Settings > General, also when another settings pane was selected last).
- [ ] Switching the setting back to "Allow" removes the hint the next time the menu opens and the area refreshes.

## 3. Capture

- [ ] Copying text from Safari, Chrome, a terminal and an editor creates entries with the right source app.
- [ ] Window title and address are recorded where the permissions are granted.
- [ ] "Pause capturing" in the menu or the switch "Pause recording" under Settings > General stops capture, the menu bar logo is dimmed (also when switched in the area), "Resume capturing" resumes it and the logo is back to full strength.
- [ ] Settings > Snippets > "Capture snippets automatically" is on by default. With it on, copying a shell command, a SQL statement, a YAML block or several lines of code in a common programming language (for example a PHP method with `$this->name`) adds a snippet in that language (secrets shown as placeholders, never the value); a single line of PHP, a CSS rule, JSON, prose, a URL or a log adds none; with it off, or while capture is paused, nothing is added. The choice survives a restart.
- [ ] Copying `ls -la /tmp/a/`, then `ls -la /tmp/b/ 2>/dev/null` gives one snippet, not two: the palette shows `ls -la /tmp/b/ 2>/dev/null` with a count of 2×, and searching `/a/` or `/b/` finds that one snippet. Copying `ls -l /tmp/a/` (other flags) adds a separate snippet. After removing the merged snippet with <kbd>⌘</kbd><kbd>⌫</kbd>, copying either text does not bring it back. Snippets collected by an earlier version that differ only in such values appear merged after the first start.
- [ ] Settings > Snippets > "Adopt snippets from the clipboard …" asks for confirmation first; "Cancel" changes nothing. After "Adopt" the row shows a spinner and "Adopting snippets …" until a line reports how many entries were checked and how many snippets were added (counts only, no text). Parked secrets are not taken over, a snippet removed in the palette does not come back, and running it a second time reports 0 new snippets without raising any snippet's count. The clipboard history itself is unchanged. An edited snippet keeps its text: copy `ls -lh /tmp/a/`, change the text of the new snippet to `ls -lh /tmp/edited/` and adopt; the list and the palette still show `ls -lh /tmp/edited/`, `ls -lh /tmp/a/` is its second variant with a count of 0, and searching `/tmp/a/` finds the snippet. Copying `ls -lh /tmp/a/` again shows that text.
- [ ] Adding a snippet by hand with the text `DB_PASSWORD="Fake0 pass phrase" ./run.sh` stores `DB_PASSWORD="<VALUE>" ./run.sh`; no part of the value shows in the list, the detail or the search. Type the text by hand, do not paste it: the quotes have to stay straight.
- [ ] Settings > Snippets > "Clean up password remnants …" with no affected snippet reports "No remnants found." With a snippet from an earlier version such as `DB_PASSWORD="<VALUE> pass phrase"` it first asks, naming the number of affected snippets and that this cannot be undone; "Cancel" changes nothing, "Clean up" leaves `DB_PASSWORD="<VALUE>"`, deletes no snippet and reports the number cleaned. It also turns `DB_PASSWORD=“Fake0 pass phrase”` into `DB_PASSWORD=“<VALUE>”`.
- [ ] Unclear password remnants: import a backup with the snippets `DB_PASSWORD=<VALUE> battery staple” ./run.sh`, `X_TOKEN=<TOKEN> battery horses’ ./other --flag` and `ls -la /tmp` with the comment `password=<VALUE> before the users’ login`. The import result shows an orange warning that names 3 snippets and points to the cleanup; the texts are unchanged. Settings > Snippets > "Clean up password remnants …" opens a sheet with one row per place: title, where it is, and the text with the part that would be removed marked, in light and dark appearance. Every row is on "Keep". "Cancel" and <kbd>Esc</kbd> change nothing and the result line names 3 open places. Open it again, set one row to "Clean up" and choose "Apply": only that text loses the marked part, the result line says 1 cleaned and 2 open, and the next run shows the other two. With a snippet `DB_PASSWORD="<VALUE> pass phrase"` as well, the question comes first; "Clean up" is followed by the sheet, "Cancel" ends without it.
- [ ] Settings > Clipboard > Ignore > "Ignore app …" lists the running apps; choosing one stops recording from it and the app appears in the list; its minus button resumes.
- [ ] A content rule typed into "Content rule" and added skips matching copies; an invalid pattern shows "The regular expression is invalid." and the field keeps its text; the minus button removes a rule.
- [ ] Settings > Clipboard > Capture > "Trim whitespace at the edges" is on by default. With it on, copying `  text  ` stores `text`; switch it off and copy `  other  `: the entry keeps its spaces. Copying the same text twice gives one entry with a count of 2× in both modes. The choice survives a restart.
- [ ] Settings > Clipboard > Capture > "Minimum length" offers 1, 2, 5 and 10 characters (2 by default). After choosing 5, copying `abcd` records nothing and `abcde` is recorded; the choice survives a restart.
- [ ] Settings > Clipboard > Capture > "Maximum length" offers 10 000, 100 000 and 1 000 000 characters (1 000 000 by default). After choosing 10 000, a copy of more than 10 000 characters is not recorded and one of exactly 10 000 is; the choice survives a restart.
- [ ] With "Minimum length" raised to 10, copying a token shorter than that which is detected as a secret is still handled as a secret ("Secret secured"), not dropped silently.
- [ ] Large copies: copy a text of several million characters, then an image of 50 MB or more (for example a large photo opened in Preview), and right after each copy scroll a list and type into the search field of ClipKnot. The window may pause briefly while the copy is read, then it reacts as before; nothing typed is lost and the app does not quit. Both copies are over the default limits and are not recorded; a short text copied afterwards appears exactly once.

## 4. Secrets and notifications

- [ ] The first secret copy asks for notification permission.
- [ ] Copying a token or private key shows "Secret secured" and the clipboard history shows only a placeholder.
- [ ] The "Not a secret" action works from the notification without a prompt, as long as the Mac is unlocked, and the text is then stored normally. The clipboard area shows it within a few seconds.
- [ ] After the undo window has passed, "Undo no longer possible" appears.
- [ ] Settings > Clipboard > Secrets lists the exception; removing it parks the next copy again.
- [ ] With notifications denied, secrets are still parked and nothing breaks.

## 4a. Copy notifications

Run these with a bundled app; `swift run` has no notifications.

- [ ] Clipboard area: double click, "Copy" in the context menu and the "Copy" button each show "Copied to the clipboard" with the kind of the entry (for example "Link" or "Image"), never its content, also while ClipKnot is in front.
- [ ] Snippets area: double click, context menu, "Copy" and <kbd>⌘</kbd><kbd>⇧</kbd><kbd>C</kbd> show it with "Snippet". A double click on a note shows it with "Note".
- [ ] `clipknot copy <id>` and the "Copy entry" action show it, also with the main window closed and when the action had to start ClipKnot.
- [ ] A parked secret, an empty note, `clipknot copy` with an unknown id or a secret, and a failing action show nothing.
- [ ] Palette <kbd>Return</kbd>, the paste shortcuts and <kbd>⌘</kbd><kbd>C</kbd> on selected text show nothing.
- [ ] Several copies in quick succession leave one notification in the Notification Center; it disappears a few seconds after the last one.
- [ ] Settings > General > Notifications: "Notify when copying" is on by default; switched off, no copy shows a notification (also `clipknot copy`), secret notifications still appear, and the choice survives a restart.
- [ ] With notifications denied in System Settings, copying works unchanged and "Notification permission" shows "Not allowed: open System Settings …", which opens the notification settings. After allowing it and returning to ClipKnot the row shows "Allowed".

## 5. Hotkey and palette

- [ ] <kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd> opens the palette from any app.
- [ ] Palette rows start with the same type icon as the clipboard history list; the selected row is a rounded highlight. Light and dark appearance both look right.
- [ ] Rows of text, link, colour and image entries are equally tall in the clipboard list, the palette and a pasteboard; icons, swatches and thumbnails fill the same square and the text starts at the same x position. Icon and text block are vertically centred.
- [ ] Typing searches the clipboard history, arrow keys choose an entry, Escape closes the palette.
- [ ] When another app owns the shortcut, the Shortcuts window marks it as taken and Settings > General > "Open search palette" still opens the palette.
- [ ] <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd> opens the palette from any app directly in snippet mode, with the placeholder "Search snippets …". Pressing it again closes the palette; pressing <kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd> instead switches to the clipboard history.
- [ ] With the palette open, <kbd>Tab</kbd> cycles clipboard history, suggestions, snippets, templates and the paste queue (section 5c) and keeps the typed query. The switcher shows all five segments without cut-off labels.
- [ ] With an empty query the clipboard history lists entries by latest copy only: no "Suggestion" row on top, and a pinned older entry stays at its place (still saying "pinned").
- [ ] One <kbd>Tab</kbd> from the clipboard history opens "Suggestions": suggestions (with "Suggestion: …" reasons) first, then pinned entries, then favourites (starred in the clipboard area), no entry twice. Typing there searches the whole clipboard history like the history mode, including `@Name`.
- [ ] In "Suggestions" <kbd>Return</kbd>, a click, <kbd>⌥</kbd><kbd>Return</kbd>, <kbd>⌘</kbd><kbd>Return</kbd>, the image preview and pasting formatted text or images behave as in the clipboard history, and <kbd>⌘</kbd><kbd>⌫</kbd> only deletes query text.
- [ ] Close the palette in "Suggestions" (or any other mode) and press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd>: it opens on the clipboard history. Pressing the shortcut while "Suggestions" is shown switches to the clipboard history.
- [ ] Snippet rows show the first line as title and "age · language · count×" below it; an empty query lists the most recently copied snippets first. With no snippets the list is empty and nothing breaks.
- [ ] <kbd>Return</kbd> on a snippet pastes it (see section 5b) and closes the palette; the paste does not appear as a new clipboard history entry and does not raise the snippet's count.
- [ ] In snippet mode <kbd>⌘</kbd><kbd>⌫</kbd> removes the selected snippet without touching the query, and copying the same text again does not bring it back. In clipboard history mode <kbd>⌘</kbd><kbd>⌫</kbd> still deletes the query text.
- [ ] When another app owns <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd>, <kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd> still opens the palette and Tab still reaches the snippets.

## 5b. Pasting from the palette

Needs the Accessibility permission for the ClipKnot build under test (Settings > General > System permissions).

- [ ] With the permission granted: open a text editor, put the cursor in a document, press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd>, choose an entry with the arrow keys and press <kbd>Return</kbd>. The palette closes and the entry's text appears at the cursor of the editor, which is the front app again.
- [ ] Same with a mouse click on a row, and from snippet mode (<kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd>).
- [ ] The paste works after switching to another app first (it goes to the app that was in front when the palette opened).
- [ ] The paste does not appear as a new clipboard history entry and does not raise a snippet's count.
- [ ] "Restore the clipboard after pasting" is unchecked by default. Unchecked: after pasting, the pasted text is on the clipboard.
- [ ] Checked: copy "ALT" in the editor, paste another entry from the palette, then paste with <kbd>⌘</kbd><kbd>V</kbd> a moment later: "ALT" appears, and the clipboard history shows no extra entry. The choice survives a restart.
- [ ] Checked, and the previous clipboard content is a password copied from a password manager (or a ClipKnot secret): after the paste and the restore the clipboard is empty, and <kbd>⌘</kbd><kbd>V</kbd> pastes nothing. The password is never put back as a normal clipboard item.
- [ ] Checked, and the previous clipboard content is an API key copied from a plain text editor (no password manager): after the paste and the restore the clipboard is empty.
- [ ] Checked, and something else is copied within half a second after the paste: that copy stays on the clipboard and is not overwritten.
- [ ] Checked: copy "ALT", then press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>P</kbd> twice in quick succession, and again <kbd>⌃</kbd><kbd>⌥</kbd><kbd>P</kbd> directly followed by <kbd>⌃</kbd><kbd>⌥</kbd><kbd>N</kbd> (with an entry in the queue): a moment later <kbd>⌘</kbd><kbd>V</kbd> pastes "ALT" both times.
- [ ] Without the permission (remove ClipKnot under Privacy & Security → Accessibility): <kbd>Return</kbd> only copies, the palette closes and a short note "Copied only – allow Accessibility in Settings to paste." appears at the bottom of the screen; <kbd>⌘</kbd><kbd>V</kbd> then pastes the entry by hand.
- [ ] With only a ClipKnot window in front (for example the main window) when the palette opens, <kbd>Return</kbd> only copies and the note "Copied only – no other app in the foreground." appears.
- [ ] "Suggest the next paste" is checked by default. Paste entry A and then entry B into one app from the palette on three separate occasions, paste A once more, reopen the palette within half an hour and press <kbd>Tab</kbd>: in "Suggestions" B stands at the top with the subtitle "Suggestion: Sequence · …", and A itself is not suggested.
- [ ] Open the palette over an app you often paste the same entry into and press <kbd>Tab</kbd>: that entry shows "Suggestion: Target app". Typing a query replaces the suggestions with the normal results, and an entry is never listed twice.
- [ ] Unchecking "Suggest the next paste" removes every "Suggestion" row ("Suggestions" then shows pinned entries and favourites only), and pasting from the palette no longer logs anything. The choice survives a restart.

## 5c. Paste queue

Needs the Accessibility permission, like section 5b. Uses a web form or a text editor with several fields or lines.

- [ ] Settings > Clipboard > Pasting shows "Queue: empty" while the queue is empty, a "Sequence mode" switch, "Show queue …" and "Clear queue" (the latter greyed out when the queue is empty). The menu bar menu has no queue entry any more; <kbd>⌃</kbd><kbd>⌥</kbd><kbd>N</kbd> still pastes the next entry.
- [ ] With "Sequence mode" on, copy three different texts: the area shows "Queue: 3 Entries" within a couple of seconds. With the mode still on and the scripting interface enabled (section 1f), `echo scripted | clipknot add --stdin` does not change the count. With the mode off, a further copy does not change it either.
- [ ] Place the cursor in the first form field and press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>N</kbd>: the first copied text is pasted and a note says "Pasted – 2 left in the queue." Click into the next field and press it again: the second text follows, then the third with "Pasted – the queue is empty."
- [ ] A fourth press says "The queue is empty." and pastes nothing.
- [ ] The pasted texts do not appear as new clipboard history entries and are not appended to the queue again.
- [ ] In the palette (<kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd>) <kbd>⌘</kbd><kbd>Return</kbd> on an entry adds it to the queue, keeps the palette open and shows "Added to the queue (n)." It works in snippet mode too.
- [ ] <kbd>Tab</kbd> cycles clipboard history, suggestions, snippets, templates and the queue. In the queue view the entries are listed in paste order ("No. 1 · next", "Nr. 2", …); <kbd>⌥</kbd><kbd>↑</kbd> / <kbd>⌥</kbd><kbd>↓</kbd> move the selected entry and the next press of <kbd>⌃</kbd><kbd>⌥</kbd><kbd>N</kbd> pastes the new first entry; <kbd>⌘</kbd><kbd>⌫</kbd> removes the selected entry; typing does not filter the list.
- [ ] "Clear queue" empties the queue and the area shows "empty"; the sequence mode stays as it was. "Show queue …" opens the palette on the queue.
- [ ] A secret (for example an API key) or a copy from a password manager is not appended to the queue in sequence mode.
- [ ] Without the Accessibility permission <kbd>⌃</kbd><kbd>⌥</kbd><kbd>N</kbd> only copies the first entry ("Copied only – …") and the queue moves on.
- [ ] After a restart of ClipKnot the queue is empty and the sequence mode is off.

## 5d. Shortcuts

Needs the Accessibility permission for the paste steps, like section 5b.

- [ ] Copy "eins", then "zwei", then "drei". With the cursor in a text field press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>P</kbd>: "zwei" is pasted and the pasteboard clipboard history gets no new entry. Pressing it again pastes "zwei" again.
- [ ] With a clipboard history of one entry <kbd>⌃</kbd><kbd>⌥</kbd><kbd>P</kbd> says "There is no previous item." and pastes nothing. A previous image entry is pasted as an image; formatted text keeps its formatting.
- [ ] Before any filter was used, <kbd>⌃</kbd><kbd>⌥</kbd><kbd>F</kbd> says "No filter used yet – …". After <kbd>⌥</kbd><kbd>Return</kbd> with "Uppercase" in the palette, <kbd>⌃</kbd><kbd>⌥</kbd><kbd>F</kbd> pastes the newest entry in capitals; after a restart it still does. Picking another filter changes what it applies. With an image as the newest entry it says "Filters do not apply to images."
- [ ] Create a custom filter with the shortcut "Bg" (suffix "!"). In the palette press <kbd>⌥</kbd><kbd>Return</kbd>, choose "Enter abbreviation …", type "bG": the selected entry is pasted with "!" appended. Typing "nope" pastes nothing and shows "No filter with the abbreviation “nope”." Cancel pastes nothing.
- [ ] After that, <kbd>⌃</kbd><kbd>⌥</kbd><kbd>F</kbd> pastes the newest entry with "!" appended, also after a restart and after renaming the filter. After deleting the filter it says "The last used filter no longer exists." A filter that would exceed the size limits shows "Filter cancelled: …" and pastes nothing.
- [ ] <kbd>⌃</kbd><kbd>⌥</kbd><kbd>P</kbd> pastes the previous clipboard history entry and <kbd>⌃</kbd><kbd>⌥</kbd><kbd>F</kbd> the current one with the last filter; the menu bar menu has no entries for them. When another app owns a combination, the Shortcuts window marks it as taken.
- [ ] Settings > General > "Shortcuts …" opens a window with all six actions. Clicking one shows "Press a key …"; pressing ⌃⌥B sets it and it triggers the action; the old combination does nothing. Esc cancels.
- [ ] Assigning a combination another action uses (for example ⌃⌥V to the note shortcut) shows "The shortcut is already assigned to “Open search palette”." and changes nothing. A key without ⌃/⌘ and ⌘Space are refused with a message too. A combination another app holds shows "Another app already uses this shortcut." and the old one stays.
- [ ] While recording the note shortcut, press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd>: the message "The shortcut is already assigned to “Open search palette”." appears, the palette does not open, recording ends and nothing changes. Recording again and pressing <kbd>⌃</kbd><kbd>⌥</kbd><kbd>K</kbd>, its own combination, ends recording without a message and creates no note. Afterwards both shortcuts run their actions as before.
- [ ] While recording, leave the window (click another window or switch to another app): recording ends without a message and the button shows the old combination. Back in the window nothing is being recorded, and the shortcuts run their actions; the same holds after closing the window while recording.
- [ ] The changed combinations survive a restart. "Reset" restores ⌃⌥V, S, N, K, P and F.

## 5a. Snippets area

- [ ] "Open snippets" in the menu bar menu opens the main window on Snippets. The search palette and its snippet and template modes open with their shortcuts (<kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd>, <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd>, <kbd>Tab</kbd>); the snippet settings are under Settings > Snippets.
- [ ] <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd> opens the palette in snippet mode.
- [ ] "Open snippets" opens the main window on Snippets (⌘2 does too) and the table lists every snippet with the columns Snippet, Variants, Language, Last used, Frequency and Created (Topic is hidden by default); the count under the code reads "N snippets". The table sits over the full width with the selected snippet below it, all of these columns visible; dragging the divider between them changes the table height within limits (table and detail keep a minimum height) and the height is still there after a restart. Light and dark appearance both look right.
- [ ] Show the Topic column first: right-click the table header and choose "Topic". Clicking a column header sorts by it and a second click reverses it (Snippet, Language and Topic start A to Z, Last used, Frequency and Created start newest or most first; Variants does not sort); a snippet without a topic stays at the end of a Topic sort.
- [ ] The language and topic pop-ups in the toolbar limit the list to the chosen language or topic and the topic pop-up then lists only that language's topics with their counts; the toolbar search field narrows the list by text and topic as you type, and the count reads "N of M snippets".
- [ ] Topic list in the Snippets toolbar: with at least eight topics, shrink the window to a small height and drag it so the Topic button sits low in the window. The list opens directly under the button, stays inside the window (it scrolls instead of growing past the edge) and shows the search field "Search topics". <kbd>↓</kbd>/<kbd>↑</kbd> move the highlight, <kbd>Return</kbd> picks it, "All topics" clears the filter, <kbd>Esc</kbd> closes the list. With fewer than eight topics there is no search field and the same keys work without clicking first.
- [ ] Selecting a snippet shows its full text and, in the info column on the right, "Details" (created, last used, frequency, origin and source app) and "Classification" (language and topic). "Copy" and a double click and the context menu put it on the clipboard without adding a clipboard history entry.
- [ ] Narrowing the filters so the selected snippet disappears leaves nothing selected (the text area is empty and "Copy" and "Delete …" are disabled) instead of selecting another snippet; relaxing the filters afterwards removes the "No snippet matches the filters." message.
- [ ] After copying `ls -la /tmp/a/` and `ls -la /tmp/b/ 2>/dev/null`, the table lists one row for them, its "Variants" column shows 2 and a variant menu appears above the code on the right. Choosing a variant shows exactly that text in the text area and "Copy" puts that same text on the clipboard; selecting another snippet and back resets the menu to the first entry. A snippet with one text shows no menu. The search field finds the row by the text of any variant, and the palette row reads "… · 2 variants".
- [ ] The plus button "Add snippet" opens a sheet with Text, Language, Comment, "Save" and "Cancel"; no second sheet opens while it is showing. Return in the text adds a new line, <kbd>⌘</kbd><kbd>↩</kbd> saves, <kbd>Esc</kbd> cancels. Language is Plain text at first. Typing `SELECT id FROM users;` switches it to SQL; replacing the text by `{"a": 1}` switches it to JSON, by `console.log("a")` to JavaScript, and by an ordinary sentence, a URL or `ls` back to Plain text. Once a language is picked by hand it stays, whatever is typed.
- [ ] Saving an empty text shows "The text is empty." and keeps the sheet open; a text over the size limit shows "The text is too large for a snippet."; a text with a secret (for example an API key) is saved with a placeholder instead of the value. A new snippet is selected in the list (filters cleared) and "Details" in the info column shows the origin "added by hand".
- [ ] With `ls -la /tmp/a/` already collected, adding `ls -la /tmp/b/` by hand joins it: the "Variants" column shows 2 and the message says "Added to an existing snippet."; an existing comment is kept. Adding a snippet that was deleted before brings it back.
- [ ] With `ls -la /tmp/a/` collected and commented "first note", adding `ls -la /tmp/c/` by hand with the comment "second note" joins it with the line "Added to an existing snippet. The existing comment was kept." and the comment stays "first note". In the plus button, a comment holding an API key is saved with a placeholder; one the anonymiser cannot clean shows "The comment contains a secret that could not be removed." and nothing is saved.
- [ ] "Comment" field: type a comment, then press Tab, press Return, or click another row: each time it is saved, and the search field and the snippet palette find the snippet by it. Clearing the field and leaving it removes the comment. A pasted comment longer than 2000 characters is cut to 2000. Typing a comment and closing the window without leaving the field keeps it (reopen the Snippets area and check); so does switching to another app mid-edit. A comment with an API key is stored with a placeholder (for example `<GITHUB_TOKEN>`), and one with a secret that cannot be removed shows "The comment contains a secret that could not be removed." with the typed text still in the field.
- [ ] A refused comment is not lost: type one with a secret that cannot be removed and click another snippet. The other snippet shows its own comment and the message ends with "The draft stays with the previous snippet.". Going back shows the draft and its message, also after a filter hid the snippet, after "Add snippet" and after "To the existing snippet". Fixing the text saves it; emptying the field or deleting the snippet drops the draft. After quitting (confirm the question) and starting again the draft is gone.
- [ ] Giving up a held draft: save the comment "alt", then change it to one with a secret that cannot be removed and click outside the field. A "Discard" button appears at the comment field. It shows "alt" again, the message and the button go, and "alt" is still stored after a restart. The button is not there while no draft is held.
- [ ] Delete a snippet with a refused comment from the snippet palette (not in the area), then quit: the question does not count that comment.
- [ ] Open the Snippets area in light and in dark appearance (System Settings > Appearance, with the window open). A shell snippet such as `grep -rn "foo" $HOME # note` shows the command, `-rn`, `$HOME`, the string and the comment in different, readable colours; a SQL snippet colours keywords, strings, numbers and `--` comments; a YAML snippet colours keys, numbers and comments. Switching appearance recolours the text. "Copy" pastes the exact text shown, and the text cannot be edited.
- [ ] Every Language menu (toolbar filter, add sheet, detail "Classification", context menu "Change language", sheet of "Save as snippet") lists Shell, SQL, YAML, JSON and Plain text, a divider and then the other languages from A to Z; with the menu open, typing a name jumps to it and the whole list is reachable in a small window. The toolbar filter also has "All languages" on top.
- [ ] Add snippets in several of the other languages (at least HTML, SCSS, JavaScript, Python, PHP, HCL (Terraform), Dockerfile, Markdown and TOML): keywords, strings, comments and keys or variables are coloured in light and dark appearance, Plain text stays uncoloured, none of them shows a syntax check, and "Copy" pastes the exact text. In the table the tile shows a short code and the column Language shows "HCL (Terraform)" in full. Export a backup and import it into an empty sandbox: language and text are kept.
- [ ] Above the code of `ls -la | grep foo` stands "Syntax valid" with a green check mark; a snippet `echo "abc` (shell), `SELECT id FROM t WHERE (a = 1` (SQL), `a: [1, 2` (YAML) or `{"a": 1,}` (JSON) shows "Syntax invalid: …" with a short reason and a red cross there; a shell function such as `f() { echo a; }` shows no check at all. With variants, choosing another variant updates the check for that text. In the add sheet the same status appears under the text and changes as you type or switch Language; "Save" still saves a snippet marked invalid.
- [ ] "Delete …" asks first; after confirming the snippet is gone, copying the same text again does not bring it back.
- [ ] <kbd>⌫</kbd> with a snippet selected in the list asks "Delete snippet?"; "Cancel" or <kbd>Esc</kbd> keeps it, "Delete" removes it. Holding the key opens one question and deletes nothing. Without a selection nothing happens. With the cursor in the search field, the "Comment" field or the text editor ("Edit"), <kbd>⌫</kbd> deletes characters only and no question appears.
- [ ] A snippet captured while the window is open appears after clicking out of and back into the window. With no snippets the window says so instead of showing an empty table.

## 5e. Abbreviation expansion

Run on a bundle with the real permission dialogs; a sandbox run reads no keys. Start with `tccutil reset All li.wuermli.clipknot`. Create a snippet with the abbreviation `;sn`, a template without fields (`;tf`) and a template with fields (`;hi`).

- [ ] Fresh install: Settings > Clipboard > Pasting > "Replace abbreviations" is off (and no other settings pane shows it), no Input Monitoring prompt appears, and typing `;sn` anywhere does nothing.
- [ ] Switching it on asks for Input Monitoring and Accessibility. The two rows show "Allow …" until granted and "Allowed" afterwards (restart ClipKnot if macOS asks).
- [ ] With only one of the two permissions granted (try both ways), typing `;sn` changes nothing: no character is deleted and the clipboard stays as it was.
- [ ] Common apps: `;sn` is replaced in TextEdit, Notes, Mail, Safari and Chrome (text field and address bar), VS Code, Slack and Spotlight. The previous clipboard is back afterwards and the clipboard history gains no entry.
- [ ] `;tf` is replaced directly. `;hi` opens the form; "Insert" replaces the abbreviation in the original app, "Cancel" and <kbd>Esc</kbd> leave `;hi` as typed, keep the clipboard and bring the original app back to the front, so typing continues there. Switching to another app while the form is open and then cancelling it does not pull the original app to the front. Typing in the original app while the form is open and then confirming changes nothing and shows "The abbreviation was not replaced."
- [ ] While the `;hi` form is open, click into the target app so that the cursor moves, then confirm with "Insert": nothing is deleted or pasted and "The abbreviation was not replaced." appears.
- [ ] Filling the `;hi` form with the mouse (click into a field, choose from a pop-up menu of a choice field, pick a date, click "Insert") still replaces the abbreviation, also on a second display and with Return instead of the button.
- [ ] `;hi` directly followed by more typing, before the form has appeared, deletes nothing.
- [ ] `;hi` typed into Spotlight opens no form and changes nothing.
- [ ] Typing on without a pause (`;sn` directly followed by more text), also with a large image on the clipboard, deletes nothing.
- [ ] Copy a password in a password manager, switch to TextEdit and type `;sn` directly followed by more text: nothing is deleted and Command+V still pastes the password. After a successful `;sn` the clipboard is empty.
- [ ] While the `;hi` form is open, switch to another app and lock the screen: afterwards a half-typed abbreviation does not fire.
- [ ] Choose a template with fields in the palette and leave its form open: typing `;sn` in another app changes nothing, and after "Insert" with clipboard restore on the previous clipboard is back. Typing `;sn` in another app while a file dialog of the filter editor is open changes nothing either, and after closing any of these dialogs `;sn` is replaced again.
- [ ] Lock the screen while the `;hi` form is open, unlock and confirm: nothing is deleted and "The abbreviation was not replaced." appears.
- [ ] Removing the only abbreviation, or deleting its snippet or template, stops the expansion without switching apps first.
- [ ] `x;sn` typed in one go does nothing; `(;sn` and ` ;sn` fire. `;s`, wait 6 seconds, `n` does nothing. `;s`, click, `n` does nothing. `;sx`, Backspace, `n` fires.
- [ ] On a Swiss German layout an abbreviation with an Option character (`@sn`) fires.
- [ ] Password fields: typing `;sn` into a password field in Safari and Chrome, into the password dialog of System Settings and at a `sudo` prompt in Terminal (with Terminal removed from the excluded apps and "Secure Keyboard Entry" on) changes nothing.
- [ ] Excluded apps: nothing happens in Terminal or a password manager on the preset list. After removing Terminal from the list `;sn` fires there; after adding TextEdit it no longer fires in TextEdit.
- [ ] Typing `;sn` into ClipKnot's palette, template editor or a sticky note does nothing.
- [ ] With the Snippets module off `;sn` does nothing and `;tf` still works; on again `;sn` works.
- [ ] "Pause capturing" does not stop the expansion.
- [ ] After sleep and after locking the screen the expansion works again, and a half-typed abbreviation from before does not fire.
- [ ] An abbreviation that equals, contains or is contained in an existing one is refused in the Snippets and Templates areas and the message names the owner.

## 5f. Safe paste

None of this can be tested without a real Mac: the key tap, the permissions, browsers and other
people's apps. Use made-up values, for example `password = "tR4!vQ9z-Lm27pXs"` in a line of a
configuration.

Switch and permission:

- [ ] After an update "Safe paste" under Settings > Clipboard is off, the menu bar menu and the shortcuts window are unchanged, and pasting is as before.
- [ ] Switching it on asks for Accessibility if it is missing. Taking the permission away in System Settings while ClipKnot runs does not block the keyboard, and the row offers "Allow …" again.
- [ ] On macOS 27.3, with Accessibility allowed and Input Monitoring not: the Accessibility row says "Allowed", a second row offers "Allow …" for Input Monitoring, and the text says that ⌘V is not held back. After allowing it and starting ClipKnot again, both rows say "Allowed" and the text says that ⌘V is held back. On an older macOS the second row does not appear once Accessibility is allowed.
- [ ] The shortcuts window lists "Paste the original (safe paste)" and "Paste with placeholders (safe paste)" only while safe paste is on. Both can be changed there, the new combination works at once and after a restart, and Settings and the notices name it. While safe paste is off, ⌃⌥O and ⌃⌥L can be given to another action and work there; once it is on, its own actions have moved to ⌃⌥⇧O and ⌃⌥⇧L.
- [ ] With safe paste on, copy a very large image and a long formatted document, with a chat in front as well: ClipKnot does not crash, and its windows stall for a moment at most. Leave it on for a day of ordinary work: no crash.
- [ ] Typing fast, holding a key down, and shortcuts of other apps feel the same with the switch on and off. Activity Monitor shows no steady load.

Pasting (each once with ⌘V):

- [ ] Copy the line in TextEdit, paste it into the ChatGPT app, the Claude app, and claude.ai in Safari, Chrome, Edge, Brave, Arc: each time a placeholder arrives, a notice counts "1 secret replaced", and the rest of the text is unchanged.
- [ ] Copy and paste as fast as you can (⌘C, ⌘Tab, ⌘V in one go), 20 times: never the secret.
- [ ] In one browser window, switch with ⌃Tab from an ordinary page to claude.ai and paste at once, 20 times: never the secret.
- [ ] In Gmail, Outlook, a form, a ticket and a search field the original arrives, in Chrome, Safari and Firefox, also in a private window and with Automation refused. In claude.ai, chatgpt.com and gemini.google.com a placeholder arrives in all of these cases.
- [ ] Open the floating window of ChatGPT (⌥Space) or Claude over another app and paste: a placeholder arrives.
- [ ] Terminal, iTerm2, Warp, Ghostty: a placeholder arrives at the prompt and in `claude`, also inside `tmux`.
- [ ] In a file in VS Code, Cursor, PhpStorm, Android Studio and Xcode the original arrives, also while `claude` runs in the terminal of the same window.
- [ ] The same right after a change from another app to the file, without a pause.
- [ ] In the address bar of Chrome, Safari and Firefox the original arrives, also above a chat; in the chat below it a placeholder.
- [ ] The same with a virtual machine running that shares the clipboard (`tart run` without `--no-clipboard`).
- [ ] Paste into the terminal of an editor, click into a file and paste at once, 20 times: the original each time, and the wait is hardly felt. The same from a chat to the address bar.
- [ ] Going back and forth between two apps announces a clip once, not at every change.
- [ ] In the terminal, in Claude Code and in the chat panel of the same editors, also in the inline chat inside a file, a placeholder arrives. Switch between file and terminal with the mouse and the keyboard and paste at once, 20 times: never the secret in the terminal.
- [ ] Right after pasting into a chat, switch to TextEdit and paste within a second: the paste waits a moment and gives the original with its formatting.
- [ ] Paste into a chat with Edit > Paste and with the context menu, a second after switching to it: a placeholder arrives.
- [ ] On a German, a French and a Dvorak keyboard ⌘V, ⇧⌘V and ⌥⇧⌘V are held back too.
- [ ] Type right after ⌘V while a big image is on the clipboard: no letter is lost or in the wrong place.

Answers:

- [ ] Let the chat repeat the line, copy it with its copy button, paste it into TextEdit: the real value is back, character for character, and a notice says "1 real value put back into the answer". Pasted back into the chat, the placeholder arrives.
- [ ] Copy an answer in Cursor and paste it into Terminal: the real value arrives.
- [ ] An answer with a made-up `CK_SECRET_9_ZZZZZ` keeps it, and a notice says so. An answer with a link to an unknown host and a placeholder in it keeps the placeholder; ⌃⌥O pastes the value.
- [ ] Quit ClipKnot, start it, and copy an older answer: the values still come back. After switching safe paste off and on they do not.

Original, passwords and other content:

- [ ] ⌃⌥O pastes the original into a chat once; the next ⌘V gives a placeholder again. ⌃⌥L pastes placeholders into TextEdit once; the next ⌘V gives the original again. That holds 20 times in a row, also while a virtual machine that shares the clipboard runs.
- [ ] Without Accessibility the original arrives everywhere, also in a terminal and a chat, and a notice says once that nothing is replaced. ⌃⌥L puts the placeholders on the clipboard for 10 seconds and says so. After allowing it, chats get placeholders within a few seconds.
- [ ] Copy a short password from 1Password, Bitwarden and Apple Passwords and paste it into a chat: a placeholder arrives. In the login form of a website the password arrives. After the time the password manager gives, or a minute after a replacement, the clipboard is empty.
- [ ] Copy a screenshot of the line and paste it into a chat: nothing is pasted, and a notice says why. Any other picture arrives.
- [ ] Copy files in Finder and paste them into a chat: they arrive (their contents are not checked).
- [ ] Copy a page with formatting and no secret and paste it into a chat: the formatting stays.

Own pastes and history:

- [ ] Paste a parked secret, a snippet, a queue entry and an abbreviation into a chat: placeholders arrive; into TextEdit: the real values. Afterwards the previous clipboard is back.
- [ ] The clipboard area shows each copy once and no entry for a replacement. An answer is there with its placeholders.
- [ ] A second clipboard manager (Maccy, Raycast) does not store the values that came back in an answer.

End:

- [ ] Quit ClipKnot while a chat is in front: the clipboard holds the original. Kill it (`kill -9`) in the same state and start it again: outside the chat the text is back, without its formatting.
- [ ] Switch safe paste off while a chat is in front: the clipboard holds the original, and Keychain Access shows no item `li.wuermli.clipknot.safe-paste`.

- [ ] iTerm2 with session restoration on, an agent such as Codex running in a tab: a copied answer keeps its placeholders. (Only tmux and screen servers are followed.)

## 6. Clipboard area

- [ ] "Open clipboard …" opens the main window on Clipboard (⌘1 does too). The entry list sits on top over the full width, grouped under day headings ("Today", "Yesterday", then dates), and the detail view with the entry and its context below it. There is no second column next to the list. No separate clipboard history window exists any more.
- [ ] The toolbar offers the filters "Day", "Entities", "Topic" and "Pasteboards" and the search field. "Day" lists every day on which an entry was copied (a session that runs past midnight offers both days; a day whose entries are all deleted is not offered), however old, newest first under month headings (with their session count; on a long history the menu scrolls); choosing one shows only the entries copied that day and the header above the list names the day and its sessions. "Topic" shows only entries from sessions of that topic and the header names the topic and its terms. Day, topic, entity and pasteboard filters combine, and the search looks inside them. Choosing an entity shows only the entries in which it was recognised, also when scrolling loads further entries, and "All entities" brings the others back; the entity menu has a tooltip. The entity filter also narrows the days and topics on offer; a chosen day or topic that is no longer offered is dropped. An export still writes the whole chosen day or topic.
- [ ] A search shows its hits in one list without day headings, most relevant first; clearing the search brings the day headings back.
- [ ] Both dividers can be dragged: the horizontal one between the entry list and the detail (the list height stays within limits, the detail keeps a minimum height and the height is still there after a restart), and the vertical one inside the detail between the copied text and the details of the copy (both parts keep a minimum width, the position is remembered). Neither pane collapses to nothing.
- [ ] Every row of the entry list starts with an icon for its type (text, link, e-mail, path, command, JSON, stacktrace, code, number, color, phone number, secret). Hovering the icon shows the type name. Icons look right in light and dark appearance (they use the system accent colour).
- [ ] Selecting an entry shows its text and the importance breakdown. The list and the detail text keep a visible height when the window is resized.
- [ ] The details below the entry text are headed sections "Occurrences" (copy count, times, recognised entities), "Source" (app, window, URL of each copy) and "Why it matters" (score), each with an icon and colour, and there is a visible gap between the text card and them. The details stand to the right of the text card; make the detail wide: the sections sit side by side inside it; narrow it: they stack. Every line of the former text block is still shown.
- [ ] Copy, pin, star and delete work; the undo restores a deleted entry.
- [ ] <kbd>⌫</kbd> with an entry selected in the list deletes it at once, without a question, and "Undo delete" restores it. Holding the key deletes that one entry only. Without a selection nothing happens. With the cursor in the search field, <kbd>⌫</kbd> deletes characters only.
- [ ] Double click on an entry copies that entry, also when another one was selected before: a formatted text pastes with its formatting (into TextEdit), an image pastes as an image, a parked secret and a day heading leave the clipboard unchanged. No new history entry appears.
- [ ] "Save as snippet" on a SQL statement stores it as a SQL snippet, and on a PHP method as a PHP snippet, without asking, and the header reads "Saved as a snippet."; the snippet appears in the palette's snippet mode. On a short text like `ls` a sheet with a Language menu (Plain text preselected) asks for the language; on `{"a": 1}` the same sheet has JSON preselected; "Save" stores the snippet in it, "Cancel" or <kbd>Esc</kbd> stores nothing. A snippet removed in the palette can be saved again this way. The button is disabled for a parked secret, and the clipboard history entry stays unchanged.
- [ ] Search inside the area finds entries by substring; it looks inside the filtered day, topic, entity and pasteboard, or everywhere with "All days", "All topics", "All entities" and "All pasteboards". Try it with a search of one or two characters and a longer one. Leaving the area and coming back starts with an empty search.
- [ ] Scroll the entry list to the end of a long clipboard history: further entries load without the selection jumping.
- [ ] A copy made while the area is open shows up within a few seconds without losing the selected entry or the scroll position. While a search text is typed the lists stay as they are. With more than 200 rows loaded (scroll to the end at least once, select an entry beyond row 200), copy something in another app: all loaded rows stay, the same entry stays selected with its detail, the list does not jump back to the top, and scrolling to the end still loads further entries without gaps or duplicates.
- [ ] The arrow keys move through the entry list across the day headings.
- [ ] The "Topic" menu (among the buttons above the detail and in the context menu of an entry) acts on the session and topic of that entry. "Rename topic …" renames the topic (an empty name restores the automatic label) and "Merge with another topic …" moves all its sessions into the chosen topic; a topic filter on the merged topic is dropped.
- [ ] The same menu: "Move session to another topic …" and "Make the session its own topic" work; a manual change is not undone by the next rebuild of the topics. On an entry without a topic the menu says so in the header instead of doing nothing silently.
- [ ] A parked secret shows "Retrieve from Bitwarden": the value lands in the clipboard, is not recorded again, is skipped by a clipboard manager and is cleared after 60 seconds unless something else was copied.
- [ ] Fetch a secret and quit ClipKnot (menu bar item) within 60 seconds: <kbd>⌘</kbd><kbd>V</kbd> pastes nothing. Copy something else after fetching and then quit: that copy is still on the clipboard.
- [ ] With Bitwarden locked, without the CLI or offline, the header above the entries explains it instead of failing silently.
- [ ] "Not a secret" in the window asks for confirmation and restores the entry as a normal one.
- [ ] "Export …" asks for a folder (greyed out unless exactly one of the day and topic filters is set), writes a Markdown file for the filtered day or topic and shows it in the Finder; the window stays responsive during a large export; parked secrets are not in the file.

## 6a. Paging, snippet editing, previews and help

- [ ] Clipboard area: make the window narrow. The buttons above the entry (Copy, Pin, Mark, Pasteboard, Save as snippet, …) wrap onto further lines and none is cut off or needs scrolling; widening the window brings them back onto one line.
- [ ] Right-click an entry in the clipboard list that is not the selected one: the menu shows the same actions as the buttons ("Pin" or "Unpin" and "Mark" or "Remove mark" for that entry), the entry becomes the selected one when an action is used, and the action acts on it. Over empty space there is no menu.
- [ ] An image entry shows "Save as file …" (buttons and context menu), other entries do not. It opens a save dialog named "Image.png" (or ".tiff"), and the saved file opens as the same image. Cancelling writes nothing; a failed save says so in the header above the entries.
- [ ] Snippets area: the buttons (Edit, Delete …, Copy) stand above the text of the selected snippet, wrap when the area is narrow, and the context menu of a snippet row offers Copy, Edit and Delete …. "Edit" from the menu on a row that was not selected opens the editor on that snippet.

- [ ] With more than 200 clipboard entries in a list (all, a day, a search or a pasteboard filter), the list first holds 200 rows; scrolling to the end loads the next 200 (the selected row stays selected) until none are left. There is no "showing the first 200 hits" note.
- [ ] Snippets area: a snippet with several variants shows its count with a stacked-squares icon in the "Variants" column; a snippet with one text shows nothing there.
- [ ] "Edit" turns the text area into an editor; "Save" (⌘S) stores the new text of the shown variant, "Cancel" (Esc) drops it. Picking another snippet or variant leaves the editor. An empty text, a text with a secret that cannot be removed, a text equal to another variant, and (with several variants) a text with a very different structure are refused with a message in red and keep the editor open. The search finds the new text, not the old one.
- [ ] With `ls -la /tmp/a/` and `ls -la /tmp/b/` collected as variants, choose the older one: a double click on the selected row and "Copy" in its context menu copy that one, and "Edit" in the context menu opens it. While editing, switch to another app, copy `ls -la /tmp/c/`, return and press "Save": only the edited variant changes and the new one stays as copied.
- [ ] Pasteboards area: the upper table has the columns Pasteboard, Entries ("3×") and Created, and a click on a header sorts it (name ascending first; equal values keep the name order); the sort and the column widths are still there after a relaunch. The lower table has the columns Content, Entity, Abbreviation and Added like the clipboard table: an image entry shows its thumbnail and, under its title, its pixel size, a colour entry its swatch and hex value, a text its characters, other entries their type icon; the entity is the repo, ticket or domain found in the content. A pasteboard without entries shows "No entries", no selection shows "No pasteboard selected".
- [ ] Notes area: select a note that is not open as a window and press "Detach as floating note" (toolbar): the note opens as a sticky note, the area shows "Opened as a window" for it, and it is open again after a restart. The button is disabled for a note that already is a window and while nothing is selected.
- [ ] Palette: with the mouse over an image row, a larger preview appears to the left of the palette (to the right when the screen has no room on the left); moving to another row, leaving the list, typing or closing the palette removes it. Other rows show no preview.
- [ ] Templates area: the text above the editor explains what a template is and how it is used; the field syntax is listed below the editor. The filter window explains what a filter is, how its steps run, and how to apply it.

## 6b. Modules, export and secret exceptions (Settings area)

- [ ] Settings → Snippets, Notes, Pasteboards and Templates each have the module switch at the top, all on by default.
- [ ] Switching a module off removes its sidebar item at once (and the window leaves its area for Clipboard); the Display menu, the menu bar menu ("Open snippets", "New note", "Show all notes"), the palette (Tab skips Snippets or Templates; ⌃⌥S opens the clipboard palette instead when Snippets are off) and the "Shortcuts …" window (no "Open snippet search" / "New note" row) follow. ⌃⌥K does nothing while Notes is off, open sticky notes disappear and come back when it is switched on.
- [ ] While Pasteboards is off, the clipboard area has no Pasteboard filter and no Pasteboard menu (a chosen filter is dropped), and in the palette `@Name` and pasteboard shortcuts are ordinary search text; switching it on restores all of it and the pasteboards are unchanged.
- [ ] While Snippets is off, copying code does not add snippets; switching it on again keeps the earlier snippets and collection resumes.
- [ ] Switching every module off and relaunching keeps the choice; the stored data (snippets, notes, pasteboards, templates) is unchanged after switching them on again.
- [ ] "Export" offers Backup, JSON and CSV; each asks for a folder and writes a file (`clipknot-backup-….clipknot-backup`, `clipknot-export-….json`, a `clipknot-csv-…` folder with five CSV files) and shows it in Finder. The result line names the file, the entry count and how many secrets were not exported. In the Terminal, `ls -la` shows `-rw-------` for each file and `drwx------` for the CSV folder.
- [ ] A copied token that was parked, and a clipboard entry the detector flags, appear in none of the three exports; a text declared "not a secret" (exception) is exported and imported like any other entry.
- [ ] With an API key in a note, in a template and in the name of a pasteboard that has an entry, each of the three exports asks "Export secrets as plain text?" with the number of notes, templates and pasteboards before a file exists. "Cancel" and <kbd>Esc</kbd> write nothing and the result line says "Export cancelled. Nothing was exported."; "Export anyway" writes the file with all three texts unchanged and shows it in Finder. Without a secret in a note, template or pasteboard there is no question. In German the dialog is German.
- [ ] "Import backup" with a backup from this app adds nothing the second time ("Nothing imported …"); on a fresh database (sandbox with --fresh) it restores clipboard entries with their times and sources, images, starred and pinned marks, snippets with variants, notes (closed, listed in Notes), pasteboards with shortcuts and templates. A JSON or CSV file is refused with "This is not a ClipKnot backup".
- [ ] Retention warning for a backup: with Retention on "30 days" (sandbox), "Import backup" of a backup holding clipboard copies older than 30 days asks "Import despite a retention of 30 days?" and names their number. Pinned, starred and pasteboard entries and entries with a newer copy are not counted. "Cancel" (also <kbd>Esc</kbd>) says nothing was imported, adds nothing (clipboard, snippets, notes, templates, pasteboards) and the button works again; "Import anyway" imports everything. With "Forever", or a backup without old entries, nothing is asked.
- [ ] Settings → Clipboard → Secrets: typing a text into "Text that is not a secret" and "Add as exception" lists "Custom exception (N characters)" (never the text); copying exactly that text then stores a normal entry instead of parking it; "Remove exception" parks it again on the next copy.

## 7. Import (section of the Settings area)

- [ ] The sidebar has no Import item; Settings > General has the sections "Import text file" and "Imports". "Choose file …" opens the file picker; a binary file and a file over 200 MB are refused with a message.
- [ ] The preview shows counts, samples and the split mode; changing the mode updates it. The samples sit on a rounded card.
- [ ] A file in which a long block holds one secret shows the warning about the share of text that is dropped.
- [ ] Importing creates entries labelled "Import" before the live clipboard history; running it again adds nothing.
- [ ] The preview names the time distribution: with date headings in the file the entries sit on those days, without them every block is a session of its own.
- [ ] Cancelling mid-import keeps the entries imported so far.
- [ ] Retention warning: with Retention on "30 days" (sandbox), "Import" of a file with date headings older than 30 days asks "Import despite a retention of 30 days?" with the number of old entries, the deletion within about an hour and the way to keep them ("Forever"). "Cancel" (also <kbd>Esc</kbd>) keeps file and preview and adds nothing; "Import anyway" imports, and the next maintenance pass deletes exactly that many. It asks again for the next such file, also when the period was confirmed before. With "Forever", or a file without old entries, nothing is asked.
- [ ] Imported secrets are parked, and the result reports any that could not be parked.
- [ ] Leaving Settings > General (another settings pane or sidebar item) forgets the chosen file; coming back shows the start again. "Dismiss" does the same. A running import is not stopped by switching panes or areas; its result stays on screen until "Dismiss".
- [ ] Under "Imports" each imported file is listed with its entry count and date. The trash button asks first, then deletes only the entries that came from that import; "Undo removal" next to the result restores them. An empty list says there are no imported entries.

## 8. Bitwarden (real vault)

Needs the `bw` CLI and a test vault; never use your main vault.

- [ ] Without `bw`, Settings > Clipboard > Bitwarden says it is not installed and parked secrets stay in the Keychain.
- [ ] Without `bw` but with Homebrew, "Install the Bitwarden CLI …" is offered; cancelling the dialog installs nothing, confirming installs `bw` and the status updates without a restart, and the button disappears.
- [ ] Without `bw` and without Homebrew, no install button is offered; only the "not installed" status shows.
- [ ] A failing installation (e.g. offline) shows a short message without paths, and the button stays available.
- [ ] Logged out: the status says to run `bw login` in a terminal.
- [ ] "Unlock and transfer secrets …" opens a sheet for the master password; a wrong one shows "Wrong master password" and the sheet field is empty afterwards.
- [ ] With the right password, parked secrets appear as secure notes in the vault and the count is reported.
- [ ] Running the transfer twice does not create duplicate notes.
- [ ] While the transfer runs the section shows a spinner and the buttons are disabled; the status refreshes when the app comes back to the front. "Lock" locks the vault again; offline, the status says secrets stay in the Keychain.
- [ ] Quitting the app locks the vault.

## 8b. Sticky notes

- [ ] "New note" in the menu bar menu and <kbd>⌃</kbd><kbd>⌥</kbd><kbd>K</kbd> each open a note that floats above other apps' windows, also over a full-screen app, and takes the keyboard at once. "Show all notes" opens the Notes area.
- [ ] A note moves by dragging its background and resizes at its edges, down to a minimum size.
- [ ] Bold, italic, the bullet list and the checklist buttons work on a selection; Return continues a list item and ends the list on an empty item; clicking the box of a checklist line ticks and unticks it.
- [ ] The table button inserts a block whose columns line up with Tab; typing in it works.
- [ ] The colour menu offers five colours and the note changes colour at once.
- [ ] Quit and relaunch: every open note comes back with its text (formatting, ticks, table), position, size and colour.
- [ ] Move a note to a second display, unplug it and relaunch: the note appears on the main screen.
- [ ] The close button hides a note; after a relaunch it stays hidden. "Show all notes" opens the main window on Notes (⌘3 does too), where the hidden note is listed with its first line and age.
- [ ] In the notes area, selecting a hidden note shows it on its coloured paper with the same toolbar (bold, italic, list, checklist, table, colour, trash); edits are saved after a moment, also when switching to another note, closing the window or quitting.
- [ ] The notes table has the columns Note (with the length, "12 characters", as the line under the title), Window ("Open" while the note is a floating window), Modified and Created, and every header sorts it (last changed first at the start; a click on Window puts the open windows first; equal values stay last-changed first). The sort and the column widths are still there after a relaunch. The window button, the context menu, the Delete key and the search keep working after sorting, and the selected note stays selected. Choosing another colour in the editor changes the colour dot of that note in the table at once. The coloured paper of the selected note stays inside the detail area: the sidebar is not tinted (only the sidebar's own glass edge may pick up a faint glow), and the Window column shows "Open" in full.
- [ ] A note that is open as a floating panel shows a window symbol in the list; selecting it says "Opened as a window" with a button that brings the panel to the front. After closing the panel, the note becomes editable in the area.
- [ ] The plus button in the area adds an empty note (it does not open a panel); the trash button deletes it without asking while it is empty.
- [ ] The trash button asks before deleting a note with text and deletes an empty one without asking; the note does not return after a relaunch.
- [ ] <kbd>⌫</kbd> with a note selected in the list does what the trash button does: an empty note goes at once, a note with text asks "Delete note?" (also for text typed a moment ago). Holding the key deletes at most one note. Nothing happens without a selection, for a note open as a floating window, or while the search hides the selected note. With the cursor in the note text or the search field, <kbd>⌫</kbd> deletes characters only; in an empty note it does not delete the note.
- [ ] Double click on a note in the list copies its plain text (no formatting), including text typed a moment ago, both for the note edited below the list and for a note open as a floating window. It copies the clicked note, also when another one was selected, creates no clipboard history entry, and leaves the clipboard unchanged for an empty note.
- [ ] A note that cannot be saved says so: paste more than 5 MB of text into a note. A red message says it is too large and is not saved. Select another note, add a new one, switch the area and come back: the text and the message are still there. "Detach as floating note" is refused with a message. Shorten the text: after a moment the message goes away and the text is saved.
- [ ] Do the same in a note window and close it (close button or <kbd>⌘</kbd><kbd>W</kbd>): it asks "Discard unsaved text?". "Cancel" (default) keeps the window and its text; "Discard" closes it, and the note holds what was saved last.
- [ ] Copying text out of a note creates a normal clipboard history entry; creating, editing and closing a note never creates one.
- [ ] Notes do not show up in the palette, the clipboard area, the export or after the maintenance pass; the database file stays unreadable as plain text.

## 9. Upkeep and quit

- [ ] Settings > Clipboard > Retention offers "Forever" (default), "30 days", "90 days" and "365 days". Choosing a period when entries older than that exist (not pinned or starred) shows a dialog with their number; "Cancel" keeps "Forever", "Clean up" saves the period. Choosing the same period again later asks nothing; choosing a period when nothing would be deleted asks nothing. The choice survives a restart.
- [ ] After the next maintenance pass (about a minute after launch) the old entries are gone from the palette and clipboard area; pinned and starred entries, snippets and entries in the bin remain. "Forever" deletes nothing.
- [ ] After a few minutes of use, sessions and topics are rebuilt without visible lag.
- [ ] Quitting and relaunching keeps the clipboard history; the database file is not readable as plain text.
- [ ] "Quit ClipKnot" quits cleanly; no stray `bw` process remains.
- [ ] With nothing unsaved, quitting asks nothing. A comment still in its field or note text typed a moment ago is saved without a question.
- [ ] With a refused comment, an unsaved template and a note that is too large, quitting asks once "Discard unsaved changes?" and names the number of each. "Cancel" (default, <kbd>Return</kbd>) keeps ClipKnot running with all drafts; "Discard and quit" quits. Also try quitting from the Dock icon menu and logging out: "Cancel" stops the logout.

## 10. Pasteboards

- [ ] The Pasteboards area opens from the sidebar (⌘4). The plus button asks for a name and creates the pasteboard; an empty name or an existing name (any case) is refused with a message in the sheet.
- [ ] In the clipboard area, "Pasteboard" on an entry adds it (checkmark) and a second click removes it; "New pasteboard …" there creates one and adds the entry.
- [ ] The pencil button renames the selected pasteboard, the trash button asks "Delete pasteboard …?" and deletes it only after "Delete"; after deleting, its entries are still in the clipboard history. The list shows each pasteboard with its entry count, the entries show their first line and their shortcut.
- [ ] An entry's context menu (right click) "Set abbreviation …" sets a shortcut; the same shortcut on another entry is refused and names the pasteboard; "Remove abbreviation" frees it; "Remove from pasteboard (stays in the clipboard)" takes the entry out of the pasteboard.
- [ ] Every entry row ends with a trash button whose tooltip says "Remove from pasteboard (stays in the clipboard)". It removes that row's entry without a confirmation, also when another row is selected; the entry count drops and the entry is still in the clipboard area.
- [ ] Make the main window as narrow as it gets, with the sidebar at its default width: the entry table shows all its columns without sideways scrolling, the trash button is fully visible, "Added" shows the whole day with the time below it, and a cut entity or shortcut is shown in full in its tooltip.
- [ ] Click an entry row and press <kbd>⌫</kbd>: that entry leaves the pasteboard and stays in the clipboard area. With no entry selected, or while typing in the search field, <kbd>⌫</kbd> removes no entry.
- [ ] Typing the shortcut in the palette shows that entry first; Return pastes it. "@Name" and "@Name text" limit the palette to that pasteboard.
- [ ] Pinned entries are at the top of palette search results and in "Suggestions", not moved up in the unsearched clipboard history, and say "pinned".
- [ ] The toolbar filter in the clipboard area shows only the entries of the chosen pasteboard, also while searching.

## 10b. Pasting images

- [ ] Copy a screenshot (<kbd>⌘</kbd><kbd>⌃</kbd><kbd>⇧</kbd><kbd>4</kbd>), open the palette over an editor that accepts images and press <kbd>Return</kbd> on the "Image" entry: the image is pasted, not the label text. Without the Accessibility permission the image is only copied and the palette says so.
- [ ] The paste adds no new clipboard history entry and does not raise the copy count of the image.
- [ ] With "Restore the clipboard after pasting" on: copy some text, paste an image from the palette, and the text is back on the clipboard. Then copy an image, paste a text entry from the palette, and the image is back.
- [ ] <kbd>⌥</kbd><kbd>Return</kbd> on an image says "Filters do not apply to images.", <kbd>⌘</kbd><kbd>Return</kbd> says "Images cannot be added to the queue."; nothing is pasted or queued.
- [ ] In the clipboard area, select an image entry and click the copy button, then paste into an image-capable app: the image appears, not its label.
- [ ] A TIFF source (for example an image copied from Preview) pastes as an image as well.

## 10c. Text in images

- [ ] Take a screenshot of a page with a distinctive word and search for that word in the palette within a few seconds: the "Image" entry is found and its subtitle says "Text from image".
- [ ] In the clipboard area the detail of that entry shows "Text from image:" and the recognised text below the label.
- [ ] Screenshot a page that shows an API key or password: the entry stays, but a search for words on it finds nothing, and the detail says the text was not stored.
- [ ] Settings > Clipboard > "Recognise text in images" off: the earlier hits for words inside images are gone, the entries are still found by their label. On again: after a short while they are found by their text again.
- [ ] After upgrading with images already in the clipboard history, they become searchable by text within a few minutes, and the app stays responsive meanwhile.

## 10c2. Previews of colours and images

- [ ] Copy a colour (for example `#ff8800` or `rgb(255, 136, 0)`) and open the palette: the row shows a swatch instead of the type icon, and the subtitle ends in `#FF8800`. The clipboard area's list shows the same.
- [ ] Copy a screenshot: the palette and the clipboard area's list show a thumbnail, and the subtitle gains the pixel size (for example "1440 × 900 px") a moment later. The palette opens without delay even with many images in the clipboard history.
- [ ] Select a colour in the clipboard area: a large swatch sits above the text. Select an image: the picture is shown large above the label, and the info below starts with "Size: … px". Select a text entry: the preview area is gone.
- [ ] Switch between light and dark appearance: the swatch and the border follow.

## 10d. Formatting

- [ ] Copy a bold, coloured paragraph from a web page, open the palette over a word processor (Pages, TextEdit in rich mode) and press <kbd>Return</kbd> on that entry: the paste keeps the formatting.
- [ ] The same entry pasted into a terminal or a plain text field is plain text.
- [ ] <kbd>⌥</kbd><kbd>Return</kbd> › "Plain Text" pastes the same entry without formatting in the word processor.
- [ ] The clipboard history detail of that entry says "Contains formatting (RTF, HTML)"; the copy button there also keeps the formatting.
- [ ] Copy a page that contains a secret in a hidden or tiny element: the entry is stored as text, with no formatting line in the detail.
- [ ] Copy the same text from a plain editor afterwards: the entry loses its formatting.

## 10e. System colours

- [ ] Open the main window next to System Settings, first in light and then in dark appearance, each also with "Increase contrast" on: the search field, the cards (clipboard detail, import, snippet editor), the pasteboard shortcut chips, the text editors and their borders look like the matching controls in System Settings, with no grey that is visibly lighter, darker or more transparent.
- [ ] Click into a text editor: the focus ring is the system focus ring. Open the topic picker and move the highlight: the selected row is a neutral grey and its text stays readable.

## 11. Upgrade from Clipkeep

Needs a Mac that still has Clipkeep 0.2.0 installed, or can install it. Never launch a ClipKnot build that does not contain the migration (any build before the migration commit on the rename branch) against real data: it would create an empty `ClipKnot/` folder and a new key, and the migration would then treat the upgrade as already done. The old data is never changed, so a run can be repeated after removing `~/Library/Application Support/ClipKnot/` and the ClipKnot Keychain items.

- [ ] Install Clipkeep 0.2.0 and create clipboard history entries, a snippet, a parked secret (copy a token) and an import of a small text file. Turn off "Read Safari context (private windows cannot be detected)" and "Launch at login". Quit Clipkeep.
- [ ] Launch ClipKnot. Clipboard history, snippets and the parked secret are all there; the old `Clipkeep/` folder is unchanged. Safari reading is still off, and the Imports section of the Settings area lists the file imported in Clipkeep.
- [ ] Write down which system prompts appeared (Keychain password, Accessibility, Automation, notifications, launch at login), how many Keychain password prompts appeared, and that none appears on the second launch.
- [ ] Before the first Keychain password prompt a dialog explains why macOS asks. It appears once: after a restart, or on a Mac without Clipkeep data (fresh install), it does not appear.
- [ ] Declined database key prompt: remove `~/Library/Application Support/ClipKnot/` and the ClipKnot Keychain items, start ClipKnot and decline (or cancel) the prompt for the database key. The menu says "Recording inactive: Allow access and restart ClipKnot". After a restart and allowing the prompt, the clipboard history opens.
- [ ] Declined prompt: remove `~/Library/Application Support/ClipKnot/` and the ClipKnot Keychain items, start ClipKnot, allow the Keychain prompt for the database key and decline the one for `li.wuermli.clipkeep.parked-secrets.v2`. The parked secret stays listed as pending, not lost. Copy another secret: no second Keychain prompt appears and a notification says the secret was not parked. Quit and start again, allow the prompt: the parked secret can be revealed.
- [ ] Remove `~/Library/Application Support/ClipKnot/` and the ClipKnot Keychain items, start Clipkeep, then start ClipKnot while Clipkeep still runs. The menu asks to quit Clipkeep first and nothing is copied. After quitting Clipkeep, restarting ClipKnot migrates.
- [ ] Key mismatch: remove `~/Library/Application Support/ClipKnot/`, add a generic password in Keychain Access with service `li.wuermli.clipknot`, account `database-key` and any password, then start ClipKnot. The menu shows the one-line "Recording inactive: Key does not match – details …"; clicking it opens a dialog that says the old database cannot be opened with the stored key and names the Keychain item to delete. Delete that Keychain item (not the folder) and restart ClipKnot: the clipboard history opens.
- [ ] Key missing: on a Mac or test user without the old Keychain key, the menu shows "Recording inactive: Key missing – details …", clicking it opens the dialog about the missing key, and nothing is copied or installed.
- [ ] With a key message in the menu, trigger a settings save error: the line changes to the save error and is no longer clickable. Opening the menu again restores the key message as a clickable line.
- [ ] Both key messages fit on one menu line (about 60 characters) and the menu does not become wide; the dialog shows the full text.
- [ ] Only if Bitwarden is in use: notes that Clipkeep created are still found, and a second transfer does not duplicate them.
