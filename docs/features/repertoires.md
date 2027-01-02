# Repertoires

The mode where the user keeps, builds and trains their opening repertoires:
every repertoire folder and its chapters, the opening books made of them, and
one card that is turned between reading the open chapter, editing it and
training it. They leave with a chapter that answers more of what opponents
actually play, and with the lines due today reviewed.

Code: `lib/features/library/` (the `Library` owner, `LibraryPanel`,
`OutlinePanel`, `ChapterOutline`, the menus' rows in `repertoire_menu.dart`,
where chapters stand and go in `chapter_places.dart` and
`chapter_order_drag.dart`, where one starts in `chapter_start.dart`,
line transfers, deleted chapters, version history, PGN drop),
`lib/features/books/books_panel.dart`, and
`lib/features/trainer/due_today.dart` with `training_problem.dart`; wired by
`RepertoiresView` and `TrainingView` in `lib/app/repertoire_views.dart`,
`TrainDoors` in `lib/app/train_doors.dart` and the columns in
`lib/app/shell.dart` and `lib/app/window_columns.dart`. Shared owners:
`DocumentSession` and `DocumentSaver` (`lib/workspace/`), `Books` and the chip
in `lib/workspace/book/`, the Replies tab (`replies.dart`, `replies_pane.dart`,
`gap_hunt.dart`, `gap_tour.dart`, `gap_walk.dart`), the Audit tab
(`chapter_audit.dart`, `audit_pane.dart`, `lib/chess/audit/`),
`lib/storage/chapter_files.dart` (with `chapter_directory.dart`,
`chapter_order.dart`, `chapter_tree.dart` and `deleted_chapters.dart`),
`pgn_document_store.dart`, `training_records.dart`,
`book_list.dart`, `book_file.dart`, `book_references.dart`, and
`lib/chess/pgn/` (chapter, sections, import, LineID pins). Training itself is
[training.md](training.md), the Expectimax tab [generation.md](generation.md),
the shared board, tabs and engine [workspace.md](workspace.md).

## Screen

Mode menu: `Repertoires` (group `Preparation`, with `Players`). One column on
the left, then the workspace. While a whole-file repertoire chapter is open the
column has two pages at every window width, `Repertoires` (the list) and
`Chapters` (the outline of the open repertoire).

- **Card foot** — `Read | Edit | Train`, the one switch for what is being done
  with the chapter. Read and Edit share a card; Train has its own tabs and
  panes. The board stays as it was between Read and Edit and is larger on
  Train, at one size for as long as Train is up.
- **Top line** — `Your repertoires`, or the two pages' tabs. `Training progress
  could not be read` with `Try again` stands under the line while that is so.
- **Search** — `Search repertoires` filters names as typed; at its end a `+`
  (`New repertoire`). They come with the first repertoire. `Edit opening
  books` and `Deleted chapters` are in the File menu.
- **Repertoire row** — chevron, name, `2 due` when lines are; how many chapters
  it has is on hover. A right click has `Train this repertoire`, `Rename`,
  `New chapter`, `Delete`. Rows are sorted by name. Expanding shows the
  chapter rows; the open chapter is highlighted, and while its repertoire is
  folded that row's name is bold. A double click types over the name.
- **Chapter row** (in the list) — name, `2 due` when lines are; a chapter that
  is in another stands in from it, and one that has others has a `⌄` that hides
  them. A right click has `New chapter inside`, `Starting position`, `Rename`,
  `Move up`, `Move down`, `Move to` (a chapter of the repertoire, its top, or
  another repertoire, picked from a searchable list), `Version history` and
  `Delete`. Dragging it puts it beside another chapter or in it. Row actions are disabled while
  another catalog change runs.
- **Deleted chapters** — in place of the list: `Back to repertoires`, one row
  per chapter with `Restore`; empty: `Chapters you delete can be restored
  here.`
- **List states** — `Reading repertoires…`; `No repertoires yet.` with
  `New repertoire`; `Nothing matches "q".`; `Could not read your
  repertoires.` with `Try again`; a folder that could not be read is named
  above the list
  (`<name> could not be read: <reason>`).
- **Outline header** — `Find a chapter or line`, a filter toggle (`Show only
  lines through the board position`) and a `+` (`New chapter`), shown once
  the repertoire has a chapter.
- **Outline chapter row** — name (bold when open; muted for a
  draft), `Proposed` for a draft or `3 due` when lines are, and how many lines
  it has on hover. Its menu is the one it has in the list, it is dragged the
  same way, and a double click types over its name.
  The moves a chapter starts after are under its name, for one in another only
  those past that one's start, and none where the name says them (`4. d4`).
  Opening a chapter in a folded one shows it. Lines may be dropped on any chapter but the open one.
- **Outline line rows** — the open chapter's lines by name, the end of a name
  kept when it does not fit (`2.Nc3 Nf6… #7`) and the moves on hover; a line
  that shares its name with the others is shown by its moves. A search shows
  the lines it finds in closed chapters the same way. A double click types over
  the line's name. A right click has
  `Move to chapter`, `Rename line`, `Delete line`, `New chapter`.
