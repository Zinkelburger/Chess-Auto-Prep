---
name: Chess Auto Prep
description: A calm, dark desktop workspace for a tournament player's opening preparation.
colors:
  blue-accent: "#93BDEB"
  blue-fill: "#356A9F"
  window-surface: "#1D2024"
  raised-panel: "#2E333A"
  selection-grey: "#3B434D"
  reading-page: "#252A2F"
  outline-grey: "#414953"
  button-outline: "#6E7885"
  ink: "#E8EAED"
  muted-ink: "#AAB1BB"
  disabled-fill: "#2B3036"
  disabled-ink: "#9199A2"
  board-light: "#F0D9B5"
  board-dark: "#B58863"
  review-inaccuracy: "#56B4E9"
  review-mistake: "#E69F00"
  review-blunder: "#E5534B"
  result-white: "#B4BAC2"
  result-draw: "#5B636D"
  result-black: "#14171A"
typography:
  title:
    fontFamily: "Inter, Noto Sans Symbols 2"
    fontSize: "18px"
    fontWeight: 600
  body:
    fontFamily: "Inter, Noto Sans Symbols 2"
    fontSize: "14px"
    fontWeight: 400
  body-small:
    fontFamily: "Inter, Noto Sans Symbols 2"
    fontSize: "13px"
    fontWeight: 400
  label:
    fontFamily: "Inter, Noto Sans Symbols 2"
    fontSize: "12px"
    fontWeight: 500
  button:
    fontFamily: "Inter, Noto Sans Symbols 2"
    fontSize: "14px"
    fontWeight: 600
  mono:
    fontFamily: "Source Code Pro, Noto Sans Symbols 2"
    fontSize: "13px"
    fontWeight: 400
  reading-moves:
    fontFamily: "Source Code Pro, Noto Sans Symbols 2"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.7
  reading-prose:
    fontFamily: "Inter, Noto Sans Symbols 2"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.55
rounded:
  tab: "6px"
  card: "8px"
spacing:
  xs: "4px"
  s: "8px"
  m: "12px"
  l: "16px"
  xl: "24px"
components:
  button-primary:
    backgroundColor: "{colors.blue-fill}"
    textColor: "{colors.ink}"
    typography: "{typography.button}"
  button-primary-disabled:
    backgroundColor: "{colors.disabled-fill}"
    textColor: "{colors.disabled-ink}"
  button-outlined:
    textColor: "{colors.ink}"
    typography: "{typography.button}"
  button-text:
    textColor: "{colors.ink}"
    typography: "{typography.button}"
  pane-tab:
    backgroundColor: "{colors.reading-page}"
    textColor: "{colors.ink}"
    rounded: "{rounded.tab}"
    height: "34px"
  menu:
    backgroundColor: "{colors.raised-panel}"
    textColor: "{colors.ink}"
    rounded: "{rounded.card}"
  dialog:
    backgroundColor: "{colors.raised-panel}"
    textColor: "{colors.ink}"
    rounded: "{rounded.card}"
  reading-card:
    backgroundColor: "{colors.reading-page}"
    textColor: "{colors.ink}"
    rounded: "{rounded.card}"
    padding: "24px"
  list-row:
    textColor: "{colors.ink}"
    height: "34px"
  list-row-selected:
    backgroundColor: "{colors.selection-grey}"
    textColor: "{colors.ink}"
    height: "34px"
---

# Design System: Chess Auto Prep

## Overview

**Creative North Star: "The Quiet Analysis Room"**

A club player's analysis room late in the evening: one lit board, the moves
written out beside it, everything else quiet. The interface is dark
blue-grey so the board, the light-and-brown squares and the moves carry the
screen. It is an Operate surface for long desk sessions with mouse and
keyboard; density is high but calm, and nothing moves or changes size while
the player is reading.

Colour is information, never mood. The one accent is a clear light blue for what
has the focus, is on or is picked, never for words; green, red, amber and blue appear only
as marks on moves and Lichess-style board shapes. Conventions follow lila
(Lichess): its board, its arrow colours and geometry, its explorer table, its
compact engine lines. When in doubt, do what Lichess does, quieter.

The system is dark only. There is no light theme and no appearance setting.

**Key Characteristics:**
- Blue-grey surfaces in three steps, the reading card a step lighter than the window, like a page on a desk. Nothing is near black.
- One light blue accent; every other hue means a specific chess fact.
- Inter for interface, Source Code Pro for moves and numbers in columns, Inter for the reading page, bundled figurines.
- Flat: depth comes from tonal steps and 1px outlines, not shadows.
- Fixed heights for rows, feedback lines and panes so reading never jumps.

## Colors

Dark blue-grey neutrals with a single clear blue; all other colour is semantic.

### Primary
- **Blue Accent** (blue-accent): focus, a switch or symbol that is on, the tints of what is picked, and the dragged pane divider. Never words: a button's are ink, and words in a table that go somewhere are ink with a line under them (`linkText`).
- **Blue Fill** (blue-fill): background of the one filled button on a surface, the action that applies or completes the task (4.7:1 with ink).

