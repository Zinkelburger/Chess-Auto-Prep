# PGN Viewer

The player opens a PGN — a downloaded collection, their own games, a course, a
game the explorer or a database handed over — to read it like a book, check it
against their books, review it with the engine or replay it as solitaire. They
leave with the game understood and, only if they chose to save, the file or a
copy written.

Code: `lib/features/pgn_viewer/` (`PgnViewer` owner, `PgnViewerPanel` list
column, `ViewerFilterPane`, `ViewerReading`, `AutoPlay`, `PlayerSideChoice`,
`export_dialog.dart`), mode wiring `ViewerView` in `lib/app/document_views.dart`
and `WorkspaceRequests.openFile` / `browse` in `lib/app/workspace_requests.dart`.
Shared owners: `DocumentSession` (`lib/workspace/document/document_session.dart`), the
filter `FileFilter` (`lib/workspace/explorer/file_filter.dart`, rules in
`lib/chess/game_filter.dart`), `GameReview` (`lib/workspace/review/game_review.dart`),
`Solitaire` (`lib/workspace/review/solitaire.dart`), `DraftKeeper`
(`lib/workspace/document/draft_keeper.dart`), storage `lib/storage/viewer_places.dart`,
`viewer_drafts.dart`, `recent_pgn_files.dart`, `pgn_file_store.dart`. Board,
move list, engine and explorer are described in [workspace](workspace.md).

## Screen

- **List column** (left; the `«` in its corner hides it) — two lines, then
  the games. The first has the back arrow (`Back to recent files`, the file
  still open and marked there), the open file's name with, small under it, how
  many games are listed, and the `⋯` (`File actions`: `Open PGN file…`, `Order
  games…` with `File order`, `Newest first`, `Rating high`, `Rating low` or
  `Opening`, which goes by ECO code, `Follow a player…`, `Export games…`, `Add
  games to study…`, `Close file`). The count is `827 games · newest first`;
  while a search or a filter narrows them, `13 of 827` (`Filtering…` while it
  runs), with an ✕ (`Clear filters`) for the filter; and while a player is
  followed how they did in the games listed, `+80 =90 −22  65%`, with how many
  are theirs when not all are (`65% in 192`), or only the percentage where there
  is no room. The second is `Search games` with the filter button (`Filter
  games`); a file of one game has neither count nor search. A new search or
  filter shows from its first game; with it cleared, and on coming back from
  `Recent files`, the list is at the game on the board.
- **Games** — a row is the players' surnames and the result (the `Result` tag,
  else the marker after the moves; a draw is found by `½-½` or `1/2-1/2`), or a
  course line's title alone. The game on the board is marked, and however it was
  come to (its number typed, an arrow key, a link) its chapter unfolds and the
  list scrolls to it. Where the file's games differ in when or where they were
  played, each row has a quiet second line of what differs, `1985 · World
  Championship`, with the opening's code under the result where those differ.
  The round follows, `(7)`, only for two players who met there more than once;
  in a file of one match the second line is the round. What every row would
  repeat is left out. The names in full, the event, round, code and the game's
  number in the file are on hover. A finished game's players never title a
  chapter. A file with chapters (Lichess `ChapterName`, a course's player-header
  titles; rule in `chess/pgn/chapter_grouping.dart`) lists games under folding
  chapter headings with how many games each has, a line without its chapter's
  name where it starts with it; chapters that start alike are cut in the middle
  (`Classical Vari… 9.Ne1`); a one-game chapter is that game's row, called by
  the chapter. In a followed player's collection a row shows a light or dark
  disc for their colour and the opponent's name.
- **Names** (`chess/pgn/shown_names.dart`) — one rule for what a file, a player
  and an event are called here; nothing on disk is renamed. A file loses `.pgn`,
  a copy's `(2)` or `- Copy`, a leading `LTR`, and `_` for spaces, unless
  another listed file would then be called the same. What follows its last ` - `
  (an author, the boards) is written small after it, in the heading only where
  all of it fits; with a number in it (`- Part 2`, `- Nakamura 2024`) it stays in
  the title. A player is the surname, with the first name's letter where the file
  has two of that surname (`Marin A`, `Marin M`), or as much of the first name as
  parts them where they share the letter (`Ivanov Alexey`, `Li Chao b`); the two
  of one game are never called the same. A name not written `Surname, First`
  stays as it is, and so does a course's title with a comma in it. An event loses
  a broadcast's `- Boards 1-24`. The search finds a name as the row, the hover or
  the file has it.