- **Outline states** — `No chapters yet.` with `New chapter`; `Nothing
  matches "q".`; `No line reaches this position.`; `No lines yet.`; `Some
  chapters could not be searched.`
- **Outline on Train** — lines and chapters are there to go to, not to rename,
  move or delete (a chapter's menu keeps `Version history`); `New chapter`
  turns the card to Edit. During a lesson only the chapters' names are shown.
- **Line move not finished** — `Retry save` and `Discard` over the rows while a
  cross-file line move is unresolved.
- **Opening books** — in the list column in place of the repertoires, with
  `Back to repertoires`. Every book by name, `In use` beside the active one,
  and a `+` (`New opening book`); under them the one picked: its name, a pencil
  (`Rename opening book`), a bin (`Delete opening book`) and `Use` or, on the
  one in use, `Stop using`, which a book's row has on a right click too; then
  `Search repertoires and chapters` and every repertoire with a tristate box
  and `2 of 5`, expanded to its chapters, each with a box and `Open this
  chapter`. Draft chapters are not listed. `Updating book chapters…` while
  chapter moves rewrite the books; a save problem is a problem line with `Retry
  save`. With none: `An opening book is the repertoires and chapters you mean
  to play.` with `New opening book`.
- **Workspace** — board and the action panes; on Edit the strip under the
  panes has the move's note, at the start the chapter introduction. Read and Edit open one pane at
  any width, with the tabs `Moves` (up) and `Expectimax`; a tool picked from
  its `+` is one more tab, and a tab splits off to stand beside or under the
  others (`Split right`). A layout saved while Moves and Expectimax stood side
  by side by default (2.1.2 and before), its divider not moved and no tool opened, opens as the tabs with its
  board size and book kept; any other saved layout opens as it was left. The book
  button under the panes opens the Explorer under the moves, shut at first, and
  brings the moves up first where another tab has their place. Also
  available from a pane's `+`: `Notes`, `Replies`, `Audit`, `Analysis`, `Game
  review`. Train opens one pane with `Train` and `Moves`.
- **Gap strip** — on Edit, one line under the moves while the chapter leaves
  likely replies of the opponent's unanswered, and gone when it leaves none. At
  such a position it names them, `Missing 4. O-O, c3, d4`, as many as fit;
  elsewhere it counts them, `6 unanswered replies`. Beside it `Fill gaps` and,
  where two or more are missing at the board's position, `Make chapters`. At
  rest it is there while Moves is up; during a round, on every tab. In a narrow
  card the buttons stand under the words.
- **Replies tab** — status line `87% covered · 4 gaps · Maia 2200` (the
  opponent model and its rating, `DSC 2200` with DSC; a narrow pane drops the
  model first, then the word `covered`, and resting on the line says all of it and what
  covered means), a `Next gap` button, then under `Played`, `Their reply` (`Our
  move` at ours) and `Covered` one row per move, most likely first: share (`<1%`
  below one), move, a tick when the chapter plays it, or the name of the chapter
  that answers it (`Petroff`, `this chapter`; another repertoire's says whose it
  is), each with how much of what they play from there is answered (`18%`), or
  `gap`. Both the line and the rows speak from the board's position on, by every
  chapter of the opening book in use: the ones the Explorer's ticks come from,
  the open chapter and the chapters in it. They are looked for from where the
  chapter starts. An answer in any of them counts, and what it leads to is
  followed into its chapter. A reply nobody wrote is no gap where a move of ours
  comes back into the book; resting on the name says which (`Nc6 comes to 40)
  Four Knights`). Where the open chapter has two moves of ours the weaker counts;
  among other chapters' moves the best does. Of a chapter's position too rare to
  need an answer the line says `Under 1 in 50 games`. The shares covered
  come from the walk that finds the gaps, blank while it runs; a reply it left
  out as too rare reads `–`, and where it left out all of them there is no
  `Covered`. At our move, once any move there has a
  stored score from a search, a column says it (`expected
  +0.23`, from White's side), or `not
  searched`. Resting on a row draws the move on the board;
  clicking plays it. Empty: `Open a chapter to see what they play.`
- **Audit tab** — an `Audit` button (`Stop` while running), a `ChessDB` chip
  (off; `Also ask ChessDB for good replies (sends positions)`), a status
  (`Checked 212 positions · 3 findings`, `Stopped at k of N positions ·
  Audit again to finish`, `ChessDB stopped answering · Audit again to
  finish`), then one row per finding: `12.Nxd5?  Mistake` over `loses 3.2 ·
  best e3 · 1 in 4`, or `3…e6  Strong reply` over `their best · Maia 4% ·
  always · no answer` (the share under the opponent model's name, `DSC 4%` with
  DSC; `ChessDB` at the end of one it gave). A narrow pane keeps the first
  facts whole and has all of them on hover, and its status is shorter (`Checked
  212 · 3 findings`); `Dismiss` per row and `n dismissed` / `Restore`
  under the list. Before a run: `Audit checks your moves and the good replies
  the chapter misses.`; nothing found: `Nothing found.`

## Actions

The menus: File — `New repertoire`, `New chapter` (once a repertoire is open),
`Open PGN file` (Ctrl+O), `Paste PGN as repertoire` (Ctrl+V), `Save a copy…` (a
copy beside the file, under a name asked for) or, on the analysis board, `Save
to repertoire`, then `Version history` of the open chapter, `Deleted chapters`
and `Edit opening books`; Board — `Flip board`, `New analysis tab`, `Edit
position…`, `Paste FEN`, `Copy FEN`, `Copy game PGN`; Repertoire — what there is
to train now (`Review 12 lines due`, else `Learn new lines`, or `Resume the
lesson`; gone with nothing to do), `Expectimax from here`, `Add to <chapter>` (on a draft), `Fill gaps`, `Make chapters`, `Audit this chapter`,
`Play as Black` / `Play as White`, and `Rename`, `Move`, `Delete`, which ask
whether the line, the chapter or the repertoire is meant; on Train `Learn` and
`Review` in their place. On the analysis board Repertoire has the first two.

**New repertoire** — list `+` or `New repertoire` → `Create repertoire`, which
asks for the name and `Which side is it for?` with a button for `White` and one
for `Black` (`Pick White or Black` when neither was) → `<name>/Main.pgn` with
that side, opened at once → `A repertoire named "X" already exists.` /
`Could not create the repertoire.`

**Import a PGN file** — File ▸ `Open PGN file` (Ctrl+O) in this mode, or a
`.pgn` dropped anywhere on the window → a new repertoire named after the file
(illegal characters become `_`, trimmed, then ` (2)`, ` (3)`… until free;
`Imported repertoire` when the name is unusable), opened on its first chapter.
Variations become separate lines (a finished game — a result in its `Result`
tag, or after its moves when it has none — stays whole, and so does a game
that could not be read whole); a file with two or
more chapters (Lichess `ChapterName`, Chessable player headers) becomes one
course file. A game with no `Event` tag, or moves with no tags at all, is a
game too. A file under this app's own heading (a restored version) keeps the
chapters its `[ChapterName]`s give it, or the one its heading names, with its
side, `// Root:` and `// Draft`, and its lines left with no moves, which any
other import leaves out. It is written in a hidden staging folder and moved into place →
`That PGN has no moves to train.`, `Could not read that file.`,
`Could not import the repertoire.`

