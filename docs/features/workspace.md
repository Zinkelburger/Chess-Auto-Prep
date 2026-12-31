# The workspace

The board, move list, engine and explorer that every board mode shares. Whoever
is reading a game, building a repertoire, studying or drilling works here, and
leaves with a position on the board and, where the mode allows it, a move,
comment or annotation written into the document.

Code: `lib/workspace/` — `Workspace` (`workspace.dart`, the owners as one
value), `DocumentSession` (`document_session.dart`: the document, edits,
held edits, scratch analysis board; its cursor and comment lines in
`DocumentCursor`, `document_cursor.dart`), `WorkspaceView` (`workspace_view.dart`:
the board column and the reading card; `WorkspaceHooks` in
`workspace_hooks.dart`, the board column in `board_column.dart`, how large the
board is in `board_room.dart`, the
navigation row in `nav_row.dart`), `BoardView` (`board_view.dart`), `MoveTreeView` (`move_tree_view.dart`),
`EngineAnalysis` / engine pane
(`engine_analysis.dart`, `engine_pane.dart`, `engine_settings.dart`),
`Explorer` (`explorer.dart`, `explorer_pane.dart`, `explorer_filters.dart`,
and `explorer_rows.dart` for the game row and result bar Openings in Players
shares),
the explorer's Book source (`repertoire_tree.dart`, `tree_pane.dart`), pane
tabs and layout (`workspace_tabs.dart`, `action_layout.dart`,
`action_panes.dart`), `BoardEditor` (`board_editor.dart`), the typed move
(`move_field.dart`, resolver `lib/chess/typed_move.dart`). Window wiring:
`lib/app/shell.dart`, `lib/app/window_columns.dart` (which columns are
out and how wide), `lib/app/window_keys.dart` (the window's keys and mouse
back/forward), `lib/app/window_actions.dart` (the menus and
settings), `lib/app/top_bar.dart`, `lib/app/mode_view.dart`
(`ModeView`; each mode's view in its own file), `lib/app/read_edit.dart`
(`Read | Edit`), `lib/app/save_held.dart`,
`lib/app/board_doors.dart`, `lib/app/train_doors.dart`, `lib/app/job_door.dart`,
`lib/app/document_tabs.dart`,
`lib/app/workspace_requests.dart`, `lib/app/analysis_requests.dart` (analysis
boards, Paste), `lib/app/import_requests.dart` (a file or the clipboard as a
repertoire), `lib/app/study_requests.dart` (`Add game to study`), `lib/app/layout_memory.dart`. Keys:
`lib/ui/app_keys.dart`. Architecture: [ARCHITECTURE](../ARCHITECTURE.md).

## Screen

Top to bottom, left to right:

- **Top bar** — Back / Forward (Alt+← / Alt+→; disabled when empty, the tooltip
  names the destination), the mode menu, headed by a search box that has the
  keys as it opens (typing leaves the modes it names, Enter goes to the one
  lit), then the menus of what can be done
  now: `File`, `Board`, in most modes one named for the mode's work
  (`Repertoire`, `Study`, `Game`, `Puzzle`, `Player`) and `View`, eight rows at
  most each. A menu with nothing in it here is not there, and what cannot be
  done for long is left out rather than shown off; so are the commands that
  have their control on screen (`Read | Edit`, the engine's switch, undo and
  redo on the strip, a pane's tabs). While one menu is open, resting on another
  or ← and → turns to it. Each menu is an outlined button with a `▾`. The window's status sentence in the middle; while a
  heavy engine job runs, its name with `· running` (`Expectimax search ·
  running`), which goes back to the mode and tab it runs in; the settings gear
  alone at the right end.
- **Tabs** — one row under the top bar, in the same place in every mode: a tab
  for each open file and analysis board, and one for each page visited
  (`Bughouse`, `Databases`, `Engine tournament`, `Players`). A tab that was
  seen goes only when it is closed or its document is deleted. Click a tab to
  go to it: a document comes up in its mode, a page as it was left. It is lit
  as the button goes down, before its file is read (`PaneTabs.lit`). Close it
  with its button, the middle mouse button or Ctrl+W; drag it to the place of
  another. The keys are a browser's, while typing too: Ctrl+T a new tab,
  Ctrl+Shift+T the one closed last, Ctrl+1 to Ctrl+8 that tab and Ctrl+9 the
  last, Ctrl+Tab and Ctrl+Shift+Tab (or Ctrl+PgDn and Ctrl+PgUp) the next and
  the previous, round the ends of the row and past one whose file cannot be
  read (`DocumentTabs`, `lib/app/document_tabs.dart`).
  - `+` opens a new analysis board as the last tab, every time. It belongs to
    the mode on screen; from a page or on Train it opens in Repertoires on
    Read. Like a browser's new tab, a board nothing was done on gives its tab
    to the document opened on it; one opened from elsewhere leaves it alone.
  - A tab says its document's short name; a repertoire's `Main` goes by the
    repertoire (`KID`; `KID · Main` while another of its chapters has a tab),
    and in Players the board a person was opened on and any file of their games
    by the person, the file on hover.
    A board with a trap looked at from a chapter says so: `Trap · KID`
    ([generation](generation.md)).
    Only tabs that would read alike say more: `KID · Najdorf`,
    `Viewer · Openings`, then the file or folder. On hover each says its mode
    and whole name (`Repertoires · KID · Main`). A file of the viewer is called
    what its list calls it (`King's Indian Defense Part 2`), and on hover what
    the file is called. A tab is 180 px at most; a name too long for it is cut
    in the middle where another starts alike or it ends in a number, so
    `Part 1` and `Part 2` stay in sight (`tabNames` and `tellingParts`,
    `lib/app/tab_names.dart`).
  - Closing the tab that is up brings back the one that was up before it, in
    its own mode. Closing the last leaves an empty analysis board, which has
    no close button while nothing is done on it. Closing a page loses nothing
    on it and stops none of its work: the mode menu, or Back, brings it back.
    A tab closed is closed whatever is asked for before the next one is read,
    and also while its own document is still on its way (`_TabClosing`,
    `lib/app/tab_closing.dart`). The last 25 closed since the app started can
    be brought back, each where it stood in the row and at its game and move,
    an analysis board with what was on it; edits held when it closed are
    offered as for any file.
  - Going to a mode brings back its own latest tab, at its game, move and held
    edits. A mode with none gets an empty analysis board: the same one goes
    along from mode to mode while nothing is done on it, so walking through
    the modes leaves one tab. A board made with `+` stays its mode's.
  - In Players each person has their own tabs: their board and their games,
    which come back beside them. Someone opened from the list gets a board of
    their own; stepping from one to the next takes a board along while nothing
    is done on it. Someone removed takes such a board with them, and the rest
    of their tabs stay, as analysis boards and files of the PGN Viewer.
  - Where the tabs do not fit they all get narrower, down to 120 px; then the
    row scrolls, with the mouse wheel or the trackpad over it, or the `‹` and
    `›` that stand at its ends (`Tabs to the left`, `Tabs to the right`; one is
    off where there are no more). A tab that comes up is brought into sight.
    Larger text widens both limits. A pane's tabs scroll the same way
    (`PaneTabStrip`, `lib/ui/pane_tabs.dart`).
  - A tab whose document has changes its file does not, held or refused by a
    failed save, has a dot in place of its close button, which comes back under
    the pointer; on hover it says `Unsaved changes`. An analysis board has none.
  - Each tab belongs to the mode that asked for its document, however long the
    file took to read (going to that mode meanwhile waits for it), or the one a
    handoff (`Open in Repertoires`, a pasted board, `Open study`) sent it to.
  - Each tab keeps its place, its held edits with their undo and redo, and
    those of edits already written. A file's tab coming back reads the file
    again, and keeps that undo only while the file is what the tab last wrote:
    a file changed outside meanwhile is shown as it is now, with neither. A
    file has one set of held edits, whichever of its chapters or games is up:
    opened from a list, it comes back with the ones its tab holds. While they
    wait in a tab that is not up, a rename, move or delete of the file and
    lines or chapters added to it are refused: `“X” has unsaved changes. Save
    or discard them first.`
  - A tab goes along with its document: renaming or moving the file, its folder
    or a chapter inside it renames the tab where it stands, with its undo, and
    Back and Forward follow. Deleting the document closes its tab, and the
    mode's next tab, or an empty analysis board, comes up. `Close file` closes
    the tab of the file on the board. A tab whose file is missing for another
    reason is passed over when its mode comes up, and the status bar says so;
    it closes only when it is picked, unless it holds unsaved edits.
- **List column** (the `«` at the end of its top line hides it; the slim rail
  with the `»` it leaves at the window's edge brings it back, clicked anywhere) —
  the mode's own list,
  or `Traps`, the searches' finds (View ▸ `Traps`,
  or `Traps` on the Expectimax bar), which are there too while a trap is on the
  board.
- **Board** — Lichess's chessground board: click-click or drag; only legal
  moves land; a pawn on the last rank waits for its piece. Coordinates are a
  setting (Settings ▸ Look). Selecting or dragging a piece tints its legal
  destinations as full squares, captures included; no dots or rings. The last
  move is highlighted. Right-drag draws an arrow, right-click a circle: green,
  Shift red, Alt blue, Ctrl yellow (Shift wins over Alt over Ctrl). Arrows use
  Lichess's geometry, a shaft a sixth of a square wide. The board shows the
  `[%cal]`/`[%csl]` shapes of the comment on the move under the cursor (the
  introduction's at the start), except over a comment's line or while part of
  the game is hidden. The engine's threat is a red arrow.
- **The board's size** (`board/board_room.dart`) — the same rule in every mode:
  as large as the height leaves over the game counter's row and the engine
  under it, whether or not there is a counter, in what
  the card leaves of the width ([the numbers](../../DESIGN.md#layout)). It
  changes with the window and `Lines shown`, never with a pane beside another,
  the engine going on or off, its gear, `Read | Edit`, a step, a note, a tab or
  something else taking the board. On Train the engine is in the card, and its
  room is the board's. Dragging the gutter between the board and the card sets
  another size, a double click brings this one back.
- **Under the board** — the game counter at the board's right edge where the
  document is one game of a file and the mode has one (a tight one reads `/120`
  for `of 120`), then the engine pane; without a counter the engine pane is
  right under the board. A move being typed has its box here, over what is
  there ([below](#actions)). The move's glyph and note are in the move list, and written in the edit
  strip or the `Notes` tab.
- **Engine pane** — in an outline as tall as what it shows: a labelled sliding switch (`Engine`), nothing beside it
  while it is off; while it is on the status
  (`Starting…`, `Depth 24 · 12 MN/s · 345M nodes · Stockfish 19`,
  shortened to fit; no depth shown past 100), the threat crosshair (`Show
  threat` / `Hide threat`); and always a gear (`Engine settings`: `Lines shown`, `CPU
  cores`, `Memory`, the same values as Settings ▸ Engine). Below, one fixed row
  per line: a score gutter (White's view, `+0.35`, `#5`) and the moves clipped
  to a row; a chevron (`Show full line`) opens it out. Resting on a move points
  at the line on the board (below); clicking plays the line up to it. The pane keeps its height
  on, off, paused or showing settings; in a low window that is two of its rows,
  and it scrolls to the rest. A
  quiet board (the viewer and Study on Read; Repertoires keeps its tools on
  both) keeps it blank until the engine
  is on, and a hidden
  puzzle answer keeps it blank too.
- **Reading card** — the pane tabs (`WorkspaceTab`: `Moves`, `Notes`, `Analysis`, `Game
  review`, `Solitaire`, `Train`, `Replies`, `Explorer`, `Expectimax`, `Audit`,
  `Puzzle`, `Game`, `Book`, `Filter`, `Openings`, `My book`, `About`; each mode
  lists its own). The card is one box, its foot with the arrows
  included; panes in it have a line between them. Moves alone has no tab strip,
  and its `+ Tools` is after the move arrows; the game or
  chapter heading is the top of the move text and scrolls with it.
- **Resting on a move** (`board/move_hover.dart`) — one rule for the explorer
  and its `Book`, Replies, Expectimax, engine lines, the fork line and the
  Databases table. A move that can be played from the board is drawn on it at
  once as a pale arrow, under the arrows the note holds, and floats nothing.
  A move further down a line draws the line's first move and floats the
  position it comes to. Nothing is drawn while an answer is hidden, or on a
  lesson's board; rows that come under a still pointer show nothing.
- **Floated board** (`board/line_preview.dart`) — resting on a move for 80 ms
  floats the position after it, 200 px, where the arrow above cannot show it:
  moves deeper in a line, and the move list and its comments. It
  hangs right under the move, from where the move starts, and over it where the
  window ends below; it has no outline and never leaves the window. The moves it
  covers can still be pointed at. In the move list a move that
  scrolls under a still pointer floats nothing, nor does the move on the board.
  The board goes as soon as the move it is of does: another game, an undo.
- **Move list** (`Moves`) — read like a book: the main line as running text,
  each comment on it a paragraph under its move (laid out: paragraphs, headings,
  quotes, bare-FEN diagrams, inline moves that play when they follow on; a
  course's `[--]` starts a paragraph), each
  variation an indented block after the move it replaces. In a variation a
  note of one paragraph up to 300 characters runs on with the moves, as books
  print it; a longer one, or one with a heading, quote or diagram, is a
  paragraph there too. Moves and words are in one face, as in a book: the main
  line's moves bold where there is a comment or a variation, its comments in
  the same size and ink, side lines a step smaller, their moves a shade quieter
  and their notes muted. The column is no wider than 600 px, in the middle of a
  wider card; a pane under 360 px has half the margin. Every variation has a
  rule of its own, 14 px in from the one around it for the first three and 8 px
  after that, so a line eleven deep still shows what it leaves and what goes on
  after it; the rule of the line the cursor is in is a step lighter. Indents
  stop once they take two fifths of the column.
  The page holds still while the cursor steps through its upper two thirds,
  and turns when it leaves them, putting the move a quarter of the way down
  with its note below; a click on a move in sight scrolls nothing, and `Start`
  goes to the heading. A pane made lower or narrower keeps the cursor's move in
  sight, unless the reader had scrolled away from it.
- **Folded side lines** (`reading/line_folds.dart`) — the `⌄` at the head of a
  variation, drawn while the pointer is in it, or the rule down its side, folds
  it away, as does `Fold this line` in a move's menu. Folded, it is its first move, muted, beside the move it
  replaces (`3. Nf3 d6! ›g5 ›h6`), and the line it interrupted reads on; a
  click opens it where it stands. The first move on screen that is still
  written keeps its height both ways, a line's first move as its folded name.
  The button at the end of the heading does it for every variation
  (`Fold all side lines`, which leaves the main line with its notes, then `Open
  all side lines`), as does a move's menu. The cursor going into a folded line opens the way to it;
  a line folded over the cursor has its tint. A game starts with its
  lines open three deep, and a line that leaves those folded: one click opens
  it with all that is under it. Where they come to more than some ten printed pages, as in a
  course's chapter in one tree, it starts as its main line. What is folded is kept
  for each document until the window closes and is never in the PGN; it goes
  with a study's chapter when that is moved, and with a file or course chapter
  when that is renamed. Not in the record of a solitaire sitting, which has no
  such button either.
- **Glyphs** follow the SAN in the move list: the six for a move, `=` (`$10`, `$11` and `$12`
  alike), `∞`, `⩲` to `−+`, and ChessBase's `□` only move, `⨀` zugzwang, `↑↑`
  development, `↑` initiative, `→` attack, `=∞` compensation, `⇆` counterplay,
  `⊕` time trouble, `∆` with the idea and `N` novelty; any other number in the
  file is kept and not drawn. The editing strip opens under it from Board ▸
  `Edit moves`, or with `Edit` at the card's foot in Repertoires, the viewer
  and Study (see [pgn-viewer](pgn-viewer.md) for `Read | Edit` and held edits).
- **Fork line** (`reading/fork_line.dart`) — under the moves, over the arrows or
  the edit strip, where the file
  goes on in more than one way from the board: `3... Nf6 a6`, the main move
  bold and first. A click goes to a move, and Enter takes the second. A game without variations has no such line but on
  Edit; there, and in a game with any, it keeps its height, blank between the
  forks. Not on Train.
- **Notes** (`notes_pane.dart`) — the note on the move under the cursor (the
  chapter's introduction at the start) as a page: one box the height of the
  pane in the reading prose size, named `Note on 9... b5` or `Note before the
  first move`. It is the same note the moves show under the move and commits
  the same way (leaving the box, Ctrl+Enter, moving to another move). While it
  is up the edit strip keeps no second box for it. Under a tool that is
  not about the move, such as `Expectimax`, `Replies` or `Audit` alone, the strip
  gives up its marks and note, and has only what needs an answer. Blank while part of the game is hidden.
- **Explorer** — a source row `Book | Masters | Lichess | TWIC | This file |
  My games` (one typeable `Database` box when narrow), `Filters` at its end for
  the chosen source's chips (folded by default; Lichess `Speed` and `Rating`,
  defaults Blitz/Rapid/Classical and 2000/2200/2500; TWIC `Classical OTB only`
  with `Download TWIC` and `Search in Databases` beside it; none for Masters).
  Beside the `Database` box these are symbols on its line, the filter's blue
  while its chips are other than they start. One line names the board's opening
  (`C60 Ruy Lopez`, from the bundled lichess book by position; it keeps the
  last named one and is blank, same height, before the first). The table:
  `Move`, `Games` (count and share, `<1%`; the count alone, the share on hover,
  in a pane under 300px, where the bar has its room),
  `White / Draw / Black` bar (`W / D / B` when narrow; no bar under 240px), a `Σ` totals row; no rating column, no sorting.
  A quiet tick beside a move says the player's book plays it here: any chapter
  of the book in use, matched by position, and the open repertoire chapter as it
  stands, in the book or not. It is the book of the chapter's own side however
  the board is turned, and of the side at the bottom for a game or an analysis.
  At the opponent's turn a move that comes by another order to a position the
  book answers is ticked too. Resting on the tick names the chapters and shows
  their notes (`In Petroff: the solid way`; `In French · Winawer` for a chapter
  of another repertoire; three chapters, then `In 2 more chapters`). Moves the
  book plays that this source has no game of follow the listed ones, `–` for
  `Games` and no bar; where the source has no games at all, or cannot be
  reached, they stand under its sentence.
  Under it, the games here (Masters 15, Lichess four top and four recent, TWIC
  12: the strongest played by each move, then the newest by date, each with
  at least half the room when it has the games; with `Classical OTB only`
  only classical ones), the players by surname and the whole names on hover.
  `This file` and `My games` show `40 games` / `12 of 40 games`.
  `This file` is read when the file opens; one of more than 8 million characters
  when the explorer first shows it, counting its games as they are read.
- **Explorer `Book`** — the book in use as an explorer (see
  [Repertoires](repertoires.md)); every repertoire while none is chosen. For the board's position,
  every move any chapter of the book for the board's side plays, matched by
  position: `Move` · `Lines` · `Goes on` · `Found in` (a click opens that
  file there); a pane too narrow for all four drops `Goes on`. While it is up the board is free: a move the file does not play
  is shown, never written, and the header reads `Off the file: …` with a
  take-back and `Back to the file`; the engine follows the free board, while
  Replies, Expectimax and the other explorer sources stay on the file's
  position (they read `DocumentCursor.fen`, not `RepertoireTree.fen`).
- **Panes** — the pane's `+` (`Open tools and arrange panes`) lists the
  mode's tabs, then in the viewer and Study `Engine on` / `Engine off` with
  its key, then with several panes `More room` / `Less room`, `Close pane`
  (any pane but the first) and `Join all panes`. A right click on a
  tab's name there opens it in a pane of its own (`Split right`, `Split below`).
  Up to four panes, none ever without a tab. Dragging a tab shows `Move
  here` / `Split right` / `Split below` targets; releasing elsewhere cancels.
  Right-click a tab (or Shift+F10) to close it (`Close tab`, also
  middle-click), move it to a named pane, split or join. A secondary pane's
  last tab closing closes the pane; when the main pane empties, the other
  pane's tabs come to it. Drag the gap between panes to resize. Panes side by side with less than
  their least width stand one above the other until the card is wider.

## Actions

**Play a move** — board, typed, or an explorer row → an existing move
only moves the cursor; a new one at a branch point is added as the last
variation, with no notice even when it transposes. Whether it goes into the
file is the mode's rule for every edit made by hand (next).

**What an edit made by hand does** — a move, a note, a glyph, a drawing, the
move menu's changes, the side, undo and redo follow one rule per mode
(`HandEdits` in `session_results.dart`; each `ModeView` names its own):

| Where | Edits | Drawings |
|---|---|---|
| Repertoires, viewer and Study on Edit | written as made | written |
| The same on Read; Players | held until saved | stay on the board; held with the unsaved changes, once there are any |
| My games, on a game | written as made | stay on the board |
| Repertoires on Train; a puzzle in My games | none taken | stay on the board |
| An analysis board, in any mode | taken, no file | taken |
| Any of these while the board shows something else (`BoardHold`), or a game is being guessed | none taken | stay on the board |

Edit chosen means that edits are written. A document that comes up with held
edits, from its tab or the list, is therefore on Read, and so is a file this
app may not write (one outside Documents); the next one it can write is on Edit
again. Turned to Edit by hand, a read-only file takes marks and notes, held:
the switch says so on hover, and `Save` asks where they go.

An edit made by hand only ever changes the move the board shows. A lesson, the
explorer Book's free board, another answer to a puzzle and the Analysis tab's
board each have the board in the document's place, and the document behind
takes none until they let go; the Analysis tab's board takes its own. The open
edit strip keeps its height meanwhile, with Undo and Redo
off, and the glyphs and the note blank. Under a lesson the document's move stays
too: the arrows under the moves, their keys and `Flip board` are off, and Esc
leaves the lesson. A step in the file gives the free board back to it.

Where none are taken the moves' menu, `Edit`, Undo and Redo are off, a move the
file holds is followed, and anything else is answered on the edit strip:
`Training does not change the file. Switch to Edit to change it.`, or off the file on the free board, `The board is off the file, so nothing
in it was changed. Go back to the file to edit it.` A note still being typed
when the mode changes, or something else takes the board, goes where it was
typed to go, and `Retry save` finishes an undo or a redo begun in another mode. A command that names what it changes (renaming a line in a list, rating a
puzzle, a game review) is not an edit made by hand.

**Type a move** — with no text field in use, a move's first letter (a–h, N, B,
R, Q, K, O or 0) opens a box over the row under the board with the letter in
it, whatever else has the focus; it moves nothing and is gone once the move is
played, when it is emptied, on Esc, and when the focus goes elsewhere. SAN or UCI in any case (`nf3`, `g1f3`, `0-0`, `e1h1`,
`e8=Q`, `e7e8q`, `N1f3`; marks and needless disambiguation optional) → played
the moment the words name one legal move that longer words could not turn into
another; Enter plays the one move left (a bare promotion is a queen). Moves
may be typed one after another, faster than the board shows them, and an Enter or
Space within a second of the last letter only ends the move. Words no
move is written as turn the box's outline red beside `That move is not legal
here.`, and Enter on words that fit several says `Specify the full move, such as
Ngf3.` F flips the board: at once where no move starts with f, else after a third of a
second without another letter, so `f4` or `fxe5` is typed with the board
still. Finished within two seconds, a slower one turns the board back and is
played all the same. Tab opens the box before anything is typed, from the
board, a list or a note, which keeps its words; F is a letter there from the
start, and the arrows still step while it is empty. In any other field Tab goes
to the next control, as it does while the board takes no move, and Shift+Tab
always goes to the one before. What is typed in a note, a search or any other
field stays there; a click on the board ends it and the letters are moves again.
In a lesson that asks for a move the letters are the move's, F too. Settings ▸
Shortcuts lists it as `Play a move by typing it`.

**Move menu** (right-click a move, Shift+F10) — `Promote variation` (the variation
the move is in, one place up) and `Make main line`, both off on a main-line
move, `Delete from here` (no confirmation; Ctrl+Z restores), `Remove
shapes` (a move whose comment has arrows or circles), `Fold this line` (a move
in a variation), `Fold all side lines` or `Open all side lines`, `Copy line PGN`, `Copy FEN`. While the pointer or the arrow
keys are on `Promote variation`, `Make main line`, `Delete from here` or `Copy
line PGN`, the moves it would act on are tinted. Plus the mode's entries (`Comment this move` and `Add line
to study…` in the viewer and Study, the [quiz markers](study.md) in Study). `Comment this
move` turns to Edit with the caret in the move's note.

**Edit a note or glyph** — `Edit` at the card's foot in Repertoires, the viewer
and Study, or Board ▸ `Edit moves` elsewhere and on the Analysis tab, opens the
strip, two lines high: undo and redo, the six marks on the move and `±` (`Judge the position`, whose menu says in
words what each of its eight marks means; the button shows the one the move
has), each a box, filled while the move has the mark and faint where there is
no move; then the note. The note's box is one line named for
its move, `Note on 9... b5`, or `Edit note on 9... b5` where there is one: its
words are in the moves right over it, and in the box from the click that starts
typing, up to six lines of them. The caret starts after them, or where it was
when a menu or another window took the keys; an undo in the box goes back over
this note alone. A change that is written says
nothing about it, and the strip keeps its height. Only what needs an answer has
a line over these: `Unsaved changes` with `Discard` and `Save` once there are
held edits, a save that failed, a file that changed on disk. The `Notes` tab from a pane's `+` gives the note a
whole pane. The comment field edits the prose only; machine
tokens are re-attached after the prose on save, clearing the prose keeps them,
and a comment left empty is removed rather than written as `{}`. Clicking
another move while typing goes there in one click, and the note stays on the
move it was typed for. A note the file cannot take (one with `}` in it, or on a
game that could not be read whole) is not written; its words are in the field
again whenever it is on that move, with the reason on the edit strip, through
other moves, chapters, files and modes, until they are put right or taken back.
Closing the window with one asks first and shows its words.

**Undo and redo** — Ctrl+Z, and Ctrl+Shift+Z or Ctrl+Y (Cmd on a Mac), the
strip, or the Board menu while the strip is shut and there is something to step
to. Both step through the analysis board's last 200 changes, the
last 100 held edits and a file's last 100 saves; a file over half a megabyte
keeps fewer saves, at least 20. A step over a file is a save of its own: refused when the
file changed underneath, and one that failed is offered again. Any new edit
drops what could be redone. A step leaves the board turned as it is. A text
field with focus undoes and redoes its own typing.

**Draw shapes** — a drawing is written into the move's comment on the
analysis board, on Edit (the table above), and on Read once there are unsaved
changes, which it joins; elsewhere it stays until the position changes. Drawn twice a shape
goes; another colour recolours it. A left click on the board wipes only a
drawing that is in no comment; the comment's shapes and the threat stay, and
no click changes the document. `Remove shapes` in the move's menu takes all of
a move's shapes out.

**Engine** — the switch, or `Engine on` in the `+` where reading hides it →
starts or retries a
failed start. The switch is remembered (`engineOn`): a launch starts the
engine when it was left on, and a mode that turns it off to hide an answer
(a puzzle, a lesson, solitaire) does not change what is remembered. Changing cores or memory
restarts it; lines apply to the next search. Show threat (setting
`engineThreat`, off by default) runs a depth-12 search of the turn-passed
position just before the position's lines and draws its best move red; a
stopped search's answer is dropped. The engine is told the moves that led to
the position (the file's, a comment line's, the free board's), so it sees a
repetition. While a search, its lines, an audit or a game review runs, the
engine goes on, on an eighth of the machine's cores (at least one, never more
than `CPU cores`; paused on a single core), and the status ends `Slower while
searching`; the job's engine starts without those cores whether the board's
is on or not, so its results never depend on it. An engine tournament pauses
it (`Paused while a tournament runs, to keep it fair`), as do modes that hide
an answer. A failed start shows its reason in the status.

**Explorer** — pick a source → the table reloads and the choice is kept in
`settings.json` (the viewer starts on `This file` in its own explorer). A
row click plays the move. A listed game is fetched, kept as a file under
`pgn_collections/explorer games/` (an existing copy is opened as it is) and
opened in the PGN Viewer at the ply on the board; a `This file` game is put on
the board in place. Problems, each with one way out: `Could not reach the
Lichess database — it needs a connection.` (`… TWIC works offline.` when it is
there) with `Try again`; `Lichess is rate-limiting requests.`; `Log in to
Lichess to use the opening explorer. …` with `Log in to Lichess` and `Use
TWIC`; `Download the TWIC database to explore master games offline.` with
`Download TWIC` (see [databases](databases.md)); `The classical
index for this database is not built. Turn off Classical OTB only to see all
games.`

TWIC's table counts each game's first 15 moves (`bookPlies`). Past them, and
at a position none of its games had reached by then (a set-up ending, a rare
line), the games themselves are gone through (`WholeGames`, the
[Databases](databases.md) search; under a second or two) and the strongest
listed. That needs every game indexed; until then an empty answer reads `No
TWIC games reached this position by move 15.` (`No classical TWIC games …`)
or, past it, `The TWIC table stops at move 15.`, and rows a quicker order
reached carry `Only games that got here by move 15 are counted.` `Search in
Databases`, beside `Download TWIC` over the table, opens Databases on the
board's position, with the moves that led there and `Game type is Classical`
with the filter on.

These answers are kept until the master games change: a download, an import,
an indexing run or a delete drops them and the board's position is asked again.

Past move 25 an empty `This file` or `My games` table reads `Only the first 25
moves of each game are counted.`

**Analysis board** — a document no file holds (`DocumentSession.isScratch`,
`lib/chess/pgn/analysis_board.dart`): moves, variations, comments, glyphs, undo
and redo work as on a chapter; the strip says nothing of saving. Each board in a tab
is kept by the app a second after it changes (`BoardMemory`,
`lib/app/board_memory.dart`) and is there at the next launch, in its place
among the tabs, at its move and the same way up; its undo is not. Closing its
tab forgets it, and one with nothing on it is not kept. The row of tabs' `+`
opens an empty one. Ctrl+V (`Paste PGN or FEN`) puts a pasted PGN (first
game, variations and comments kept; `Pasted the first of N games.` when
there were more), bare moves or a FEN on a new analysis board from any mode
but Databases, whose own board takes it;
a game with a move that cannot be read comes as far as it was read, with its
variations, comments and players (`Pasted the game as far as it could be
read: …`), except that in Repertoires a PGN becomes a
repertoire (File ▸ `Paste PGN as repertoire`; there Board ▸ `Paste FEN`
takes a FEN only). The link of a public Lichess game brings that game, in
Repertoires too, seen from the side the link says and at its move
(`…/AbCd1234/black#23`); `Could not get that game from Lichess. Check the link
and the connection.` An answer that comes once another game, file or mode is up,
once more of a game being guessed was played, or after another link was pasted
is dropped. A game with no moves says so, and another address says `That link is
not to a Lichess game.` A FEN may be quoted, a `[FEN "…"]` tag or cut short; one that cannot be
played says why (`Not a playable FEN. …`); `Nothing to paste: copy a PGN or
FEN first.` Ctrl+N / `New analysis tab` opens the `Analysis` tab: a scratch
copy of the whole current game at the cursor, facing the same way, that never
writes the source. Its Read or Edit is its own, starting as the source's, so
turning on Edit there leaves the source's held edits held. A move or an undo
made while the copy is still on its way is not taken, so it never lands on
the source. While that tab is up, paste and set-up fill it instead. In
Repertoires `Save to repertoire` and in Study `Add game to study` ask where,
then a chapter name; `Save to repertoire` also offers `New repertoire`,
which asks its name and makes the board's lines its first chapter, and a name
typed into its list that no repertoire has is offered as `New repertoire
“<name>”`, made at once; the chapter
opens at the move the board was on. Closing the window forgets analysis boards.

**Edit position** — Board ▸ `Edit position` → the
board editor (`Edit position`) on the board's position, same way up:
spare strips `[pointer] K Q R B N P [bin]` above and below (swap with the
flip); a spare dragged lands, clicked becomes a brush that paints every square
pressed or stroked; right-click empties a square. Beside it: side to move,
Start position, Clear board, Flip board, castling boxes (enabled only with
king and rook at home), `En passant` as `None` plus the candidates where there
are any; under it the
FEN, which sets the board as soon as it reads (`Could not read that FEN.`).
An illegal setup names its reason while `Use this position` waits. The result
is a new analysis board. The same editor is embedded in Study's new-chapter
dialog and the tournament's position dialog.

**Where the app opens** — on the mode and the file the last run was left on
(`lastPlace` in `settings.json`: mode, whether Repertoires was on Train, path,
chapter, game and the person open in Players; written when the place changes). A file gone since leaves
that mode on an empty analysis board, with nothing said. Players opens at
the level it was left on, and reads the person's games when the mode is first
shown; a person removed since leaves its list and is logged. The files in the
other tabs, and the pages', come back beside it in their order (`openTabs`), each read when its
tab is picked; one that is gone or cannot be read is left out and logged.
Analysis boards do not come back. The first launch opens Repertoires.

**Back / Forward** — the arrows in the top bar, Alt+← / Alt+→, or the mouse's
back and forward buttons. A mode switch or a jump into Repertoires (`Open in
Repertoires`, a book move's file, a lesson left for its file) is remembered
with its file and position, whether Train was up, or which analysis board was;
Back reopens them, with unsaved reading edits their tab kept, in a new tab when
theirs was closed; an empty board closed since is not brought back, only its
mode; for a file gone since, the mode comes with its latest tab and the status bar says so. Up to 30 places;
the tooltip names the place.

**Full screen** — F11 or View ▸ `Full screen`, every mode.

**Layout** — panes, open tabs and board size are remembered per mode and
document in `settings.json` `workspaceLayouts`; a chapter never arranged
starts as its repertoire was last arranged. View ▸ `Reset layout`
restores the mode's default. The board and the panes are
resized by dragging their dividers (a pane also from its `+`: `More room` /
`Less room`). The list column goes no wider than leaves the board and
the panes beside it their least width, and gives way when the window shrinks.
In a low window the board gets smaller; the rows under it keep their width.

### Keys

Every binding is an `AppKey`: handlers bind it, tooltips name it and Settings ▸
Shortcuts lists it. Board: ←/→, Home/End (also PgUp/PgDn), Enter (into the
variation at the cursor), Esc (out of the variation, then the edit strip
where there is no `Read | Edit`, then a sitting), F flip, Tab move box, Ctrl+Z undo,
Ctrl+Shift+Z or Ctrl+Y redo, Ctrl+S save, Ctrl+Enter finish a comment,
Shift+F10 or the Menu key for a move's or tab's menu. Window: Ctrl+,
settings, Ctrl+O open, Ctrl+V paste (PGN or FEN), Ctrl+N Analysis tab,
F11 full screen, Ctrl+T / Ctrl+Shift+T / Ctrl+1–9 / Ctrl+Tab / Ctrl+Shift+Tab / Ctrl+W the row of tabs, Alt+← / Alt+→ history, Space play / show solution, ↑/↓ next or
previous game or puzzle. Training: Space, ↓, Esc, 1–4. Board-square keyboard
focus: arrows, Enter/Space, Esc. A text field with focus keeps its keys, but
for Ctrl+S, Ctrl+O, Ctrl+,, F11 and the keys of the row of tabs; Esc clears a list's search box,
and leaves it once it is empty. An open menu or list of suggestions has every
key, but for F11 over suggestions: Esc closes it and nothing else, and no key
reaches the board.

## Data

- **The document is the PGN.** A comment is kept whole in the tree so it
  round-trips byte for byte; only display strips `[%…]` tokens
  (`lib/chess/pgn/comment_text.dart`). A round trip must keep `[%eval]`,
  `[%pv]`, `[%clk]`, `[%cal]`/`[%csl]`, `[%tstart]`/`[%tend]`, the review
  markers and the app's generated metrics (`[%score]`, `[%expectimax]`,
  `[%cumProb]`).
- **Settings** are global across boards (`settings.json`): coordinates,
  figurines, engine choice, cores, memory, lines, threat, the engine switch,
  explorer source and chips, layouts, the last place. See [settings](settings.md).
- **Engine cache** — `<support>/eval_cache.db`, SQLite `evals(fen,
  eval_cp_white, depth, created_at)` keyed by the four-field FEN, White's view,
  deeper wins. Read and written by
  fixed-depth jobs (the Expectimax search, chapter audit); the engine
  pane neither reads nor writes it.
- **Lichess explorer** — `explorer.lichess.org` with the saved token (it
  answers 401 without one); 15 s timeout, 100 ms minimum gap, 3 attempts; a
  429 shuts the door for 60 s, then doubling to 240 s, during which every
  position answers `Lichess is rate-limiting requests.` at once. Asked only
  while an Explorer tab shows it, a quarter second after the cursor rests; not past ply 50, nor deeper after
  three empty answers in a row on a line (TWIC, on this machine, is asked
  everywhere). Answers cached in memory only (2000
  entries); nothing on disk.
- **Local sources** — TWIC reads `master_games.db` with no network; a search
  through whole games stops when the board moves on; `This
  file` indexes the open file's main lines to ply 50 (`indexedPlies`) and
  lists 100 games; `My games` reads the downloaded games. An account whose
  games cannot be read is left out and named (`Could not read your Lichess
  games.`, with `Try again`); the others still answer.
  Both are built once and answered from memory.
- **Book source** — files indexed once and re-parsed only when their bytes
  change; each chapter of a course file indexed from its own games; the open
  file read live.
- Repertoires, PGN Viewer, Study and My games read and write through this,
  and share the machine with jobs (`EngineJobs`).
