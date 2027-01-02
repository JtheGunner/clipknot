# CLIPK-270: Move decision logic out of `PaletteController` and `AppDelegate`

**Goal:** the decisions these two classes make are covered by tests, without a change in behaviour.

**Approach:** the `ClipKnot` app target has no test target. Pure decision logic moves to
`ClipKnotCore`, which has one; everything that owns a window, a menu, a dialog or the start order
stays. `Package.swift` does not change.

## `PaletteController`

| Task | Current place | Destination | Test |
| --- | --- | --- | --- |
| Modes: order, next available mode, title, placeholder | `PaletteMode`, `modeOrder`, `switchMode()`, `title(for:)`, `placeholder(for:)` | `ClipKnotCore/Palette/PaletteMode.swift` | `PaletteModeTests` |
| Notice text for a `PasteOutcome` | `notice(for:)`, also used by `QuickPasteController` and `PasteQueueController` | `ClipKnotCore/Palette/PasteNotice.swift` | `PasteNoticeTests` |
| Whether a row can be filtered or queued | guards in `chooseFilter()` and `addSelectedToQueue()` | `ClipKnotCore/Palette/PaletteRowRefusal.swift` | `PaletteRowRefusalTests` |
| Plain or formatted text | `pastedContent(of:text:filter:)`, duplicated in `QuickPasteController.content(of:)` | `ClipKnotCore/Palette/PasteContentChoice.swift` | `PasteContentChoiceTests` |
| Panel, search field, switcher control, layout and position | `buildPanel()`, `position()`, `resizePanel()`, `refreshSwitcher()` | stays: AppKit views | manual |
| Table rows, hover preview | table data source and delegate, `hovered(row:)` | stays: AppKit views | manual |
| Filter menu and abbreviation dialog | `chooseFilter()`, `filterShortcutRequested(_:)` | stays: menu and dialog | manual |
| Key handling | `control(_:textView:doCommandBy:)`, `handleKeyEquivalent(_:)` | stays: event wiring; the decisions are already in `PaletteQueueShortcut` and `PaletteDeleteShortcut` | existing tests of both |
| Running the search, selection | `reload(query:selecting:)`, `moveSelection(by:)` | stays: tied to the table; the rows come from the tested `PaletteSource` types | existing tests of the sources |
| Running a paste, template form, reading the image, logging the paste | `chooseSelected(filter:remember:)`, `paste(_:into:restorePrevious:loggedID:)`, `storedImage(of:)` | stays: order of panel, form and paste | manual |
| The app in front | `frontmostForeignTarget()` | stays: a system query without a decision worth a seam | manual |

## `AppDelegate`

| Task | Current place | Destination | Test |
| --- | --- | --- | --- |
| Whether a palette mode is available | `isAvailable(_:)` | `ClipKnotCore/Palette/PaletteMode.swift` (`module`, `isAvailable(isEnabled:)`); the delegate only passes its module switches | `PaletteModeTests` |
| Building the relaunch command | `relaunch()` | `ClipKnotCore/RelaunchCommand.swift` | `RelaunchCommandTests` |
| Starting the helper and quitting | `relaunch()` | stays: starts a process and ends the app | manual |
| Building the capture and its services, in order | `startCapture()`, `makeScriptInterface(…)` | stays: the order is the point (for example, parked secrets are reconciled before the capture starts) | manual |
| Wiring controllers, shortcuts and settings | `captureStarted(…)`, `databaseOpened(…)`, `notesAvailable(_:)`, `modulesChanged()` | stays: connects app objects | manual |
| Question about unsaved work | `confirmsDiscarding(_:)`, `applicationShouldTerminate(_:)` | stays: dialog | manual |
| Launch, reopen and quit callbacks, locking Bitwarden | `NSApplicationDelegate` methods, `lockBitwardenBeforeExit()` | stays: app life cycle | manual |
| Socket location | `scriptSocketURL()` | stays: reads the file system; the path itself is built by `ScriptSocketPath` | existing tests of `ScriptSocketPath` |

## Two `PasteCoordinator` instances

The app creates two: one in `AppDelegate.captureStarted(…)` for the palette, the paste queue and
the quick-paste shortcuts, and one in `ExpansionController` for the abbreviation expansion. **They
do not interfere, and both stay.**

- A coordinator has no mutable state of its own; all its stored properties are constants.
- What overlapping pastes must share is in `PasteActivity`: the number of running pastes and the
  user's content that is set aside. `PasteActivity.shared(for:)` returns one object per pasteboard
  name, and both instances write to the general pasteboard. Both run on the main actor.
- A paste that starts while the other instance has its copy on the pasteboard takes over the content
  that was set aside, so the user's original is restored. A replacement of typed text does not
  start while a paste of either instance is under way.
- `OverlappingPasteTests` covers this with two separate instances on one pasteboard.

## AppKit in `ClipKnotCore`

AppKit may stay for system access and data types (pasteboard, `NSWorkspace`, key events,
`NSAttributedString`), not for windows, views, menus or dialogs. The files that import it today
keep to this. The rule is in `CONTRIBUTING.md`, "Code and language conventions".

## Manual checks

In `docs/manual-e2e-checklist.md`: sections 1, 5, 5b, 5c and 5d, and the relaunch after a language
change (section 1a), in a normal and in a sandbox run.