**Paste PGN as repertoire** — File or Ctrl+V (not on the analysis board,
where Ctrl+V pastes onto the board) → the same import, named
`Pasted repertoire` → `Nothing to paste: copy a PGN first.`

**Read | Edit | Train** — the switch at the foot of the card. Read and Edit
keep the viewer's rule ([pgn-viewer](pgn-viewer.md#actions), **Read and
edit**). The mode opens on **Edit**, where every move is written as it is
played, or on Train when the app was closed there. On **Read** moves tried,
notes and glyphs, `Play as Black`, moves added from Replies or Audit, and
lines renamed, deleted, folded or reordered in the outline are held until
`Save`; the board keeps its engine row. What changes the list is
written at once on either side, and refused while the chapter has unsaved
changes (`“X” has unsaved changes. Save or discard them first.`): a course
chapter renamed or deleted, lines moved to another chapter, a draft's `Add
to`. A chapter file can be renamed or moved with its unsaved changes.
**Train** trains the chapter on the board and changes no file: training keeps
to what is saved, and says `Unsaved changes in “X” are not in the training
until you save them.` Leaving a lesson for Read or Edit pauses it and puts its
line on the board at the move it had come to, so `Edit` is how the line being
trained is annotated; `Train` then `Resume`, or Back, returns to the lesson.
Otherwise turning the card is no step for Back.

**Choose the side** — a chapter whose file names no side asks
`Which side is this repertoire for?` when it opens and writes `// Color:` into the
file, on Read too; dismissing leaves it read as White and asks again next
time. A read-only file is not asked about: it cannot keep the answer. Import
takes the side the study chapters' `Orientation` tags agree on; when they
name different sides it writes no `// Color:` and each chapter trains from
its own. With no such tags it infers the side: the branching side is the
opponent (needs 8+ lines), else the side most lines end on (4+ lines).
Repertoire ▸ `Play as Black` / `Play as White` changes it later.

