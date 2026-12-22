# Databases

The player opens Databases to get master games onto this machine, so that the
explorer's TWIC source and the Search tab's TWIC replies can answer offline, or
to search them for a game. They leave with the database downloaded, topped
up or extended with a PGN file, a game open in the PGN Viewer, or disk space
freed.

Code: `lib/features/databases/` (`DatabaseLibrary`, `DatabasesScreen`,
`TwicDownload`, `showTwicDownload`), mode wiring `lib/app/database_view.dart`,
storage `lib/storage/master_games_import.dart` (the only writer),
`lib/storage/master_corpus.dart` (browse reads), `lib/storage/master_search.dart`
(a filter's rules as a query), `lib/storage/master_shapes.dart` (the material
and castling index), the rule rows shared with the PGN Viewer
(`lib/workspace/explorer/filter_rules.dart`, rules in
`lib/chess/game_filter.dart` and `lib/chess/game_shape.dart`),
`lib/storage/master_book.dart` (explorer and Search reads), `lib/storage/disk_usage.dart` (Storage list), and
the store list in `nativeStoragePlaces` (`lib/app/environment.dart`).

## Screen

Reached from the mode menu (`Databases`, in the `Data & engines` group of
`lib/app/mode.dart`). The page has no list column.

- **Actions** — no page title (the top bar names the mode): `Download TWIC…`
  (filled; only where the
  environment has a master games path), `Import PGN…`, `Storage · 4.1 GB`
  (`Storage · measuring…` before the first measurement) and a refresh button
  (`Refresh`) that reads the counts and measures the storage again.
- **Summary line** — `Master games · 1,944,320 games · 2.0 GB · Sep 2020 – Sep
  2026 · TWIC issues 1340–1612 · 2 PGN files imported`, or `Master games ·
  empty`; under it a sentence (`databaseAbout`) saying the games come from The
  Week in Chess and imported PGN files, and that the explorer's TWIC source
  reads them.
- **Rules** — a column left of the games (above them in a window narrower
  than 900 px), so adding a rule never moves the list. On top `1,944,320
  games`, or `1,204 of 1,944,320 games` once rules narrow (`Counting games…`
  until counted) with `Clear filters`. Then the PGN Viewer's `Field` / `Rule`
  / `Value` rows (see [Search](#actions)), `Add rule`, a `Strongest first`
  chip, and `All` / `Any` from two rules. A typed value applies 300 ms after
  it rests; everything else at once.
- **Index prompt** — only while a material or castling rule is set and some
  games have no index: `311,296 games are not indexed for the material and
  castling rules, which skip them.` over `Index games` (`Stop` while it
  runs).
- **Status line** — a progress line (held empty when idle), then one
  fixed-height line: the problem (error colour), the last message (`Imported 120 games · 3 skipped.`,
  `This file was already imported.`, `Deleted Master games · freed 2.0 GB.`)
  `Indexed 311,296 games.`, `Stopped. Index games again to go on.`)
  or `Importing games…` / `Indexing games · 120,000 left` / `Reading games…`.
  Once the rules have taken ten seconds to read or count: `This search is
  taking long. Change or clear the rules to stop it.`
- **Game list** — one row per game: `White — Black`, then `date · event · ECO
  · whiteElo / blackElo` (`—` for an unknown rating), the result at the right
  (`Opening…` while that game is being kept). Empty: `Download TWIC or import a
  PGN to browse games.` (`Import a PGN to add your own games here.` without
  TWIC) or `No games match these filters.`
- **Pager** — `Page 2 of 13` (`Page 2` until the games are counted),
  `Previous`, `Next`; 100 games a page.
- **Actions menu** — the page's buttons in a `Databases` group:
  `Download TWIC…` (where offered), `Import PGN…`, `Refresh`.

## Actions

**Download TWIC** — `Download TWIC…` here, or in the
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

**Import PGN** — `Import PGN…` → file picker → the file's games are added to
the same database → `Imported N games · M skipped.`, or `This file was already
imported.` (by SHA-256 of the bytes, so a renamed copy is also caught), or
`Import failed.` with the import's reason (`No supported finished games.`) or
what the disk says, which stays until a retry or refresh. The source PGN is
never changed. A database that cannot be read says `Could not read the master
games database.`, with what the disk says when it says something.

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
time limit, since a long count can be wanted. The first page shows as soon as it is found and the count follows.

The explorer opens this page with the board's line as a `Moves` / `starts
with` rule where its TWIC table stops (`Search in Databases`, see
[the workspace](workspace.md#actions)).

**Index games** — games imported before the index existed have none, and a
material or castling rule skips them. `Index games` reads them a few thousand
at a time on half the processor's cores, each batch committed as it
finishes; `Stop` ends after the batch under way and a later run goes on from
there. A game whose stored moves cannot be replayed is marked unreadable and
no rule keeps it. New imports and downloads are indexed as they are written.

**Browse and open a game** — rules and pager → a row click copies the game
to `pgn_collections/database games/<White> - <Black> (database <12 hex
digits of its SHA-256>).pgn` (an existing copy is reused)
and opens it in the PGN Viewer. Leaving the mode before the copy is ready
drops the open. `Could not keep the game.` on a write failure, with what the
disk says (`The disk is full.`) when it says something.

**Storage** — the button among the actions opens a dialog `Storage · <total>` with one
row per store that has bytes, its measured size and its path as a tooltip.
The total is measured on entering the mode, on `Refresh`, and after a
download, an import or a delete; a measurement that fails says `Could not
measure the storage.` on the problem line and the last sizes stay.
Only derived data has a delete button: `Master games` and leftover copies of
derived databases (`Leftover master_games.db.pre-v3.bak`, `…unreadable-<stamp>`).
The bin (`Delete <name>…`) asks `Delete “<name>”?` (`Frees 2.0 GB. Download TWIC and import the PGN
files again to get the games back; the PGN files themselves are not touched.`)
and really deletes the file and its sidecars; there is no `.trash`. A delete
is refused while a download or import is writing. Failure: `Could not delete
<name>: <reason>`.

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
  classical over-the-board games), `twic_issues`, `meta`, and the two tables
  the app adds to an existing file: `imports` (PGN fingerprints) and `shapes`.
  A file of any other version is refused, never migrated.
- **`shapes`** — what the material and castling rules read, about 16 bytes a
  game. A row covers a run of game ids (`first`–`last`, 4,096 games) and holds
  for each game: how it castled (white and black, short or long), its plies,
  and its material changes as (plies since the last change, which count
  changed). Bishops are counted by square colour. A rule matches a position
  only when its material stood for four plies, so the middle of an exchange
  is never "a queen up". The other readers ignore the table.
- **Import rules** — each TWIC issue and each PGN file commits in one
  transaction with its games and book counts, so a killed run leaves whole
  issues only and a retry imports nothing twice. Only finished games from the
  initial position that read cleanly are kept; the rest are counted as
  skipped.
- **Unreadable file** — a file SQLite reports damaged or not a database is
  renamed with its sidecars to `master_games.db.unreadable-<stamp>` (never
  reusing an earlier name) and a new one started; the download says so. A
  download that has to do this restarts its whole window into the new file,
  at most once per run; a second set-aside stops with a problem, keeping both
  copies.
- **Readers** — the explorer's TWIC source and Search's TWIC replies
  (`SqliteMasterBook`), this page and Player analysis' `Add master games…`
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