- **Recent files** — nothing open, or the back arrow: `Open PGN file…`, then
  each file (one that opens, by its tab too, lists its games again) by its name
  (its folder after it only where two share a name, the path on hover), or `No
  PGN open. Open a file to read its games.` with the button. Empty list
  messages: `No games in this file.`, `Nothing matches "<query>".`, `No games
  match the filter.`, `Filtering games…`.
- **Board** with the game counter under it — `‹ [n] of N ›`, the number
  typeable to jump, at the board's right edge. Its size is every mode's
  ([workspace](workspace.md)). On Read the board is quiet, Study's too: the
  engine row appears only while the engine is on, the move field while typed
  in. On Edit both are always there.
- **Reading card** — opens on `Moves` alone: no tab strip, no frame, `+
  Tools` after the move arrows. The game's heading is the top of the move text
  and scrolls with it: a line with the players (`Magnus Carlsen – R. Edvardsen`,
  or their surnames where that does not fit; all of it on hover) or a course
  line's title, and the result; under it one line with the event and year, or
  the chapter, and the opening's name. Where the game left
  the user's book, one line under the heading says so, e.g. `You left book:
  3...Nf6 (book 3...cxd4) · Main`, with `Show my line`. Its foot is `Read |
  Edit`, then the four move arrows; the viewer opens on Read.
- **`+` menu** — the viewer's tabs (`Moves`, `Notes`, `Explorer`, `Filter`, `Analysis`,
  `Game review`, `Solitaire`, `My books`), then `Engine on` / `Engine off`,
  then `New pane`. A tab picked while Moves is alone opens under it.
- **Tabs** — `Explorer` starts on `This file` here (other modes keep their
  remembered source); for a followed player it offers `All n` / `White n` /
  `Black n`. `Filter`, `Analysis` (a scratch copy of the whole game at the
  cursor, engine on; Ctrl+N), `Game review`, `Solitaire`, `My books` (what the
  book in use says about the game, from the side the board is seen from).
- **Edit strip** (under the moves on Edit, or while edits are held) — on Edit
  two lines: Undo, Redo, the six marks, `±` for the position and `Saved`; then
  the note, one line until it is typed in ([workspace](workspace.md)). While
  edits are held a line over them says `Unsaved changes`, `Unsaved changes ·
  this file is read-only` or `Edits stay unsaved until you save them`, with
  `Discard` and `Save`. `Read`
  closes it; there is no `Done`. The `Notes` tab takes the comment field from it.
- **Actions menu** — Document: `Edit` / `Done editing`, `Undo`, `Redo`,
  `Save` (Ctrl+S) and `Discard changes` while edits are held; Board: `Flip board`,
  `Engine on`/`off`, `Paste PGN or FEN`, `Edit position…`, `Play through` /
  `Stop playing`; Game: `Analyze game` / `Stop analysis`, `Analyze all games`
  (the review's `Analyze all N games`), `Solitaire chess` / `Stop
  solitaire`, `Add game to study…`; File: `Open PGN file…`, `Close file`,
  `Open in Study` (on only for a study's file), `Filter games`, `Order
  games…`, `Follow a player…`, `Export games…`, `Add games to study…`; then `View` and `Copy` (`Copy game PGN`,
  `Copy FEN`).

## Actions

**Open a file** — `Open PGN file…`, Ctrl+O, a recent entry, or a handoff (explorer game,
Databases, Study, Engine tournament) → the file becomes the
workspace document with its first (or the named) game on the board, and goes
to the top of the recent list (10 kept). A file outside Documents is copied
into `Documents/pgn_collections/` first when `Copy files from outside
Documents when opened` is on (default); opened again unchanged, it is that
copy, with everything written in it, and a changed file is a copy of its own;
`Could not copy <name> into your
Documents: <detail>` otherwise. With copying off, or for a file whose
encoding is not UTF-8, it opens read-only. The saved reading place for that
path (game, cursor, variation, sort, filter rules, followed player) is
restored unless the handoff names a game; when it cannot be looked for, the
file stays on its first game, `Could not find your place in this file.` shows
over the list, and the saved place is kept for the next opening.

**Pick a game** — click a row, ↑/↓, the counter's arrows or number → the game
goes on the board without re-reading the file; the list, grouped chapters,
counter and arrow keys walk the same visible order. Sort ties keep file order;
unknown ratings sort last.

**Search and filter** — the `Search` box narrows rows by the row's title (players),
result, event, year, round, ECO code and chapter name (a matching chapter brings its games; matching chapters unfold
while searching and restore manual folds when cleared). The `Filter` tab
holds rules: `Field` (`Player`, `Moves`, `White`, `Black`, `Both ratings`,
`White rating`, `Black rating`, `Date`, `Event`, `Site`, `Result`, `ECO`,
`Opening`, `Game type`, `Material`, `Imbalance`, `Bishops`, `Castling`, or
any header typed) / `Rule` (`contains`, `excludes`, `is`, `starts with`,
`regex`, `≥`, `≤`) / `Value`, `Add rule`, `Reaching this position`, `All` /
`Any`, `Clear filters`, and while narrowing `Export games…` and `Add games to
study…`. Picking a field sets its usual rule (`≥` for a rating, `is` for a
result or a material field). The Databases page searches the master games
with the same rows.
`Player` matches either colour, `;` separates names. `Both ratings` asks the
rule of both players. `Game type` is `Classical`, `Rapid or blitz` or
`Online`, told from the site and event. `Moves` takes a
sequence, move numbers optional, `…` / `...` / `[gap]` for "anywhere after";
`≥`/`≤` count its moves. The four material fields take `is` or `excludes`
and suggest values: `Material` is every piece on the board (`RP vs R`, `Q vs
RR`, `KRPKR`), `Imbalance` what each side has that the other has not (`R vs
BN`, `Q vs RR`), both written by letter with `M` for a bishop or knight and
pawns counted only when one is typed; `Bishops` is one bishop each on
`opposite colours` or the `same colour`; `Castling` is `opposite sides`,
`same side`, `both short` or `both long`. A material position counts once it
has stood for two moves, so a piece on its way to being taken back is not a
match. `Reaching this position` captures the board once and
matches transpositions on complete main lines (side to move, castling and en
passant count; move counters do not); its chip previews the board on hover.
Typing applies 300 ms after it rests. Regex, position, move and material rules always run
in a cancellable worker, as do other rules from 500 games or 64 KiB of
headers; the deadline is 2 s for header rules and 15 s for moves and
positions. A timeout or failure is shown in the list; changing or clearing
the rules recovers; late results never replace the current list. A game
opened from a move or position result lands where it matched. Another file
starts with its own saved rules.

**Follow a player** — a file where one player has at least four games in five
follows them automatically; `Follow a player` suggests the file's names (most
games first), with the one followed now marked and `Nobody` first, and follows
the one picked. Enter takes the first match for the letters typed, names with a
word that starts with them first (`carlsen` is `Carlsen,M`), or the letters
themselves when no name has them. `Polgar,J` and a bare `Polgar` are
`Polgar, Judit`, and `Kasparov, Gary` is `Kasparov, Garry` while the file has
no other given name with that surname; `Polgar, Susan` is somebody else, and
where the file gives the player a FIDE ID that decides. Each game turns to that player's side;
a manual flip stands until the next game.

**Read and edit** — the viewer and Study share this card, and Repertoires its
switch and rule.
`Read | Edit` at the card's foot or Actions ▸ `Edit` turns it; each
mode keeps its own side (the viewer starts on Read, Study and Repertoires on
Edit). On Read,
moves played, review annotations and the like show at once but are held in
memory (`HandEdits.held`): the strip says `Unsaved changes` with
`Discard` (asks `Discard unsaved changes to “<chapter>”?`, and stays on the
game that is up) and `Save` / Ctrl+S. On Edit every
change is written as it is made, and turning to Edit writes
what Read held first. While the file cannot take them (a rename still going,
a conflict), Save and Edit leave the edits held and say so, and the switch
stays on Read. Undo and Redo work either way (100 steps held); after Discard
or Save they are the file's again. On Read, edits wait
until an undo of the file lands, except a note handed over by Save, which is
written at once and, as on Edit, wins over the undo. Coming to the
mode, or to a document tab that held edits, never writes them. A read-only
file holds edits on Read and Edit alike, and Save asks `Save your moves` →
`Copy into Documents…` (a file name, checked as every name is, then a copy in
`pgn_collections` that opens) or `Add to a study…`. Document tabs keep each file's held edits and their undo
while another is up; coming back reads the file again at the tab's game and
cursor, with its saved order, filter rules and followed player. Failures go to the top bar's status line with one way
out (`Retry save`, Reload). A failed save reads `Could not save.`, and a file
that could not be opened `Could not read <name>.`, each followed by what the
disk says when it says something (`The disk is full.`, `Permission was
denied.`, `The disk is read-only.`, `The file or folder was not found.`); the
error itself goes to the log, never on screen.

**Open in Study** — a file from `Documents/studies` read here goes to Study
on the same chapter; Study's `Read in PGN Viewer` comes back.

**Unsaved edits after a crash** — held edits are checkpointed about a second
after they settle (one write per burst, encoded off the UI isolate); leaving or
hiding the window writes a pending checkpoint at once, and a tab closed on
held edits closes only once its checkpoint is written. Opening the file again
says `Unsaved edits to <file> from an earlier session.` with `Restore unsaved
edits`; if the file changed since, `… The file has changed since.` with `Save
them as a copy` (`<file> unsaved edits.pgn` beside it). A checkpoint edited
past, or that is not a draft at all, is moved to the recovery quarantine; one
that cannot be read just now stays where it is for the next opening. One that
cannot be moved aside is never written over or dropped: the new edits go into
no checkpoint until a later write can move it, or until it is restored or
saved as a copy. A renamed file's checkpoint
stays under the old name until the one under the new name is written.
When two copies of the app hold edits to the same file, each keeps a copy of
the other's checkpoint in the recovery quarantine before writing its own
over it, and saving or discarding edits removes only its own checkpoint.
`Unsaved edits to <file> were not kept.` (with what the disk says) when a
checkpoint could not be written.

**Game review** — `Analyze game` (Actions or the tab's button; `Stop` while
running) → a depth-14 Stockfish pass over the main line: an evaluation graph
(White above, Black below; ?!/?/?? dots; hover reads, click or drag goes to a
move), per-side mark counts and `ACPL` (each evaluation held within ±1000
first, as Lichess counts it). Moves are judged as Lichess judges them: by the
winning chances the side gave away (`2 / (1 + e^(-0.00368208·cp)) − 1`), 0.1
an inaccuracy, 0.2 a mistake, 0.3 a blunder; a forced mate appearing against
the mover is `Checkmate is now unavoidable` and one slipping away `Lost forced
checkmate sequence`, an inaccuracy, mistake or blunder by what was left
(beyond ±999, ±700, else). A move the engine itself chose is never marked.
With `Annotate PGN` on (the default) it also writes `[%eval]` values, the
glyph (never over the user's own), a `Mistake. Nf3 was best.` note in
Lichess's words and up to eight plies of the better line as a variation.
Every addition is marked (`[%cap_review_eval]`, `[%cap_review_nag N]`,
`[%cap_review_line N]`) so turning `Annotate PGN` off removes exactly that; an
existing `[%eval]` is kept; a review line the user played on or wrote in
becomes theirs. The review is one undoable edit, held on Read and written at
once on Edit; one begun on Read stays held if another mode comes up before it
ends. Stop, an edit or another game cancels it and drops late results.
`Analyze all N games` (a file of several games, `Annotate PGN` on, games
without a review) reviews each such game in turn, `Game 2 of 5 · 19 / 34
positions`, writing each into its own game as it ends (one undoable edit per
game); moving between the games goes on while it runs, Stop or another file
ends it (even one left again at once), and a game whose main line changed
meanwhile is left as it is. A file of more than 8 million characters, whose
games are read only as they are shown, does not offer it.
Read-only files get the graph only (`This file is read-only`). The graph also
reads evaluations already in the PGN. One rule (`judgeScores` in
`lib/chess/pgn/game_review.dart`) marks a move for the graph, the counts, the
annotations and every puzzle made of a mistake; a review read back from the
file shows the marks it wrote, and on a move with the user's own glyph the one
it would have written, where it put a better line beside it.

`Add mistakes to puzzles` (Actions, on a reviewed game) puts the marked moves
into the puzzles of [My games](my-games.md), with the review's better line as
the answer and no engine run: those of the followed player in every reviewed
game of the file; with nobody followed, those in the game on the board of the
user's own side (their My games username), else of the side at the bottom. The
status line says whose they are, how many were new and how many of those the
puzzle filters hide (`Added 3 of Black’s mistakes. Your filters hide 1 of
them.`), with `Show puzzles`. Turning the board and asking again adds the other
side's; a position already in the puzzles is not added again. The opponent's
mistakes in a game of the user's leave it to be reviewed for their own.

**Solitaire** — `Solitaire chess` → the Solitaire tab: `Guess for` White /
Black (default: the side at the bottom), `Start at` `Beginning` / `Current
position`, `N <side> moves to guess.`, `Start solitaire`. Play follows the main
line; the reply comes 400 ms later; the board faces the guessing side. `Hint`
names the piece (counts as assisted); `Give up this move` reveals it. A private
engine (`lib/engines/solitaire_evaluator.dart`) checks five candidates at depth
14; another move counts when it is within 50 cp of the game move from the
guesser's side (mates by outcome and distance), and a better one earns
`Better move!`. If the check cannot finish, the player retries, plays the game
move or gives up; an unjudged move is never called a mistake. Future moves,
notes and variations stay hidden (`DocumentSession.showOnlyTo`), and so does
all that would tell of them: the result and the opening's name in the heading
and the list, where the game left the book, the explorer and the review's
graph. Visible engine analysis is off. At the end the full game returns with attempts, hints
and evaluations annotated: `Copy session PGN`, `Play again`, `Next game`,
`Add to study…`, `Done` (the filled one). Esc, another game or leaving the mode ends it.
Solitaire never writes the source file.

**Play through** — Space or `Play through` → one main-line move a second
(first after 300 ms); stops at the end or at any cursor move, edit or other
game.

**Add to study** — `Add game to study…`, `Save selection to study…`, `Save to
study…` in Filter, `Add line to study…` on a move's menu, solitaire's `Add to
study…` → one study picker (chapter name for a single chapter, `New study…`,
typeable list). The mode stays; the status line names where the chapters went
with `Open study`.

**Export** — `Export games…` (Actions or the Filter tab) →
`Export games` asks a `PGN file name`, then `Choose folder` → the
visible games in list order, with comments and variations, written to a new
file; an existing file is never replaced; the source is untouched. Closing
the app waits for an export in progress. Refused while filtering: `Wait for
filtering to finish and select at least one game.`

**Close file** — Actions ▸ `Close file` closes the file's tab: the viewer's next
tab comes up, or the recent list.

Keys: ←/→, Home/End, ↑/↓ (game), Enter/Esc (variation), F, Space, Ctrl+S,
Ctrl+Z, Ctrl+Shift+Z or Ctrl+Y, Ctrl+N (Analysis tab), Ctrl+O, F11 — all from
`AppKey`.

## Data

- **The file** — read whole and held as the session's document; a save writes
  the edited games back through the guarded document store against the
  revision it was read at (a changed file is a conflict, never an overwrite).
  Comments, variations, NAGs, headers and machine tokens (`[%eval]`, `[%pv]`,
  `[%clk]`, `[%cal]`/`[%csl]`, review markers) must survive a round trip.
- **Writable only inside Documents** — files outside it (or not UTF-8) open
  read-only (`pgn_file_store.dart`); copies go to
  `Documents/pgn_collections/`; explorer games are kept under
  `pgn_collections/explorer games/`, Databases games under `database games/`.
- **Reading place** — SharedPreferences `pgn_viewer.session:<path>` (game
  identity, cursor, variation path/FEN, sort, filter rules, followed player);
  written only by reading changes, never touching the PGN; steps through one
  game are written once the cursor has rested for a second. A reordered file
  finds the game by identity; a missing game does not redirect to another.
- **Recent files** — up to 10 paths in SharedPreferences
  (`pgn_viewer_recent_files`).
- **Held-edit checkpoints** — one JSON per document under
  `<support>/viewer-drafts/`, naming the revision the edits were made on;
  removed when saved or discarded.
- **Layout** — panes, open tabs and board size are remembered per mode and
  file in `settings.json` `workspaceLayouts` (`lib/app/layout_memory.dart`);
  Actions ▸ `Reset workspace layout` restores the default.
- Evaluations written by a review are read back by the graph;
  `My books` reads the book in use ([Repertoires](repertoires.md)); Add to study writes
  through the Study store.