**New chapter** — outline `+`, File ▸ `New chapter`, or a repertoire's or
line's right click → a name and the starting position, shown on a small board:
`Board position`, `Initial position`, or any moves typed in `After the moves`
(`Nf6 cannot be played there.` while they cannot be). They become the chapter's
`// Root:`. The file opens at once with the repertoire's side → `A chapter named
"X" already exists.`

**A chapter in a chapter** — right click ▸ `New chapter inside`, to any depth.
It starts at the board's position when that is further on than the outer chapter
starts and no chapter has it, else where the outer one does (`Outer chapter`),
and is called after the moves between (`4. d4`) until a name is typed. A name
typed that is moves from there starts it after them. Renaming, moving or deleting
a chapter takes the ones in it along; if they cannot follow, neither goes.
Deleting says how many go (`Delete “Cozio” and the 3 chapters in it?`), and each
is restored by itself.

**Change where a chapter starts** — the button under its name over the moves, on
Edit (`Starts after 3... Nge7`), or right click ▸ `Starting position` → the same
board and moves → the chapter opens there from then on. Its lines stay as they
are, so a chapter that has some starts where one of them goes: `No line of this
chapter goes there.` The chapters of a course file start where it does.

**Order the chapters** — drag a chapter, in the outline or in the list: on the
edge of another it lands beside it, where the line shows, and on the middle of
another, which is tinted, in it. `Move up` / `Move down` on its right click go
past the chapters beside it. A chapter of a course file stays on its level. The order is kept
with the repertoire (`.chapter-order.json`). A chapter made or moved in comes
last, and a renamed one keeps its place; until any of these happens they are
sorted by file name. A repertoire that is one loose `.pgn` keeps its file's
order. → `Could not move the chapter.`

**Type over a name** — a double click on a line, a chapter in the outline or a
repertoire puts its name in a field where it stands. Enter or a click elsewhere
keeps it, Esc leaves it as it was; a name that cannot be used stays in the field,
which says why on hover. Not on Train.

**Rename / move / delete a chapter** — its right click, or the Repertoire menu
for the open one. A chapter file is
renamed or moved on disk; a course chapter's rename rewrites its
`[ChapterName]` tags; a course chapter cannot move on its own. Delete asks
`Delete chapter "X"?`: a file goes to its repertoire's recovery folder, a
course chapter's games are taken out of the shared file. Training records and
books follow every rename, move, delete and restore; if they cannot,
`Your training records still point at the old name.` A change refused
because the open chapter changed on disk offers `Reload`.

**Rename / delete a repertoire** — its right click, or the Repertoire menu;
the folder is renamed as one move; delete
(`Delete repertoire "X"?` / `Its chapters can be restored from Deleted
chapters.`) moves each chapter to recovery, then removes the
empty folder.

**Restore a deleted chapter** — File ▸ `Deleted chapters` ▸ `Restore` → back
under its name with its training rows; when the name is taken, `Restore as`
asks for another.

**Open a chapter** — click its row (list or outline) → it opens in the
workspace; a line row puts the cursor on that line's last move.

**Move lines** — Ctrl-click / Shift-click pick lines; drag them onto another
chapter to make them its lines, or onto a line of the open chapter to fold
them in as variations; their comments and glyphs on the moves both lines
play are added after the host's. Shared moves keep the host's quiz markers
and clock times. An incoming arrow or circle keeps its colour unless the host
already has that drawing. An incoming evaluation fills a missing one. If a
review supplied it, clearing the review also clears that evaluation.
`Move to chapter` does the first by name, and also
offers `New chapter` (made with the open chapter's side); a name typed into
its list that no chapter has is offered as `New chapter “<name>”`, made
without a second question. A draft's lines all move at once from the
Expectimax tab's `Add to <chapter>` ([generation.md](generation.md)). Picks last through
moves, comments and the side changing, and go when another chapter opens or
is read again, on an undo, or when a line is deleted, put back, moved or
reordered, even among lines whose headers are alike. A cross-file move
writes both PGNs and the training files as one recoverable transaction,
pinning `[LineID]` first; Ctrl+Z restores both chapters and Ctrl+Y moves the
lines again. A move played or a note written on Edit while the lines are
being written is kept, and the lines still go. A failed write keeps
the move for `Retry save` and blocks other catalog changes until it is
retried or discarded. Accepting proposed lines from a draft is this move.

**Rename / delete a line** — the line's right click, or the Repertoire menu for
the one the board is in; deletion is undoable with Ctrl+Z.

**At this position** — the filter toggle narrows the open chapter's lines to
those passing through the board's position (transpositions included) and
follows the board.

**Outline search** — `Find a chapter or line` matches chapter names and
movetext across closed chapters (read on demand after a debounce); matching
lines show under their chapter, and opening it keeps the search.

**Version history** — a chapter's right click, or File for the open one →
`Version history · <file>`: earlier versions of its file by day and time
(`Today 14:32`) and size, the newest chosen and its PGN shown beside the list;
`Restore as new repertoire` imports the selected version as `<name> (restored)`
for review. Every version from the last 2 hours is kept; older ones [thin out
with age](../ARCHITECTURE.md#backups), down to one a week. Choosing one that
has gone since the list was read says `That version has since thinned out.` and
reads the list again. A file with none gets a small `No earlier versions.`

**Fill gaps** — the gap strip's button, or Repertoire ▸ `Fill gaps`, goes
through the unanswered replies one by one: those at the board's position if
there are any, else all of the chapter's, its own before those in the chapters
it leads into, the likeliest first. Each time the reply is already played on the
board and the strip says `2/6 · 4. c3, played 29% · Play your answer`, with
`Done` and `Skip`. Once there is an answer it says `Add more, or continue` and
`Continue` goes to the next (`Finish` after the last), in another chapter where
the gap is in one. A reply skipped is taken out of the chapter again unless
something was written about it. What the answers leave open in turn is counted
when the round is over. Opening another chapter by hand ends it, and so does
playing this one from the other side.

**Make chapters** — the gap strip's button, or Repertoire ▸ `Make chapters`,
lists the moves played at the board's position that no chapter has, each with how
often it is played: at the opponent's move the ones that need an answer are
ticked, at ours the ones played at least one time in ten. `Create 5 chapters`
makes one inside the open chapter for each tick, named after the move (`4. d4`;
`3... Nf6 4. d4` where a chapter there has that name) and starting after it,
empty. `Fill gaps` then goes from one to the next.

**Replies and Next gap** — the Replies tab follows the board. `Next gap` goes round the gaps on from the board's position,
most-reached first: a missing reply lands on the position before it with its row
tinted. One in another chapter opens that chapter there, on its Replies. The
round goes on after an answer is written to the gap it came to; from anywhere
else the next press starts a new one.

**Audit this chapter** — Repertoire ▸ `Audit this chapter` shows the Audit tab
and starts; the tab's `Audit` does the same. It walks every position the
chapter plays, breadth first, each once, to 30 half-moves. At our moves
Stockfish's three best at depth 14: a chapter move 100 cp or more behind the
best is a `Mistake`, 40 or more an `Inaccuracy`; a missed or allowed mate is
said as `misses mate` / `allows mate`. At theirs, a reply within 50 cp of
their best that the chapter, the rest of the book and the Replies tab do not
cover is a `Strong reply`. With the `ChessDB` chip on, ChessDB is also asked
(at most 1000 requests a run; it gives up after a refusal or three misses in a
row). Clicking a finding puts the board on the position before the move; a
finding the chapter no longer stands behind drops out at once. The engine pane
goes on, `Slower while auditing`; one heavy engine job (search or audit) runs
at a time.

**Train from the list** — Repertoire ▸ `Review 12 lines due` or `Learn new
lines`, over the opening book in use (paused chapters, excluded lines and model
games are not counted), or a
repertoire row's `Train this repertoire`, which shows its training home whole.
A sitting that is not over comes back up instead of being replaced.

**New opening book** — the `+` or the empty panel's button → a name → the book
opens, empty; it becomes the one in use when none was → `A book named "X"
already exists.`, `Could not make the book.`

**Edit opening books** — File, here and in My games, the pencil beside a
book chip (Train, the explorer's `Book`, the viewer's `My books`) or Players'
`Choose book` → this mode with the books in the list column. A
click on a book shows its boxes; its chapters open on the board from there.

**Tick a repertoire** — the whole folder counts, chapters added to it later
included. A part-ticked box ticks the rest; a ticked one takes the folder out.

**Tick a chapter** — that chapter alone (a course chapter by its
`[ChapterName]`; the games of a course file that name none are a chapter of
their own). Unticking one chapter of a whole repertoire, or of a file ticked
before it had chapter names, keeps the others ticked one by one.

**Use / Stop using** — here, from My games' File menu or from a book chip; the
book
in use changes for every reader at once.

**Rename / delete a book** — `Rename opening book`; `Delete opening book “X”?`
/ `Its repertoires and chapters stay where they are.` → `That book is no
longer available.`, `Could not rename the book.`, `Could not delete the book.`

## Data

- `Documents/repertoires/<repertoire>/` is a repertoire. Every `.pgn` under
  it, subfolders included, is a chapter file, and the chapters in `Cozio.pgn` are
  the files of the folder `Cozio/` beside it (`storage/chapter_tree.dart`); those
  in a chapter of a course file are in `<file>/<chapter>/`. A chapter in a folder
  no chapter has the name of is listed in the nearest one there is; dot-folders, `.import-*` staging
  folders and `*_raw_games.pgn` are skipped. A `.pgn` directly under
  `repertoires/` is a repertoire of one chapter; adding or moving a chapter
  into it first moves the file into a `<name>/` folder.
- A chapter file starts with a `//` heading: `// <name>`,
  `// Color: White|Black`, `// Created on <date time>`, `// Root: 1. e4 e5
  2. f4` when it starts after moves, and `// Draft` for a proposed chapter.
  Then one game per line.
