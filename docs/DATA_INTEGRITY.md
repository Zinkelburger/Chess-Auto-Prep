# Stored data and recovery files

What is stored where, in which format, and which recovery files exist. The
contracts — authority, save and recovery, kept versions, the PGN document
store — are in [Data correctness](ARCHITECTURE.md#data-correctness) and
[Data safety](ARCHITECTURE.md#data-safety). Every write target ends as either
the verified old version or the verified new version: never missing, partial,
silently overwritten, or outside the storage root it belongs to.

## The two roots

| OS | Documents | Support |
|---|---|---|
| Linux | `xdg-user-dir DOCUMENTS` | `$XDG_DATA_HOME/com.example.chess_auto_prep` (default `~/.local/share/…`) |
| Windows | the Documents known folder | `%APPDATA%\com.example\Chess Auto Prep` |
| macOS | the sandbox container's `Documents` | the container's `Library/Application Support/com.example.chessAutoPrep` |

`lib/main.dart` gets both from `path_provider`; `AppEnvironment.native`
(`lib/app/environment.dart`) places every store under them. On Linux, if
`xdg-user-dir DOCUMENTS` prints nothing or your home folder, run
`xdg-user-dirs-update`; without `xdg-user-dir` the app does not start. An
existing `~/.local/share/chess_auto_prep` is used when the app-id folder does
not exist. Stores sit directly in Documents, which may be synced. Updates
download to `updates/` in the OS cache folder; lock files sit in the system
temporary folder ([Writes and locks](#writes-and-locks)).

## Stores

Per [the authority table](ARCHITECTURE.md#authority), *kept* is never deleted
and is quarantined if unreadable; *derived* may be discarded and rebuilt.

| Store | Path | Format | Authority |
|---|---|---|---|
| Repertoires | Documents `repertoires/<repertoire>/` | Chapter PGNs, or one course PGN with `[ChapterName]` games ([course files](ARCHITECTURE.md#course-files)) | Kept |
| Order of the chapters | `.chapter-order.json` in the repertoire's folder | JSON: chapters by path below the folder (those in `Cozio.pgn` are in `Cozio/`) and `[ChapterName]`; a chapter it does not name comes last | Kept |
| Studies | Documents `studies/` | Multi-chapter PGNs | Kept |
| PGN collections | Documents `pgn_collections/` | Imported PGN copies; `master games/` holds one file per player added from the master database | Kept |
| Puzzles | Documents `tactics_sets/Default.pgn` | Puzzle PGN with an analysed-games line | Kept |
| Training | Documents root | Three CSVs and one JSONL ([below](#training-files)) | Kept |
| Player directory | Documents `opponents/` | JSON ([below](#player-directory)) | Kept |
| Engine tournaments | Documents `engine_tournaments/` | Per run `tournament.json` + `games.pgn`; root `engines.json` | Kept |
| Downloaded games | Documents `games_library/<site>_<user>.pgn`; `pgn_games.pgn` from the user's own PGN files | PGN + `.fetched` note (ms since epoch) | Derived |
| My games notes | Documents `games_library/my_games.json` | JSON (`chess-auto-prep/my-games@1`): up to when each download is complete, the user's PGN files, the games that came last | Kept |
| Search trees | `.cap-generation/<chapter file>/v2-<run id>/tree.json` beside the chapter | JSON; newest 16 runs kept | Derived |
| Books | Support `books.json` | JSON, written whole | Kept |
| Settings | Support `settings.json` | JSON; unknown keys kept ([settings](ARCHITECTURE.md#settings-and-credentials)) | Defaults always valid |
| Edits held on Read, unsaved | Support `viewer-drafts/<sha256 of path>.json` | JSON | Kept |
| Analysis boards in the tabs | Support `analysis-boards/<id>.json` | JSON: the board as chapter text, its move and side; `settings.json` names it in `openTabs`; deleted with its tab | Kept |
| Master games | Support `master_games.db` | SQLite, written by `master_games_import.dart` (and its `shapes`, `lines` and `left_out` index tables by `master_index.dart`), also read by the Python MCP tools | Derived (re-importable) |
| Engine evaluations | Support `eval_cache.db` | SQLite `evals`; other tables in the file are ignored | Derived |
| Search finds | Support `finds.db` | SQLite | Derived |
| Chapter audits | Support `audit.db` | SQLite | Derived |
| Dismissed findings | Support `audit_dismissed.db` | SQLite, keyed by kind, position and move | Kept |
| Player reports | Support `player-reports/<key>.json` | Fingerprint-keyed JSON | Derived |
| Kept versions | Support `backups/` | [Recovery files](#recovery-files) | Kept |
| Engines | Support: Stockfish binary, `bughouse/` (Hivemind 3) | Installed from the bundle | Derived |
| Hivemind NVIDIA build | Support `bughouse/gpu/`: `download.zip.part`, the unzipped release folder, `installed.json` | Downloaded on request, checked against a pinned SHA-256 | Derived |
| Logs | Support `logs/app.log` | Text, one line per entry | Derived |

The databases the app writes use WAL. A `master_games.db` SQLite reports as
damaged is renamed with its sidecars to `.unreadable-<stamp>` and restarted.
`app.log` is appended across runs; over 2 MiB at start it becomes `app.log.1`
(one generation), and a session stops logging after 2 MiB.

SharedPreferences keys: `lichess_username`, `chesscom_username`,
`lichess_last_fetch_ms`, `chesscom_last_fetch_ms` (`storage/my_accounts.dart`);
`lichess_access_token`, `lichess_auth_username`, `lichess_token_expiry`,
`lichess_is_pat` (`storage/lichess_token.dart`);
`pgn_viewer_recent_files`; `pgn_viewer_copies` (which copy in
`pgn_collections` was made of which file, by SHA-256; losing it costs a second
copy); `pgn_viewer.session:<path>` (viewer places).

## Formats

### Training files

In the Documents root (`storage/training_rows.dart`): `repertoire_reviews.csv`
(schedule, 11 columns), `repertoire_move_progress.csv`
(streaks), `repertoire_review_history.csv` (ratings) and
`repertoire_move_attempts.jsonl` (one answer per line). Every row is keyed by
`repertoire_id` (the chapter's path) and `line_id`. CSVs need their header
row and quote commas, quotes and newlines. Each file is replaced atomically,
touching only the rows a write names; a row changed since it was read refuses
the write.

`repertoire_id` is an absolute path, so rows name an earlier Documents folder
after [Documents moves](#when-documents-moves). A row then belongs to the
chapter at the same place below the present Documents
(`storage/training_spellings.dart`). Of several reviews of one line, under
any spelling or twice under one, the latest stands, and of equals the one under
the present spelling (`storage/training_standing.dart`). A line marked new
counts from the time its history says, so older training does not undo that;
an exclusion says no time and goes with the row that stands. Streaks say no
time either: one under the present spelling comes first, or else the last in
the file. Every history row and answer counts, once. A read rewrites nothing.
A write replaces the row it read, or the present spelling's where it read an
older one, spelled as the chapter is now; other rows stay as they are, except
one dated after the write, as a wrong clock leaves it, which takes the new
values. Renaming, moving,
deleting or restoring a chapter, or moving a line, carries each row along in
its own spelling, so another machine sharing the folder still finds its rows.

### Puzzle set

The first line of `tactics_sets/Default.pgn` is
`; ChessAutoPrep-Analyzed-v1: ` followed by the analysed game ids as a sorted
JSON list, UTF-8, base64url. A game's puzzles and its id are written in one
replacement. A line that cannot be decoded stops mining into the set rather
than mining every game again.

### Player directory

`opponents/people.json` (format `chess-auto-prep/people@1`, an object with a
`people` list) and `opponents/tournaments/<id>.json`
(`chess-auto-prep/tournament@1`), written by `storage/player_files.dart` under
the folder lock. A row changed since it was read is refused; unknown fields
survive. Notes, which save themselves, are put on the row as it is then instead,
under any that were written there meanwhile. A row that cannot be read (not an object, no ID, a name that is not
text, or a second row under one ID) is left out with one warning and a log line,
and every save writes it back where it was. A field of the wrong type in a
readable row or group reads as absent, is named in the log and is kept as it
is; edits write only the fields they change. A `people.json` that cannot be read
at all shows no players and refuses saves, so nothing writes over it; the
groups still read. The chess-prep MCP tools write the same files under the same
folder lock and keep the same rules (see
[Shared files](OPPONENT_PREP.md#shared-files)).

## When Documents moves

A new computer or user name, a restored backup, or one folder synced between
machines moves Documents as a whole. Books, kept versions, tournaments and
search trees name files by their place below it and need nothing. What names
a file by absolute path is looked for again (`storage/moved_documents.dart`):
the path is taken below its library folder (`repertoires`, `studies`,
`pgn_collections`, `games_library`, `tactics_sets`), in Windows or POSIX
spelling, and means the file at that place in the present Documents, when
there is one. Where a path names several library folders, only the outermost
one that holds files as deep as this counts, so a repertoire called `studies`
is not the studies folder. A path whose own file still exists is another folder's and is
left alone, unless a link there leads to that same file. This covers the
training files, the last place, the open tabs, the repertoire last trained, the pauses and the
layouts in `settings.json`, recent files, viewer places, unsaved viewer edits,
and the studies and PGN files linked to players and groups, a player's master
games file among them. Each store keeps
the stored path until that record is next written; an unsaved viewer edit is
renamed when its file opens.

Moves and edits still recorded as unfinished when Documents moved cannot be
matched to it and are set aside in `recovery-quarantine/`.

## Recovery files

How they are written and finished is [Save and recovery](ARCHITECTURE.md#save-and-recovery)
and [Backups](ARCHITECTURE.md#backups).

| Name | Where | Holds |
|---|---|---|
| `backups/<document id>/` | Support | Kept versions (`<time>-<hash8>.pgn`) and `index.json` (each version's file, time, size, hash and [age](ARCHITECTURE.md#backups)), [thinned out with age](ARCHITECTURE.md#backups) |
| `compound-writes/<id>.json` | Support | Multi-file edits in flight (`CompoundWrites`) |
| `relocation-writes/<id>.json` | Support | Renames, moves and deletes in flight (`FileRelocations`) |
| `<id>.following`, `<id>.aside` | Beside a record | It landed and lets plain saves pass; it is set aside, to be moved |
| `backup-moves/` | Support | Kept-version histories still to follow a rename |
| `recovery-quarantine/<time>/` | Support | Records, settings and drafts the app could not read or finish; never deleted |
| `.cap-pgn-history/` | Inside the repertoire | Deleted chapters (`<operation>-<name>`), restored from Deleted chapters |
| `.cap-reference-history/<operation>/` | Documents | Training files as they were before a relocation rewrote them |
| `.<name>.v2-tmp` | Beside the target | A staged write; replaced or removed by the next write there |
| `.import-*` | `repertoires/` | Import staging; removed by the first listing once nothing is owed |
| `.trash/` | `engine_tournaments/` | Deleted tournaments |
| `.removed/` | `opponents/` | Removed player groups (`<group>-<id>.json`) |
| `.v2-pending.json` | A tournament's folder | A results save in flight |
| `.playing.sqlite3` | A tournament's folder | Empty; locked by the process that plays it, free once that ends |

## Writes and locks

`storage/atomic_write.dart` stages a complete copy beside the target, flushes
it, renames it into place (`ReplaceFileW` on Windows, keeping metadata) and
flushes the directory; `createFileExclusively` lets the kernel decide a race
for a new name. Callers decide whether bytes may be published; document bytes
come only through `PgnFileStore`. Platform durability:
[Filesystem notes](ARCHITECTURE.md#filesystem-notes).

`withDirectoryLock` (`storage/file_lock.dart`) serialises writers to one
directory across isolates and processes, including another copy of the app. The mutex is a SQLite write
transaction on an empty database,
`<system temp>/chess-auto-prep-file-locks/<FNV-1a of the resolved directory path>.sqlite3`:
busy timeout 0, `BEGIN IMMEDIATE` retried every 10 ms for two minutes, rolled
back however the action ends; the OS drops it when a process dies. Never nest
one directory's lock: the inner call fails after the deadline. Every
document access takes the profile-wide lock keyed on
`repertoires/.cap-directory-domain` (`storage/recovery_gate.dart`); the key
is only a name, so a file named `repertoires` blocks no other access. A
document write then takes the Documents root, which is also the training
files' folder and the trainer's lock, and then each folder it writes in, in
path order (`storage/mutation_guards.dart`); a PGN copied into Documents takes
only its folder's. Locks coordinate the app's own writers; external editors
are caught by revision checks.

## Backing up

Back up both Documents and Support: Support holds `books.json`, kept
versions and recovery records. Stop the app before copying `.db` files, or use SQLite's
backup API (`sqlite3 <file> ".backup <copy>"`) so committed WAL data is
included; never copy a database without its `-wal` file while the app runs.
