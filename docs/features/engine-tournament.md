# Engine tournament

Settles a position or an engine question by letting UCI engines play it out.
The user registers engine binaries, starts a run from a FEN with a time control
and a schedule, and leaves with a crosstable and an ordinary `games.pgn` that
opens in the PGN Viewer. Runs started headlessly or by an agent land in the
same folder and appear here.

Code: `lib/features/tournaments/` (screen, history, standings table, setup and
engine dialogs, `TournamentRun` owner, `TournamentGameRunner`, schedule, engine
check), plus `lib/chess/tournament/` (config, presets, schedule, results,
standings), `lib/storage/tournaments.dart` (`FileTournaments`),
`lib/storage/tournament_inbox.dart` (folder watch, open requests),
`lib/engines/tournament_launch.dart`, `lib/workspace/analysis/engine_jobs.dart`,
`lib/app/tournament_view.dart`. Headless: `tools/run_engine_tournament.dart`;
agent tools: `tools/mcp/chess_prep/engine_tournament.py`. Both run the same
Dart code; see [Engine tournaments](../ENGINE_TOURNAMENT.md).

## Screen

Reached from the mode menu (`Data & engines` → `Engine tournament`), from the
running-task button while a tournament holds the engine job, and from an open
request. Without tournament storage the screen reads `Tournament storage is
unavailable.`

- **Top row**: `New tournament…` (filled), `Engines…`, and while a run plays `Stop` (`Stopping
  after this move…` once pressed). After a failed save, `Retry save`. The
  mode's name is the top bar's, so the row repeats no heading.
  `New tournament…` is disabled while a run plays or a save waits for retry.
- **Problem line**: the last failure in the error colour (all of it on
  hover), then one line per unreadable tournament (`Cannot read tournament
  <id>: …`).
- **History** (left, 280 px): a search box (`Name, engine or opening`) that
  matches name, opening label and engine names; no match reads `Nothing
  matches "<query>".`, and with none at all `No tournaments yet.` Rows are newest first under `Today`, `Yesterday`, a
  month (`September 2026`) or `Unknown date`. Each row: the name over each
  engine's points (`Stockfish A 5.5 · Stockfish B 4.5`) once it is completed,
  over `<Status> · 4/10 games` otherwise; all of it on hover. Status is `running` (with a progress bar) while this app, another
  copy of it or the MCP runner plays the tournament, `completed` or `stopped`
  once it ended, and `unfinished` when it never ended and nothing is known to
  play it, as after its app was killed. A file that says `cancelled` reads
  `stopped`. An unfinished run keeps its games;
  `Run again…` starts a new one with its settings.
- **Detail** (right): blank when nothing is selected. Otherwise the name with `Run again…` and a bin icon (`Delete tournament…`),
  one muted line `<Status> · 4/10 games · Blitz · 60 s + 0.6 s · Round robin ·
  10 games per pairing`, and any stored error.
- **Live game** (selected tournament running): `Game 3 · 41 plies · Nf6` above
  a 280 px board. With several games at once it shows whichever moved last.
- **Crosstable**: columns `#`, `Engine`, `Score`, `W`, `D`, `L`, optionally
  `Draw %`, `Elo ±`, `LOS`, `SB` (each with an explaining tooltip). With three
  engines or more, one column per entrant follows, headed by its place in the
  table (`Against <name>` on hover), with the score over `+4 =4 −2`. A table
  wider than the page scrolls sideways, its scrollbar always shown. Before any
  result: `No games finished yet.` Only finished games count.
- **Below the crosstable**: `Browse games` (the `games.pgn` path on hover),
  `Show rating statistics`, and `Show final positions` (a saved setting).
- **Games list**: one row per saved game, `3. Stockfish A – Stockfish B`,
  then `1-0 · Checkmate` (plus any detail), side by side in as many columns of
  320 px as the page has room for. With final positions on, each game
  has a 92 px board of the game's last main-line position; a game whose PGN
  does not replay cleanly gets none.

## Actions

The page's `New tournament…` and `Engines…` are also in the File menu, with
`Refresh`, which reads the list again.