- A course file holds several chapters, each game naming its chapter in
  `[ChapterName]`; an untagged file is one chapter. A chapter is identified by
  (path, section).
- `[LineID]` is a line's training identity. A game without one is trained under an id derived from
  its moves and place, so any edit that rewrites, moves or re-places it pins
  `[LineID]` first. A line whose moves were all deleted stays in the file with
  its name, id and `[FEN]`; only a game made to hold arrows drawn on an empty
  chapter goes with the last of them. Losing the id orphans the line's training history. Two games
  sharing a `[LineID]` train the first under it; when an edit takes that one's
  moves or place, the other is pinned to the id it trained under too.
- A move played where no line goes on is written as a new game at the end
  of the file: `[Event "<the line it left> — 1.d4"]`, `Me` / `Training` as
  the players (by the side), `*`, and a `[LineID]`.
- Round trip: untouched games keep their bytes; heading, comments (with
  `[%…]` tokens), NAGs and unknown tags survive.
- Training records in Documents, keyed by chapter path and line id:
  `repertoire_reviews.csv`, `repertoire_review_history.csv`,
  `repertoire_move_progress.csv`, `repertoire_move_attempts.jsonl`.
- Deleted chapters: `<repertoire>/.cap-pgn-history/`. Reference rewrites keep
  prior text under `Documents/.cap-reference-history/`. Versions:
  `<support>/backups/<document id>/` with `index.json`, following the file
  through renames.