### Neutral
- **Window Surface** (window-surface): the window, scaffold and lists.
- **Raised Panel** (raised-panel): menus, popovers and raised containers.
- **Selection Grey** (selection-grey): the chosen segment, the selected row in every list (list tiles too, with their words staying ink). Rows picked among several, the move at the cursor and what the pointer is over take the blue accent seen through instead (`selectedTint`, `cursorTint`, `hoverTint`).
- **Reading Page** (reading-page): the reading card and every pane in it.
- **Outline Grey** (outline-grey): pane borders, dividers, menu edges.
- **Button Outline** (button-outline): outlined buttons' stroke, a step brighter so it reads as on.
- **Ink** (ink) and **Muted Ink** (muted-ink): primary text; secondary text, captions and column headers.
- **Disabled Fill / Disabled Ink**: unavailable controls, still legible at 4:1.

### Semantic
- **Board Light / Board Dark**: Lichess brown squares; last move and selection in translucent green.
- **Review Inaccuracy / Mistake / Blunder**: the ?!, ? and ?? marks and their graph points, nowhere else.
- **Board badge** (`BoardBadge`, `BoardMarkColors`): the verdict on the move just played, where Lichess puts it: a disc two fifths of the square on its upper right corner, a white tick on green or a white cross on red. It is a mark and never a decoration: a lesson's right or wrong, and nothing on a board where nothing was asked.
- **Board shapes**: Lichess green (no key), red (Shift, and the engine threat), blue (Alt), yellow (Ctrl).
- **Result White / Draw / Black**: the explorer's result bar, kept dimmer than the moves beside it.

### Named Rules
**The Colour-Is-A-Fact Rule.** A hue appears only when it tells the player something the text does not: solved or failed, a mistake mark, a state. No decorative colour, no tinted section backgrounds, no coloured icons for flavour.

**The One Filled Button Rule.** A surface has at most one Blue Fill button, and it applies or completes the task. Everything else is outlined or text.

## Typography

**Display Font:** none; the app has no display tier.
**Body Font:** Inter (with Noto Sans Symbols 2 for figurines)
**Label/Mono Font:** Source Code Pro (with Noto Sans Symbols 2)

**Character:** A plain, legible sans for every control and sentence, and a monospace for notation that stands in columns: moves in tables and engine lines, FENs, evaluations, counts.

### Hierarchy
- **Title** (600, 18px): dialog and pane headings; rare.
- **Body** (400, 14px): default interface text and button labels (600 for buttons).
- **Body Small** (400, 13px, muted ink): secondary lines, status, tooltips' context.
- **Label** (12px, muted ink): column headers, captions, field labels. 12px is the floor for all text except board coordinates.
- **Mono** (13px): moves, scores and numbers in tables and engine lines.
- **Reading Moves** (16px Inter, 1.7 line height, 600 on the main line), **Reading Prose** (16px, 1.55) and **Side Lines** (15px, 1.55): the reading card's movetext, comments and variations; the column capped at 600px.

### Named Rules
**The Twelve-Pixel Floor Rule.** Nothing the player must read is smaller than 12px; only board coordinates go below.

**The Notation-Is-Mono Rule.** In tables, engine lines, fields and lists of moves, where notation stands in columns, it is Source Code Pro. On the reading page moves are set in the prose's own face, as a book sets them, told from the words by weight and ink.

## Layout

The window is a top bar (mode name, menus, Settings), one row of tabs in the same place in every mode,
and under it the mode's page, or an optional left list column and the workspace: the board column beside the reading card's panes. The
list column hides from itself: the `«` at the far end of its top line, in every
mode and on every page of it (`ListFold`). Hidden, it leaves a 28px rail at the window's
edge, all of it the way back, with the `»` at that height. The
board and the card start on one line, with the same 16px around and between
them; that gutter is the divider, and no line is drawn in it. The sentence
about the last action sits in the top bar's empty middle on one line (all of it
on hover), in the error colour only when the action could not be done; it never
pushes the page down.

**The board's size** is one rule in every mode (`workspace/board/board_room.dart`):
as large as the height leaves over what is under it, in what the card leaves of
the width. Under it are the game counter, at the board's far edge, and the
engine's room, kept whether the engine is on, off or out of sight; nothing else.
Without a counter the engine is right under the board, whose size is the same. A
switch that is off says so by itself, with no word beside it. A move being typed
has an outlined box over the row under the board while it is typed, and
there is no field or hint for it otherwise. On Train the
engine is in the card and its room is the board's: the size may change on the way
in and out, never during a lesson. The card starts
with 45% of the width. A board under 480px comes first: the card goes down to
its least, and the engine shows fewer whole lines, two at least, the rest under a
scrollbar. The panes share what the card has: side by side where each gets 240px,
one above the other where it does not, and the board is the same either way. So
it is 616px in the default 1440 by 900 window and 477px at 1280 by 720, with two
panes side by side in both. Its size follows the window and the number of engine
lines, never what is on, and a wider or higher window never shrinks it.
A divider that was dragged keeps the player's share; a double click gives it back.

The reading card is one box in one outline: its tabs, the page, the edit strip
and the foot with `Read | Edit` and the arrows, told apart by hairlines inside
it. Panes split right or below from a tab's context menu, a hairline between
them and no box of their own; each has a tab strip. A mode starts as one
pane, its tools tabs in it, at every window width: two panes beside a board
each come out too narrow to read. Side by side is the player's own choice.
Repertoires starts with Moves up and Expectimax a tab beside it; the book
opens under the moves from its button.