**Register an engine** — `Engines…` → `Tournament engines` dialog: a fixed
`Bundled Stockfish` entry (`Always available`), one
row per registered engine (`<cores> cores · <MB> MB · <path or Bundled
Stockfish>`) with edit and remove icons, `Add UCI engine…`, `Close`. Add and
edit open an editor: `Name`, `Executable (empty = bundled)` with
`Choose file…`, `Cores` (1–1024), `Hash (MB)` (1–65536), `Arguments (one per
line)`, `UCI options (name=value, one per line)`, then `Test and save`
(`Testing…`). A new engine's name follows the picked file's name, then the
engine's own `id name` once tested, until the user types one. Refusals: `Write
each UCI option as name=value.`, `Name the engine.`, `Engine options must be
single lines.`
**Engine test** — every save first starts the engine and asks for one move
from the start position (depth 1, 20 s deadline). Passing reads `<name>: UCI
ready; legal move verified.` Failing shows the start failure, `<name> played an
illegal move: <uci>`, `<name> crashed while searching`, or `<name> sent no
bestmove within 20 s`, above the first 40 lines the process printed. Edits are
refused while a run plays (`Wait for the tournament to finish.`).
**Remove an engine** — the bin icon (`Remove <name>…`) → confirm `Remove
“<name>”?` (`Saved runs keep their engine settings.`) / `Remove`.
**Set up a run** — `New tournament…` (or `Run again…`, titled `Configure next
run` and prefilled from that run) opens one dialog: `Name`; `Engines` (two
seats default, `Stockfish A` and `Stockfish B`; each a typeable choice of the
bundled Stockfish and the registry; `Add engine`; remove disabled at two);
`Starting FEN` beside a preview board greyed while illegal (`Use a legal
starting FEN.`), with `Start position`, `Current board` (the workspace board)
and `Edit position…` (the shared board editor); `Format` (`Round robin` /
`Gauntlet`); `Games per pairing` (10, 1–1000); `Simultaneous games` (1, 1–64);
`Alternate colors` (on); time presets `1 s / move`, `2 s / move`, `5 s / move`,
`Bullet`, `Blitz`, `Rapid`, `Classical`, `Depth 12`, `1M nodes`, a preset lit
while the fields still match it; `Time control` (`Time per move`, `Clock +
increment`, `Fixed depth`, `Fixed nodes`) with its own number fields; `Annotate
evaluations` (off); an `Adjudication` fold. Footer `Cancel` / `Start new run`.
**Validation** — `Name the tournament.`, `Pick 2–32 engines.`, `Use 1–1000
games per pairing.`, `Limit a run to 100000 games.`, `Use 1–64 simultaneous
games.`, `Use 1–10000 moves per game.`, `Use 1–1024 cores and 1–65536 MB per
engine.`, `Choose a supported time control.`, `Time and search limits must be
positive.`, `Use a legal starting FEN.`
**Start** — takes the machine's one engine job; if a search, audit, review or
solitaire holds it, the problem line says `<job> is running. Use the
running-task button at the top to return to it.` Creates the tournament
folder, then plays the schedule round-major (every pairing once per round, so
a stopped run stays balanced), `Simultaneous games` at a time, saving after
every game. Board engines are paused while it runs, so
both sides of every game find the same machine.
**Stop** — games in flight end after their current move and are saved as
unfinished (`Stopped`); the run is filed `stopped`. Unfinished games score for
nobody.
**Failed save** — a checkpoint that cannot be written stops new games, lets
games in flight play to their result, and shows the error with `Retry save`, which replays the exact save; nothing else may
start until it succeeds.
**Open games** — a game row, or `Browse games` (game 1), opens `games.pgn` in
the PGN Viewer at that game, so Prev/Next walk the whole run.
**Delete** — bin icon → `Delete tournament “<name>”?` (`Its games go to the tournament trash.`)
→ the folder moves to `.trash/`. Disabled while a run plays or awaits retry;
refused with `The tournament changed. Refresh before deleting it.` if the files
changed.
**Outside work** — the tournaments folder and each run folder are watched;
changes reload the history after 600 ms. If watching fails: `Tournament updates
are unavailable. Use Refresh.`
**Open request** — an `open_request.json` naming a tournament switches to this
mode and selects it, at launch or while running. Unknown id: `No tournament
called "<id>" under Documents/engine_tournaments.`

## Data

- `Documents/engine_tournaments/match-<microseconds>/tournament.json` —
  `version` 1, `id`, `createdAt`, `status`, `finishedAt`, `config` (engines
  copied in, never referenced), `games` (index, round, seats, names, result
  `whiteWins`/`blackWins`/`draw`/`unfinished`, termination, detail, plies,
  start time, duration), plus `timeLabel` written for tools that cannot run
  Dart. Unknown keys are kept. An unreadable file hides that tournament only.
- `.playing.sqlite3` beside it — an empty file the process playing the
  tournament holds a lock on (`LiveMark`). The operating system drops the lock
  when the process ends, however it ends, so the list tells a run in progress
  from one left behind; it looks again every 30 seconds while another process
  plays. The stored `status` (`pending`, `running`, `completed`, `stopped`)
  is never rewritten for it.
- `games.pgn` beside it — every saved game in schedule order, written with the
  metadata as one recoverable save (`.v2-pending.json` journal; a conflict is
  set aside for inspection, never overwritten). Headers: Event, Site, Date,
  Round, White, Black, Result, Opening, Termination, PlyCount,
  WhiteType/BlackType `program`, GameStartTime, GameDuration, TimeControl
  (`*2` per move, `60+0.6`, `40/600+10`, `?` for depth/nodes), FEN/SetUp off
  the standard start. The termination word is the game's root comment.
  `Annotate evaluations` adds `{+0.31/24 2.001s}` after each move.
- Terminations: `checkmate`, `stalemate`, `insufficientMaterial`,
  `fiftyMoveRule`, `threefoldRepetition` (both rules can be switched off),
  `drawAdjudication` (from move 40, both scores within 10 cp for 8 moves),
  `resignAdjudication` (4 moves at −900 cp, both engines agreeing), `maxMoves`
  (300, a draw), `timeForfeit`, `illegalMove`, `engineFailure`, `aborted`.
  A search is cut off at 175% of a fixed move time plus 2 s, or at the
  remaining clock plus 5 s under a clock.
- `engines.json` — the registry, a JSON list of engine objects (`id`, `name`,
  `executablePath` or none for bundled Stockfish, `arguments`, `options`,
  `threads`, `hashMb`, `ponder` false). Saves refuse if the file changed since
  it was read. An open editor or removal confirmation applies its change to
  the latest list, and refuses when that engine's settings changed since it
  opened. A registry that cannot be read is moved to
  `recovery-quarantine` under Support and read as empty, with a warning. One
  engine in it that cannot be read is left out of the list with a warning, and
  is written back as it was by every save.
- `open_request.json` — `{tournamentId, requestedAt}` from the MCP tools; moved
  to a private name before reading, deleted after, ignored after 24 hours.
- Registered engines with an executable also appear in Settings as the analysis
  engine (`lib/engines/analysis_launch.dart`).