- Audit: `audit.db` (engine lines, so a rerun only asks about new positions),
  `audit_dismissed.db` (dismissals keyed by kind, position and move, so they
  survive renames) and `eval_cache.db`, all in the support folder. When
  dismissals cannot be saved: `Could not save the dismissals; they last until
  you audit again.`
- Search trees and drafts: `.cap-generation/` beside the chapter
  ([generation.md](generation.md)).
- Course import rules, measured against four Chessable exports
  (`chess/pgn/repertoire_import.dart`, `chess/pgn/chapter_grouping.dart`):
  a bracket at the *opponent's* move is coverage, at *our* move it is the
  author mentioning what they do not recommend (it made `3.e5` "book" for 132
  of 387 sample games), so every expanded sideline records its branch points
  in `[BranchPlies]`. The chapter header (`[White]`, `[Black]` or `[Event]`)
  is the one whose values come in the fewest contiguous runs; counting
  distinct values instead split one course into 1,313 chapters. Identical
  lines — the same start, `Event`, `White`, `Black`, moves and notes — are
  kept once in a chapter (one export listed 24 lines under 24 titles). A large
  course is parsed on another isolate: one export is 1,179 games that expand
  to 16,285 lines, about 7 s of work.
- `books.json` in the app's support folder:
  `{version: 1, active, books: [{id, name, repertoires, chapters: [{path,
  section}]}]}`. Paths are relative to `Documents/repertoires/`, with `/`
  between parts and never a `\`. Written whole and atomically after each
  change, one write at a time; edits not yet taken are replayed on what the
  file holds when another writer changed it first. Renaming or moving a
  chapter or repertoire rewrites the selectors.
- Books fail open: a file that cannot be read, or has an unknown version, is
  reported (`Your books could not be read.`) and never written over; it never
  blocks renaming, moving or deleting a chapter, repertoire or study. Entries
  it cannot read are left out of the list, and before an edit would write them
  out a copy of the old file goes to recovery quarantine.
- The place the app was closed on is `trainer` in the settings when Train was
  up and `repertoires` otherwise; `books` opens the mode with the books up.
  The card's panes are remembered apart: Read and Edit by chapter, Train by
  repertoire.
- Repertoires and books are also read by My games, the PGN Viewer's `My
  books` tab, the explorer's `Book` source and Players' `My book` tab.