Spacing is a five-step scale (4, 8, 12, 16, 24); every gap is one of them,
except `tightInset` (3), the room around the smallest labels.
There is one list column, 260px wide to start with (300px in Players), at every
window width: a wider window gives its room to the board and the card. In
Repertoires the list and the open repertoire's chapters are two pages of it,
Repertoires and Chapters, each keeping its search. The
divider drags, and so does the gap between two tool panes. Rendered pane widths respect the
panes' least, including nested splits, while keeping the player's saved
proportions for wider windows. Minimums keep content usable: 180px for a list,
140px for a pane's height, 320px for the board column, 320px for the reading card,
240px for a pane beside another, grown with the text. A
tool picked while a page or a lesson has the card alone opens under it with the
larger part of the height, and is laid out to work there; where the pane has
tabs already it is one more. A pane shorter
than its content's minimum scrolls as a whole rather than squeezing a list to
nothing, and whatever in the card holds more than it shows keeps a thin
scrollbar in sight. Rows are fixed: 34px list rows, 28px engine and reply rows, 32px
search rows, 44px two-line rows (a name over what is known of it, or a game's players over when and where they played).

At a larger text size everything measured in words grows by the same factor
(`textScaleOf`): rows, columns, gutters, number boxes, dialogs. A row of tabs
grows by its words alone (`paneTabExtent`). A word is never
broken between its letters and a number is never cut; where the room runs out,
a line wraps between words, ends in an ellipsis, or its table scrolls. Boards
and symbols keep their size.

### Named Rules
**The Still Page Rule.** Reading views never shift: fixed-height feedback lines, panes and rows keep their size whether they hold anything or not, and hover never resizes a row.

## Elevation & Depth

Flat by default. Depth is tonal: the window, the reading page a step lighter, raised panels lighter
again, separated by 1px outline-grey lines. Menus and popovers are raised panels with an
outline and an 8px radius, not a shadow; so are dialogs. Ink splashes and highlight washes
are off. Resting on a move that can be played from the board draws it there as
a pale arrow (`engineBestArrow`) and floats nothing. The only surface that floats by itself
is the 200px preview board, for a move the board's own position does not have:
deeper in a line. It appears 80ms after the pointer rests on a move, right under that move, where
the eye is already (over it at the foot of the window), and lets the pointer
through to the moves it covers. Its squares set it off, with no outline, margin or
shadow; suggestion lists and drag labels have an outline.

### Named Rules
**The No-Shadow Rule.** Separate surfaces with a tonal step or a 1px outline, never a drop shadow or glow.

## Shapes

Gently rounded containers (8px) for the reading card, menus and dialogs;
the chosen tab's upper corners at 6px; buttons use Material's stadium shape. What is
one thing has one 1px outline: the reading card with its foot, a Bughouse move
list with its arrows, the engine's block under the board. Dividers between panes are 1px lines with a
4px grab area each side; of several panes, the one the keys go to has its chosen tab's words in full ink. The board is square-cornered, as on Lichess.

## Components

### Buttons
- **Shape:** Material 3 stadium; labels 14px at weight 600.
- **Primary (filled):** ink on Blue Fill; one per surface, for applying or completing.
- **Outlined:** ink in a Button Outline stroke; the default secondary action.
- **Text:** ink on a faint fill (7% ink), for light actions inside rows and bars.
- **Menu buttons:** in the top bar, the menu's name in a 1px outlined box, 6px corners, 30px tall, with a `▾` after it; filled in Selection Grey under the pointer and while open. A menu never looks like plain words.
- **Disabled:** Disabled Fill / Disabled Ink. Options that cannot apply are hidden with a one-line reason rather than shown greyed; a menu entry that must wait a moment is shown off.
- **Tool buttons:** `tool_button`, an icon-only button in a bar or list header: the symbol at 18px, a compact square, always a tooltip. As a toggle it is drawn in the blue accent while on. Inside a row (a stepper, a chip, a remove or open button beside the row's text) it takes the 16px symbol size; tab closers keep theirs.
- **Segments:** `segments`, a few answers side by side (`Read | Edit`, `White | Black`): compact, no tick on the chosen one, so a segment never grows when picked.
- **Hover / Focus:** no splash and no highlight wash; Material's state layer only.

### Verbs and symbols
One name and one symbol per action, everywhere it appears. `lib/ui/app_icons.dart` owns every symbol; outlined variants, a filled one only for a toggle's on state.

| Verb | Symbol | Wording |
|---|---|---|
| New / Add | add | `New repertoire` makes one; `Add player` puts one in a set |
| Open / Import | file_open_outlined | `Open PGN file` reads into a tab; `Import course PGN` copies into the library |
| Save | none | `Save` |
| Save a copy / Export | save_as_outlined | `Save a copy`, `Export games` |
| Send | cloud_upload_outlined | `Send to Lichess` |
| Download | download | `Get games`, `Download TWIC` |
| Copy / Paste | content_copy / content_paste | `Copy FEN`, `Copy line`, `Paste PGN or FEN` |
| Edit / Rename | edit_outlined | `Rename`, `Edit player`; the board editor is always `Edit position` |
| Delete | delete_outline | `Delete <thing>`, also for things that can be restored |
| Remove | close | takes a thing off a list; the thing survives |
| Run / Resume | play_arrow | the action's name; `Resume` when going on |
| Pause / Stop | pause / stop | Pause keeps the progress, Stop ends |
| Settings | settings_outlined | tooltip `<Pane> settings` |
| Filter | filter_list | `Filters (n)` |
| Back | arrow_back | icon only, tooltip `Back to <place>` |
| Open elsewhere | open_in_new | `Open in Repertoires` |
| Restore / Undo / Redo / Refresh / Search | restore_from_trash_outlined / undo / redo / refresh / search | `Refresh` |
| Try again / Retry save | none | `Try again` reads again, `Retry save` writes again; always outlined |
| Cancel / Close / Done | none | Cancel discards input; Close when there is nothing to lose |

1. Only `ui/app_icons.dart` names a Material icon (`scripts/check_architecture.py` rejects `Icons.` elsewhere); board, pane and fold symbols get a semantic name there too.
2. A labelled button carries a symbol only for a verb in the table, at `IconSize.action`; Cancel, Close, Done and Try again never do.
3. Icon-only buttons live in bars and list headers and always have a tooltip. Where a key does the same, the tooltip comes from `AppKey.tip`, and the label is the AppKey's own wording, so one key has one name.
4. No label ends in `…`: a button or a menu row says what it does and nothing else. `…` is only for work going on (`Reading games…`) and for words cut short.
5. A button and a menu row that do the same carry the same label. A row whose control is always on the same screen is left out of the top bar's menus; its key stays, and Settings lists it.
6. Every menu keeps a 16px symbol slot on every row once any row has a symbol (`menu_entry` does it).
7. The filled button completes the pane's task: never a retry, never a copy, never one per list row; one per pane.

### Dialogs
- **Style:** Raised Panel, 1px outline, 8px radius, no shadow; the title in the 18px title style. Three widths: narrow 360px (a name or a few values), medium 480px (a form of several fields, a confirm with a long reason), wide 640px (a list beside what it shows, a long form). A list inside a dialog is a fixed height so the dialog does not grow and shrink, and a dialog with nothing to list is a narrow one that says so. Widths and heights grow with the text (`dialog_content`) and stop 24px inside the window. Fields and groups are 12px apart, a group's caption 4px over it. Settings is the one larger dialog: 760×600px, or as much of it as the window has.
- **Form:** `form_dialog`: the fields, the held problem line under them, the progress line under the title while it works, then Cancel on the left and the one filled button on the right, on every platform. Enter presses the filled button whenever it is on, from a one-line field after the field has taken its value; a field of several lines keeps Enter for its new line, and a focused button keeps Enter for itself. Escape and a click outside are Cancel. While it saves or sends, Escape and the click outside do nothing and Cancel is off, or says `Stop` when the work can be stopped.
- **Cancel or Close:** Cancel when the dialog holds something typed or chosen; Close when there is nothing to lose (a list of engines, storage, problem details).
- **Confirm:** `confirm_dialog`. The title is the question, naming the thing in curly quotes: `Delete chapter “Najdorf”?`, `Remove “Alex” from “Club”?`. The message says what survives or what follows, without repeating the question. The confirming verb is the filled button; a destructive confirm (delete, remove, clear, replace, discard, or one that closes the app) starts with Cancel, or its safe stand-in (`Stay here`, `Later`), focused, so Enter and Escape both keep everything.
- **Options:** `options_dialog`: a few answers as rows that act on a click (`Queen` / `Rook` / `Bishop` / `Knight`), with Cancel under them. A long or growing list is `choice_dialog`, which can be searched; where the list may take a new thing, a name typed that it does not hold is offered as a row (`New repertoire “Najdorf”`), never answered with `Nothing matches`.
- **A side:** `side_choice`, two whole outlined buttons beside each other, `White` and `Black`, each with a disc of its colour; the one picked is filled with a 2px accent outline.

### Pane tabs
- **Style:** one connected strip, as in a browser, the same for the window's document tabs, a pane's tools and the list column's Repertoires / Chapters / Traps: 34px tall, no gap between tabs, a hairline between neighbours and a 1px line under the whole width. The chosen tab is part of what is under it: outlined at its left, top and right, filled as the page below, no line under it, its words in ink at 600. The `+` is right after the last tab. A 2px line shows where a dragged tab will land. Document tabs have a close button, pane tabs close from the right-click menu; a middle click closes either.
- **Full strip:** document tabs, 180px at most, say the document's short name and more only where two would read alike (mode and whole name on hover), cut in the middle where only the end tells two apart (`King's Ind… Part 2`). Too many for the row, they all give way evenly, down to 120px, so that picking one moves none; pane tabs, whose names are a word, are never cut. Past that the strip scrolls: by the wheel or the trackpad over it, up and down or sideways, and by the `‹` and `›` that then stand at its ends, each off, in its place, where there is no more that way. A click on one turns nearly a whole strip. A tab cut by the edge says there is more, and the chosen tab is brought into sight when it is chosen. A tab that was seen goes only when it is closed or its document is deleted.
- **Unsaved:** a tab whose document has edits not in its file has a small dot where its close button is, until the pointer is on the tab; on hover it says `Unsaved changes`. A save on its way shows nothing, nor does an analysis board, which has no file.
- **Page:** Moves alone has no strip; its `+ Tools` is at the end of the row with the arrows, as Lichess has its menu, and covers no words.

### Menus
- **Style:** Raised Panel, 1px outline, 8px radius, 32px rows with the body-small label. Every menu row is a `menu_entry` (the top bar's menus, a list row's right click, a pane's `+`) or a `showActionContextMenu` row (a move's right click), and they look the same. No button is an ellipsis: what is done to a list or to what is open is in the top bar's menus or a labelled control, and a row's own actions are on its right click. A name in a list is typed over where it stands, on a double click (`name_in_place`); a row whose place the player chooses is dragged, with a 2px line where it will land and a tint on the row it will go into. What is in a row of a list stands 14px in from it, four levels at most, with a `⌄` before the row that hides it.
- **Opening:** at once, with no fade, grow or slide; a right-click menu, a move's included, appears under the pointer on the release.
- **Keys:** while a menu is open the keys are its own: the arrows walk its rows, Enter picks one, Esc closes it and nothing else. A button's menu is an `app_menu`.
- **Symbols:** an entry's symbol sits in muted ink in a 16px slot before the label, the verb table's symbol where it has one: copy for Copy line, a bin for Delete from here, an up arrow for Promote variation, a tick for Make main line, the move list's play and stop marks for the quiz markers. In every menu, once one row has a symbol, rows without one keep the slot empty so the labels line up.
- **What it will touch:** in the menu of a move, the row the pointer or the arrow keys are on tints the moves it would act on (`selectedTint`): the variation for Promote variation, the move and all after it for Delete from here, the line so far for Copy line. No other row tints anything.
- **A move's menu:** four rows, in Lichess's order: Promote variation, Make main line, Copy line, and Delete from here last. A row that ends something is the last of its menu. What acts on the position or the game goes in the top bar's menus, not here.
- **Top bar's menus:** `File` (what comes in and goes out), `Board` (the position), sometimes one named for the mode's work (`Repertoire`, `Study`, `Game`, `Puzzle`, `Player`, `Group`) and `View` (the window), always in that order beside the mode's name, in ink at the body size. Eight rows at most, the common ones first, with the key at the end; no symbols, headings, rules or submenus, and none ever scrolls. A row for a passing state (a job running) is shown off; one that cannot apply to what is open is left out, and so is a menu with no rows. Where one word goes for more than one open thing (`Rename`, `Delete`), it is one row, which asks which is meant (`Chapter: Rook endings`, `Study: Endgames`) and does not ask when there is only one. While one is open, the pointer over the next or ← and → turns to it.

### Inputs / Fields
- Empty fields contain no example text or typing prompts. Keep names on labels, search purposes in accessible names and hover help, and required formats in labels. New names start blank; saved values and functional settings remain visible.
- **Style:** every field is a dense outlined box with its name on the border (the theme's default), the shared `search_field`, `choice_field`, `number_field` controls and a dialog's text fields alike; search always shows its magnifier and clear action.
- **Found as it is typed:** where a name can be looked up (`Name` of a player), what is found is a list under the box, over the dialog, which does not move: two-line rows with hairlines, the arrows and Enter to pick, Escape to put it away. Nothing is chosen until it is walked to or clicked, so Enter on a name typed by hand keeps that name. One pick fills every field it can; nobody found is one muted line in the list's place.
- **Several values in one box** (usernames): the first is plain text. A comma or a space makes a removable chip of it and leaves room for the next, so nobody with one value ever meets a chip or a sentence about separators.
- **Choices:** typeable ChoiceField, NumberStepper or a segmented button. Never a dropdown the player cannot type into.
- **Filters:** compact Field / Rule / Value rows; selected sets as removable chips. What is nearly always asked has a named box of its own in sight (`Player` in Databases); the rows wait behind `Filters (n)`.
- **On and off:** a `check_row` (a tick flush with the fields over it and its words, the row clickable) for a setting in a pane or dialog, `toggle_chip`s for a set of choices; the Settings dialog's rows keep their switch. A tick that enables a number beside it (`Last 14 days`, Maia fallback under N games) stays one composite row.
- **Named values:** a stepper or choice sits in a `field_row`: its name on the left, the control at the end of the line; the control's border then repeats no name.
- **Numbers:** a `number_field`'s box is as wide as its largest number and its unit, which sits in the box.
- **Moments:** when something was made or kept is `momentOf`: `Today 14:32`, `Yesterday 9:05`, `Dec 3 14:32`, the year only when it is another one.

### Lists and tables
- **Column top:** the list column of every mode with files starts the same way, each line of a fixed height, so a filter turned on or a count that comes late moves no row:
  1. `pane_header`, 40px: the back arrow when there is a list to go back to, the name of what is listed in Ink (whole on hover), then the one button for what is often done to the whole of it, if there is one, and towards the end of the line, before the `«` that hides the column, the one thing to do with all of it, a `ColumnAction` (`Review 2`, `Play 12`, `Train`): small, outlined, its label the whole message and the rest on hover. It is left out, never shown off or replaced by a sentence, when there is nothing to do. Two pages in one column have their tabs in place of the name, and where those leave no room the button is at the foot of the column, so that no row moves as it comes and goes.
  2. `SummaryLine`, 40px, only where a sum is worth a line of its own. The PGN Viewer writes its own, `827 games` or `13 of 827` with the ✕ that clears the filter, small under the file's name, in a 48px header.
  A column that lists more than one thing (My games) has its segments here.
  3. `SearchLine`: the search, the filter button (blue while on), then the `+`. A `+` always makes a new one of what is listed, never a menu.
  4. The rows, to the foot of the column. What is seldom wanted (`Deleted chapters`, `Edit opening books`) is in the top bar's File menu, and what belongs to one row is on that row's right click. A `ColumnFoot` stands under the rows only while something waits for the player (`restore pending`).

  What a search or a filter finds shows from its first row; with it cleared the list is back at the open row, or where it was.

  The buttons carry the same names as in the menus. Headings inside a list are `SectionLabel`s; the count over a list in a pane (`12 of 340`), with its `Filters` or `Clear filters` at the end, is a `CountLine`.
- **Page and board:** a mode with a page and a board (Players) opens a row of the page on the board. The board's column starts with the back arrow and the name of the list left, which is found as it was: its group, search and place. In a group that line has `‹ 3 of 18 ›`, so the next one needs no way back. Under it, who is open with a pencil, then one muted line on their games with what is done about them, then the choices and the list. What is kept about them (`About`) is a pane's tab, never a fold in the column.
- **Things kept about one person:** small headings with hairlined rows under them and the way to one more (`Link study`) at the heading's end; × at a row's end takes that one off. No cards, no fields until something is edited. Notes are a plain box that saves itself; only a failure is said.
- **Tables:** a table wider than its page scrolls sideways with its scrollbar always shown; a crosstable heads its opponents with their places, not their names, and has no such columns for two players. A cell with no value is a muted `–`.
- **Page table** (`PlayersTable`): the list of a page is one table in a 1px outline with 8px corners, its columns named in the label style over it and a hairline between 34px rows. It is as tall as its rows. A row says each fact once and in its own column; where most people have none, the cell is empty, never `No accounts` on row after row, and what is seldom needed (IDs, dates, which site) is on hover. Over it stand what is listed, the search and the one filled button; what is done with the whole list is in the top bar's menus.
- **Rows:** `list_row`: fixed height, the whole row a click target, ink on the window, a hairline at its foot so that each reads as one thing (`RowLine`, drawn inside the row's height; the rows of a table of moves have it too), the selected row filled in Selection Grey. A row with actions opens them in a menu on a right click, under the pointer, and on Shift+F10 or the Menu key, under the row; a screen reader has the menu as the row's action. No button stands for it and no room is kept, so the facts of the rows line up at the column's edge. What matters in that menu is in the top bar's menus too, for the row that is open. A row says the name, as much of it as fits, and the one fact that helps to choose it (`2 due`, the result), on the same line; what every row would repeat (`12 lines`, `3 chapters`) is on hover, and when its file was last written is nowhere; a name cut short is whole on hover, and where names differ only at their end (`2.Nc3 Nf6 3.f4 #7`) it is the middle that is cut. Numbers right-aligned in mono gutters (engine score 54px, explorer games 96px).
- **List of positions** (Traps): each row is its position on a 72px board beside three lines: the move in mono, what it costs in the label style, the engine's number with the row's one button (`Add`, a muted `Added` once done). Rows stand under the moves their lines share, a bold mono heading with a chevron and the count at the right, 12px further in for each heading over them.
- **Way back to a document:** where the column stands in for the list a document is in, its top line starts with an outlined button that names the document (`← Petroff`), not a bare arrow.
- **Empty, reading, failed:** `list_message`, one sentence at the list's top left where the first row would be, never centred. An empty list adds the one labelled button that fills it (`No repertoires yet.` + `New repertoire`), and the column's `+` appears only once the list has something in it, so the two never show together. A list being read says `Reading repertoires…`, no spinner. A list that could not be read says `Could not read …` with `Try again`, without asking the player to try again. A search with no result: `Nothing matches "q".` The button is as wide as its words; the Moves pane with no moves says `No moves` at its top left the same way.
- **Problem line:** `problem_line`, what could not be done in the error colour on a fixed-height line (all of it on hover), its one fix (`Try again`, `Retry save`) at its end; screen readers say it as it appears.
- **Progress line:** `progress_line`, a 2px line while something runs, held empty when nothing does, so nothing under it moves.
- **Result bar:** three grey parts with their own quiet ink, at most 220px wide.
- **Book mark** (`BookMark`): in any table of statistics, a small muted tick beside a move the player's own book plays from here; resting on it names the chapters and shows their notes, at most 320px wide. It has no colour of its own and its slot is kept in every row, so moves line up. A move the book plays and the table has no game of is a row of its own after the counted ones, with a muted `–` for its count. In a table of one opponent's games, `gap` in small ink stands in the next slot of a common reply the book does not answer.

### Tool panes (Expectimax is the pattern)
- **Bar:** a fixed-height row that never reflows: the pane's one action (a button that keeps its place and width whatever it says: Expectimax, Pause, Resume, Deeper — Resume only where there is something left to go on with), an outlined button for the list the pane's results feed (`Traps`) and a gear at the end.
- **Settings:** until there are results the pane is the settings of its action under their own heading, `Settings`, so that it is never taken for the results. What the action is for comes first, a `choice_card` a goal, each with its name in bold and one muted line. Then groups of a few settings under a bold name and a hairline (`You`, `Opponent`): the name at the left, the value at the line's end, all values ending on one edge; a value too wide for the line goes under its name. What a setting does is its tooltip. One that has no part in the run is not there; a box with no number says in words what that means. What is rarely changed is folded under `More settings`, each with its explanation on screen.
- **Status:** one fixed-height line under the bar, blank before the first run: progress, then the outcome or the problem, in as few words as fit (`Depth 3 (40%) · 95 positions`, then `Finished depth 8 · 412 positions`); resting on an outcome says what was run. A line of facts that is too long drops whole facts from its end (`longest_fit`), never cuts one short, and says all of them on hover. A secondary action for the running state, or the way back to where it ran, sits at its end. A fact that frames the whole pane sits at its start as a text button that names it and changes it (Expectimax: the side its results are for, which turns the board).
- **Line:** over the table, the result as one engine-style row (`move_line_row`, shared with the engine pane): the position's score in a left gutter, then the moves, each a click that plays the line that far; a chevron opens a long line out.
- **Value table:** a fixed header and 32px rows; its columns stand evenly apart over the pane, the header's and the rows' the same (`_Columns`: numbers right-aligned under their names, a reply and how often it is played read together as one), so nothing in a row has a place of its own. Numbers to be compared are of one kind and one weight: what to expect, the engine's word and ChessDB's are all evaluations in pawns from White's side, as everywhere, none of them bold; shares and replies are muted. A pane too narrow drops whole columns rather than squeezing any, first what another row or pane also says (the likeliest reply, then ChessDB, then the engine), never the ones the pane is for, and a column with nothing in any row is left out rather than shown as dashes. A value the search does not hold reads a muted `–`, never a blank cell. A mark such as the trap's `?` says what it means on hover, and the column header explains it. What lies below a row is a small outlined button in the last column that says how much and opens it (`2 traps`; only `2` under the name `Traps` where the pane is tight), with the rest on hover.
- **Gear:** there only over results: it puts the settings in their place, whose heading then has the way back (`Show moves`). The same rows appear as a Settings group and write the same saved values. While the action runs they are shown but locked, with one line saying why.

### Engine lines
- **Style:** a block in one quiet outline, as tall as what it shows, with an inline bar at its top, not a Lichess headline: a small switch and status, then 28px rows with a 54px score gutter and the moves after it. Resting on a move draws the line's first move on the board, and floats the board of a later one.
- **Status:** depth, speed and nodes, then the engine's own name (`Depth 24 · 12 MN/s · 345M nodes · Stockfish 19`), in tabular figures; the rows carry no depth. The gear's rows are typeable steppers, as in Settings ▸ Engine.
- **Room:** the switch's row and the rows below keep their height whether the engine is on, off, paused or showing its settings; empty rows are blank space, never a placeholder. The board above does not change size when the engine is switched. A low window shows two of the rows at a time, and scrolls to the rest.
- **Bughouse:** one block of rows per board, each row one move for the player on move there, the move in bold, its score in pawns for A + B (a line without one reads a muted `—`, a choice to wait a muted `sit` that says why on hover); with two boards the rows sit under their board and both move lists stand side by side in the panel. The engine's moves are drawn on the board as lila draws them: its choice in pale blue (`engineBestArrow`), close alternatives in thinner pale grey (`engineOtherArrow`).

### Bughouse reserve (lila's pocket)
- **Style:** lila's crazyhouse pocket on this app's surfaces: five square-sized slots (pawn to queen), 4px radius, flush with the board's left edge, then the turn dot and the seat's letter. What a player holds stands out: a held piece shows in full on lila's #888 grey with its count in white bold on lila's orange (#D64F00) in the slot's lower right; an empty slot is Raised Panel with the piece at 20% opacity. On the player's turn a slot brightens to #AAA under the pointer, a picked piece takes the board's selection green, and its drop squares are ringed on the board.
- **Add and take away:** while the pointer is over a slot (or one of its controls has focus), that slot shows a − in its upper left corner and a + in its upper right: a dark chip (`labHandStep`, 4px radius) with a white sign, two fifths of the slot within 16–24px. Hidden, they take no room, so the hands are only a square tall and the board gets the height; a − with nothing to take and a + at 16 are left out.
- **Player and clock:** a game read from a file has, at the right end of each hand's row, the player's name (Body Small, full ink; rating muted) over the seat's clock in 16px mono, 600; the clock of the player on move in full ink, the other muted. Under 40px of height the name sits beside the clock. The name is cut short before the clock ever is.

### Lessons
- **Start:** what is trained, its counts, the one or two ways to begin, then the lines. A control for the list is there only with a list it is for: a switch where there are two lists, a search over more than 12 rows, ticks while lines are being chosen. What is seldom wanted is behind the gear at the end of the counts, which shows it in the place of the lines.
- **Board:** larger than on Read and Edit, for it is all there is to look at. Its size may change when Train is entered or left, never during a lesson or between two.
- **Verdict:** on the board, as a badge, at once. The words beside it keep still: the prompt does not flicker through `Correct` between two questions, and only a miss changes it.
- **Motion:** a move slides in 200 ms, long enough to follow; a jump to another place or line does not slide. Nothing slides when the system asks for less motion.
- **Time:** the reply 0.3 s after a right move; longer only where there is something to read (0.7 s for a wrong move, 1 s for a finished line, 2 s when it says what was missed), and a correction as long as the player takes. Space ends any of them, and the button that does the same stands where the one control always is.
- **End:** what happened and what is next, in plain numbers. No praise, points or streaks.

### Reading card (signature)
- **Heading:** two lines at the left edge of the text, no more: the players or the line's title at 18px with the result after them, then where it was played and the opening in one muted line. What does not fit is on hover.
- **Style:** Reading Page card, 8px radius, 24px inset, the text in one column of at most 600px, centred in a wider card; under 360px the inset is 12px. Three voices: the main line's moves in ink at weight 600, its comments as paragraphs in ink, side lines a step smaller with their moves a shade quieter and their notes muted. A side line's short note runs on among its moves. A move's number is muted. The move on the board has the accent's tint. Mistakes are marked and clickable; no per-move evaluations in the movetext.
- **Side lines:** each behind its own 1px rule, 14px in, 8px from the fourth on, so that a line eleven deep can be followed; the rule of the line being read is a step lighter. The rule lights up under the pointer and folds the line; the muted `⌄` at its head shows only while the pointer is in the line. A folded line is `›` and its first move, muted, in the running text of the line it left; it takes no row of its own. Lines more than three deep start folded.
- **Still page:** folding keeps the lines on screen where they are, and the page turns only when the cursor leaves its upper two thirds.
- **Gap strip:** one line between the page and the edit strip, over a hairline, there only while it has something to say: what is missing in ink at the left, outlined buttons at the right, and the one filled button of the card, `Continue`, once the gap it asks about is answered. It comes and goes over the edit strip, so nothing under it moves.
- **Read | Edit | Train:** in Repertoires the card's foot starts with a compact `Read | Edit | Train` segmented button, in the PGN Viewer and Study with `Read | Edit`, then the four move arrows. It is the only control that opens and closes editing there, and turning it moves neither the board nor itself, but for Train, whose board is larger; the edit strip opens directly above it, so the strip has no Done of its own. The strip is the same in every mode and two lines high: undo and redo, the six marks on the move, and one more for the position whose menu names its eight in words, then the note in a one-line box that grows as it is typed in and never repeats what the moves over it say. The buttons are 28px squares joined in three 1px outlines (`strip_buttons`) with the corner of the note's box: the glyphs in ink, a mark the move has filled in Selection Grey, all faint where there is no move. Only what needs an answer (`Unsaved changes`, a save that failed) adds a line. While the Notes tab has the note, the strip has no second box for it. In the viewer and Study, Read keeps the board quiet, as a book, and Edit gives it the engine row and the move field; Repertoires keeps them on both, and Train has the lesson in the card and no editing.

## Do's and Don'ts

### Do:
- **Do** keep every gap on the 4 / 8 / 12 / 16 / 24 scale and every size in `lib/ui/theme.dart` (Bughouse's in `ui/bughouse_sizes.dart`).
- **Do** reuse the controls in `lib/ui/` (search_field, choice_field, number_field, field_row, check_row, toggle_chip, segments, tool_button, game_stepper, pane_header, list_fold, list_row, list_message, problem_line, progress_line, form_dialog, name_dialog, confirm_dialog, options_dialog, choice_dialog, cut_name, app_menu, menu_entry, longest_fit, action_context_menu, pane_tabs, selection, app_action). A stepper or choice sits in a `field_row` that names it; a set of on/off choices is `toggle_chip`s, which never grow a tick.
- **Do** write labels and tooltips behaviour-first: the first sentence says what the control does; the binding comes from `ui/app_keys.dart`.
- **Do** follow Lichess conventions for the board, arrows, explorer and engine lines.
- **Do** give feedback lines, rows and panes fixed heights so nothing jumps.

### Don't:
- **Don't** add a light theme, a system theme or an appearance setting.
- **Don't** use colour or icons for decoration; colour marks a chess fact or a state only.
- **Don't** use a dropdown menu the player cannot type into, or an ellipsis for a button.
- **Don't** report ordinary success: a change that saved, a list that loaded, what the player can see. Say what they cannot see (where a copy went) and what needs an answer.
- **Don't** write status sentences, filler empty states, rationale or history into the UI.
- **Don't** show text below 12px except board coordinates.
- **Don't** add shadows, glows, gradients or splash effects.
- **Don't** put an evaluation bar on the board or per-move evaluations in the movetext.
- **Don't** duplicate a control that already exists on the same screen.
