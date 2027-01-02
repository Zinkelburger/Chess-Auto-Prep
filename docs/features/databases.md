# Databases

The player opens Databases to see what master games played from a position:
they set it on the board, see every game that reached it and what came next,
play a move to go deeper, and look at the games on the same board. They also
come to get those games onto this machine, which is what lets the explorer's
TWIC source and the Search tab's TWIC replies answer offline. They leave with a game open in the PGN Viewer at the move
they were looking at, the database downloaded, topped up or extended with a
PGN file, or disk space freed.

Code: `lib/features/databases/` (`DatabasesScreen` lays out `PositionPane`,
`PlayerSearch` with `SearchRules` under it, `FoundMoves`, `ShownGame` and
`FoundGames`; `showStorage` is the Storage dialog;
`DatabaseLibrary` owns the search, `PositionBoard` the board; `TwicDownload`,
`showTwicDownload`), mode wiring `lib/app/database_view.dart`, storage
`lib/storage/master_games_import.dart` (the only writer of games),
`lib/storage/master_corpus.dart` (browse reads), `lib/storage/master_search.dart`
(a filter's rules as a query), `lib/storage/master_index.dart` with
`master_lines.dart` (positions) and `master_shapes.dart` (material and
castling), `lib/chess/packed_line.dart` (a game's moves in about a byte each),
the rule rows shared with the PGN Viewer
(`lib/workspace/explorer/filter_rules.dart`, rules in
`lib/chess/game_filter.dart` and `lib/chess/game_shape.dart`), the table
shared with the explorer (`lib/workspace/explorer/explorer_rows.dart`),
`lib/storage/master_book.dart` (explorer and Search reads),
`lib/storage/disk_usage.dart` (Storage list), and the store list in
`nativeStoragePlaces` (`lib/app/environment.dart`).

## Screen

Reached from the mode menu (`Databases`, in the `Data & engines` group of
`lib/app/mode.dart`). The page has no list column.

- **Empty database** — nothing but a sentence that says what the page is for
  and the ways to fill it: `Download TWIC` (filled, where the environment has
  a master games path) and `Import PGN` (filled where TWIC is not offered).
  There is no board, box or table, and no Board menu, until there is a game;
  what is being done or went wrong is said under the buttons.
- **Board** — on the left at every width, as large as the height allows up to
  44% of the width. Under it, on one line, the four arrows that walk its moves,
  the name of the opening it is in, and `Starting position`.
- **Search line** — on the right, over what it finds: the `Player` box and
  `Filters`, then room for what is happening: the problem (error colour),
  `Importing games…`, `Indexing games · 120,000 left`, `This search is taking
  long. Change or clear the rules to stop it.` once the rules have taken ten
  seconds, or the last message (`Imported 120 games · 3 skipped.`, `No new games
  · 120 skipped.`, `This file was already imported.`, `Indexed 311,296 games.`,
  `Stopped. Index games again to go on.`, `Deleted Master games · freed 2.0
  GB.`) until the next search. In a narrow window that is a line of its own. A
  line of progress runs under it while anything is read.
- **Filters** — closed until asked for; the button counts what is on besides
  the player (`Filters (2)`). Open, it has under the search line the PGN
  Viewer's `Field` / `Rule` / `Value` rows (see [Search](#actions)), the first
  a blank `Date` `≥`; `Add rule`; a `Strongest first` chip; and `All` / `Any`
  from two rules, the player among them. More rules than two fifths of the
  height scroll.
- **Moves** — under the search line, beside the games: the explorer's table of
  what the games found played next, with counts, shares, results and `Σ`, the
  tick on the moves the player's book plays and a row for those no game found
  played (see [Explorer](workspace.md#screen)). Resting on a row draws its move
  on the board. The book is asked for the side the board is seen from. It
  counts whole games, not their first 15 moves. While another position is
  looked for the last table stays, dimmed, and takes no click; it can be played
  from while games are being indexed.
- **Game** — a game put on the board comes up under the table, whose rows stay
  where they are: the players by their whole names, result, date, ECO and
  event, its moves with the one on the board marked, `Open in PGN Viewer`, the
  page's filled button, and `Back to the position (Esc)`.
- **Game list** — beside the moves, with its own count over it: `1,944,320
  games · Sep 2020 – Sep 2026`, or `1,204 of 1,944,320 games` once a position or
  rules narrow (`Counting games…` until counted), and `Clear filters` while a
  player, a rule or the order is set, which keeps the position. Resting on the
  count says what the database holds (`Master games · 2.0 GB · Sep 2020 – Sep
  2026 · TWIC issues 1340–1612 · 2 PGN files imported`) and where the games come
  from. One 44 px row per game: the players by surname (`Carlsen (2830) – Polgar
  J (2675)`; the initial where the page has two people of one surname) and the
  result, then how it went on from the position for three moves of each side,
  or two in a narrow list (`15.Nd5 Nxd5 16.exd5 …`), ECO and event, and the
  date. The whole names and the event are on hover.
  Empty: `No games reached this position.` (`No indexed games reached this
  position.` while some are not), `No games of “Magnus Carlsen”. Try the surname
  alone.` when a player is all that is searched for, or `No games match these
  filters.`
- **Pager** — `Page 2 of 13` (`Page 2` until the games are counted),
  `Previous`, `Next`; 100 games a page.
- **Index prompt** — under the search line while some games have no index:
  `311,296 games are not indexed. Searches for a position, material or castling
  skip them.` with `Index games` (`Stop` while it runs).
- **Narrow** — where the right side is under 620 px the moves are over the
  games, and a game looked at takes the moves' place until it is put back.
- **Menus** — File: `Download TWIC` (where offered), `Import PGN`, `Open in
  PGN Viewer` with a game up, `Storage`, and `Refresh`, which reads the counts
  and measures the storage again; Board: `Flip board`, `Edit position`, `Paste
  PGN or FEN` and `Position from the open board`.

## Actions

**Look at a position** — the board searches for what it shows. Play a move on
it or click one in the table to go deeper; ← → Home and End walk the moves
that led there. A position is also set by `Edit position` (the board
editor), by `Position from the open board` (the board of the mode the player
came from, with its moves), both in the Board menu, by Ctrl+V (a FEN, seen from the side to move; bare
moves, at their end; a game, at its start), and by the explorer's `Search in
Databases` ([the workspace](workspace.md#actions)). Setting one keeps the
rules, except from the explorer, whose `Classical OTB only` takes their place.
A paste that holds neither says so on the search line.

Every game that reaches the position is found, at any move and by any order
of moves, promotions and set-up endings included. What counts as the same
position is what the PGN Viewer's `Reaching this position` counts
(`Fen.position`): pieces, side to move, castling rights, and the en-passant
square only when a pawn can legally take there; the move counters do not. A
game that comes to it twice counts once, for the first time. The rules then
narrow those games, and the table is of the games they keep. A click searches
at once, a step along a line once it has rested for 150 ms; a newer search
stops the one it overtakes, and positions just looked at are answered from
memory (`FoundPositions`).

A search reads every game (1.9 million) on half the processor's cores, at
most eight. On two cores it takes 0.3 to 0.7 seconds for an opening, 0.6 to
1.4 for a middlegame and 0.2 to 1.2 for an ending; the first page, the count
and the table follow within about 0.1 s, or 0.7 s for `Strongest first` over a
position most games share. What was found is found again once the database
holds other games or an indexing run ends (`DatabaseLibrary.edition`), and the
explorer drops what TWIC told it then.

**Look at a game** — click a row, or ↓ and ↑, which go on over the pages: the
game comes up on the board where the search found it (at the position, else at
the end of a `Moves` rule's moves). ← → Home End and clicks on its moves step
through it and leave the search alone; a move of the player's own searches
from there. Esc puts the searched position back. The game also goes when the
search or the page changes.

**Open a game** — `Open in PGN Viewer` copies the game to
`pgn_collections/database games/<White> - <Black> (database <12 hex digits of
its SHA-256>).pgn` (an existing copy is reused) and opens it in the PGN Viewer
at the move on the board, the same way up. The button says `Opening…`
meanwhile. Leaving the mode or searching again before the copy is ready drops
the open. `Could not keep the game.` on a write failure, with what the disk
says (`The disk is full.`) when it says something.

**Download TWIC** — `Download TWIC` in the File menu, and on the page while it is empty, or in the
explorer when the TWIC source has no database → dialog `Download TWIC` with `Weeks` (1–520, default 52) → reads theweekinchess.com/twic for
the newest issue and imports issues newest first, skipping ones already in the
file, so the same action starts the database and brings it up to date. Status
reads `Finding the latest TWIC issue…`, `Downloading TWIC 1612 · 3 of 52`,
`Importing TWIC 1612 · 3 of 52`, ending `TWIC database ready.` (plus `Skipped
N unsupported or unfinished games.`). An issue TWIC does not have, or whose
file cannot be read, costs only itself (`Left out TWIC 1603, which could not
be read.`) and is asked for again next time; three in a row stop the run.
`Stop` ends after the current issue
(`Stopped. Download again to resume.`). The dialog cannot be dismissed while
it runs; its buttons are `Stop` then, `Cancel` / `Download` otherwise, the
dialog staying open on the last status, and Escape or a click beside it
closes it as `Cancel` does. Failure: `Could not finish the TWIC
download. <reason>` in the problem line over `Completed issues are saved. Try
again to resume.`, and `Download` resumes. The reason is `Could not reach
theweekinchess.com; it needs a connection.`, TWIC's answer (`TWIC answered
HTTP 503.`), or what the disk says (`The disk is full.`, `Permission was
denied.`, `The disk is read-only.`, `The file or folder was not found.`);
any other error adds nothing and goes only to the log. The explorer
refreshes when the dialog closes.

**Import PGN** — `Import PGN` → file picker → the file's games are added to
the same database → `Imported N games · M skipped.`, `No new games · M skipped.`
when the database has them all, or `This file was already
imported.` (by SHA-256 of the bytes, so a renamed copy is also caught), or
`Import failed.` with the import's reason (`No supported finished games.`) or
what the disk says; the list is read again all the same. What went wrong with
an import, indexing or a deletion stays until the next of them, a download or a
search. The source PGN is never changed. A database that cannot be read says
`Could not read the master games database.`, with what the disk says when it
says something.

**Find a player's games** — type a name in `Player`: the games either colour of
which has it in their name, wherever it stands; `;` between several asks for
any of them. The list follows once the typing rests. It is the first rule of
the search, `Player` `contains`; every other rule, a second player too, is in
`Filters`.

**Search** — each rule is a `Field`, a `Rule` and a `Value`, exactly as in
the [PGN Viewer's Filter tab](pgn-viewer.md#actions), which documents what
each field and rule means; the page offers every field but `Opening`, which
the database does not keep. A player, rating, date, ECO code, result, event,
site, game type or game length is answered by SQLite from the table and its
indexes. A regular expression or a `Moves` sequence is asked of each game
the cheaper rules have kept, whatever order the rules are in: the sequence
unpacks a game's stored moves, so alone it shows its first page in seconds
and takes about a minute to count across two million games, and beside a
rating or date rule it answers at once. `Material`,
`Imbalance`, `Bishops` and `Castling` read the index below: one pass over a
few hundred rows, then one bit per game. A newer search stops the one it
overtakes, even inside a regular expression that would never end; there is no
time limit, since a long count can be wanted. The search stops at its next row,
and is killed only when it has not after half a second (`readStoppable`).
SQLite is never given a function of the app's to call: a search killed while
SQLite is calling into it aborts the app. The rules only Dart can answer are
asked of the rows as they come (`GameQuery.walk`). The first page shows as soon
as it is found and the count follows.

**Index games** — games imported before the index existed have none, and a
position, material or castling search skips them. `Index games` reads them a
few thousand at a time on half the processor's cores, each batch committed as
it finishes; `Stop` ends after the batch under way and a later run goes on
from there. Two million games take about five minutes on two cores. The last
batch also leaves out what no search should find: games whose moves cannot be
replayed from the normal starting position (Chess960 games stored as normal
chess) and repeats of a game already there (`Indexed 1,944,320 games · 8,740
repeated or unreadable left out.`). They stay in the file and are in no list,
count or table of this page or of Players; the explorer's table of first
moves still counts them. New imports and downloads are indexed as they are
written.

**Storage** — `Storage` in the File menu opens a dialog `Storage · <total>`
(`Storage · measuring…` before the first measurement) with one
row per store that has bytes, its measured size and its path as a tooltip.
The total is measured on entering the mode, on `Refresh`, and after a
download, an import or a delete; a measurement that fails says `Could not
measure the storage.` on the problem line and the last sizes stay.
Only derived data has a delete button: `Master games` and leftover copies of
derived databases (`Leftover master_games.db.pre-v3.bak`, `…unreadable-<stamp>`).
The bin (`Delete <name>`) asks `Delete “<name>”?` (`Frees 2.0 GB. Download TWIC and import the PGN
files again to get the games back; the PGN files themselves are not touched.`)
and really deletes the file and its sidecars; there is no `.trash`. A delete
is refused while a download or import is writing, and stops a search that is
reading. Failure: `Could not delete <name>: <reason>`.

**One write at a time** — a download, an import, an indexing run and a
delete never overlap. Starting one while another runs says `Wait for the
import to finish.`, `Wait for the TWIC download to finish.`, `Wait for the
indexing to finish, or stop it.` or `Wait for the deletion to finish.`
instead of failing on SQLite's lock.

## Data

- **`<support>/master_games.db`** — the one master database (owner,
  2026-09-28). SQLite, `user_version` 4, write-ahead-log mode so readers never
  wait on an import. Tables: `games` (headers plus the SAN main line without
  the result, zlib-compressed with a dictionary kept in `meta`), `book` (one
  row per position and move over the first 30 plies, `bookPlies`, with
  results, ratings, strongest and newest game, and the same counts for
  classical over-the-board games), `twic_issues`, `meta`, and the tables the
  app adds to an existing file: `imports` (PGN fingerprints), `shapes`,
  `lines` and `left_out`. The other readers ignore the last three.
  A file of any other version is refused, never migrated.
- **`shapes`** — what the material and castling rules read, about 16 bytes a
  game. A row covers a run of game ids (`first`–`last`, 4,096 games) and holds
  for each game: how it castled (white and black, short or long), its plies,
  and its material changes as (plies since the last change, which count
  changed). Bishops are counted by square colour. A rule matches a position
  only when its material stood for four plies, so the middle of an exchange
  is never "a queen up".
- **`lines`** — what a position search reads, about 100 bytes a game in the
  same runs of 4,096 games: each game's moves at one byte each (two for some
  queen moves), written so that a game can be replayed without generating
  moves, with its result and how many pieces it ended with, which rules most
  games out of an ending unread. A replay counts the squares that differ from
  the position looked for, so a match is exact, and stops once the game can
  no longer get there: too few pieces, a castling right gone, a pawn that has
  left home.
- **`left_out`** — the ids of the games every search leaves out. Two games are
  the same when players, date and moves are; one shorter than 15 moves also
  needs the same event, round and result, since short draws repeat. A game of
  unknown players never is.
- **Import rules** — each TWIC issue and each PGN file commits in one
  transaction with its games and book counts, so a killed run leaves whole
  issues only and a retry imports nothing twice. Only finished games of
  normal chess from the initial position that read cleanly and are not there
  already are kept; the rest are counted as skipped. Whether one is there is
  looked up among the games of its day, read once for each day
  (`GamesHere`).
- **Unreadable file** — a file SQLite reports damaged or not a database is
  renamed with its sidecars to `master_games.db.unreadable-<stamp>` (never
  reusing an earlier name) and a new one started; the download says so,
  and an indexing run ends by saying it, leaving the new file empty. A
  download that has to do this restarts its whole window into the new file,
  at most once per run; a second set-aside stops with a problem, keeping both
  copies.
- **Readers** — the explorer's TWIC source and Search's TWIC replies
  (`SqliteMasterBook`), this page and Players' `Add master games`
  (`SqliteMasterCorpus`), and the chess-prep MCP tools, which is why the
  schema stays fixed.
- **Kept game copies** — `Documents/pgn_collections/database games/`.
- **Storage list** — `nativeStoragePlaces` names every store: master games,
  engine evaluations (`eval_cache.db`), search finds, chapter audits,
  dismissed audit findings, kept versions, the bughouse engine, and the
  repertoire, study, PGN collection, games library, tactics and engine
  tournament folders. Databases count their `-wal`/`-shm`/`-journal`
  sidecars; folders are measured recursively without following links;
  measuring runs off the UI isolate and never throws.
- **Closing the app** — the download is a pending write: the window waits for
  the current issue to commit.
- **Outside the app** — `tools/lichess_broadcasts.py` and
  `tools/chesscom_events.py` collect broadcast PGNs, and
  `tools/master_import_pgn.dart` (run through `scripts/ci.sh test`) builds a
  database in this format from PGN files with the same importer.
