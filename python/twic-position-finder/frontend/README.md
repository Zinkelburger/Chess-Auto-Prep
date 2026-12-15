# chessautoprep.com — frontend

Static Astro site deployed to Cloudflare Pages. Browser preparation tools, one shared shell:

| Route                 | What                                                                 | Code                                   |
| --------------------- | -------------------------------------------------------------------- | -------------------------------------- |
| `/twic-notifications` | TWIC Alerts — create alerts anonymously, or manage them signed in    | `src/lib/alerts-page.ts` + `src/lib/*` |
| `/pgn`                | Analysis board on its PGN tab: lichess.org/analysis with Stockfish 18, PGN games, comments and variations | `src/components/AnalysisPage.astro`, `src/prep/*`, `src/analysis/*` |
| `/expectimax`         | The same board on its Expectimax tab: practical moves for both sides against Maia's replies, on this device | the same |
| `/tactics`            | Tactics Trainer — Stockfish in the browser mines puzzles from games  | `src/tactics/*`                        |
| `/bughouse`           | Bughouse — one board or both, + and − on every piece in both hands, lila's board editor, and what one more piece is worth; HypeBeast in the browser, or Hivemind 3 on request | `src/analysis/*`, `../../../tools/prepare_hypebeast_web.py`, `../../../tools/bughouse_web/` |
| `/bughouse-puzzles`   | Bughouse Puzzles — mates and tactics mined from FICS games and engine games, reserves frozen | `src/bughouse-puzzles/*`, `public/bughouse-puzzles/` |
| `/bughouse-games`     | Bughouse Games — engine games on both boards, with clocks, scores and HypeBeast on request | `src/bughouse-games/*`, `public/bughouse-games/` |
| `/charles-clock`      | Charles Clock — a full-screen phone clock with its own `<html>`      | `src/pages/charles-clock.astro`, `src/lib/charles-clock.ts` |
| `/meow-chess/`        | Meow Chess — the Meow-Chess tournament director app, a Flutter web build copied in from its own repository | `public/meow-chess/` (built), `functions/meow-chess/fetch.js` |

`/` is the front page linking the tools. `/dashboard` forwards to
`/twic-notifications` (with the query string, so old login emails keep
working); `/verify` and `/unsubscribe` are one-shot token pages; `/book` is
an unlisted booking page. `public/_redirects` sends `/crazyhouse`,
`/bughouse-single-board` and `/bughousedb` to `/bughouse`.

```sh
npm install
npm run dev        # http://localhost:4321 — set PUBLIC_API_URL to point at a local server.py
npm run build      # → dist/ (runs the linter, the unit tests and astro check first)
npm run lint       # oxlint over src/, scripts/, tests/ and functions/; warnings fail it
npx astro check    # type-check .ts and .astro
npm run test:analysis  # the bughouse board's tree, hands, rules and judgements
npm run test:puzzles   # bughouse puzzles and the puzzle set
npm run test:prep      # PGN reading, the analysis tree, Maia input, expectimax, the tactics miner
```

Environment (build-time): `PUBLIC_API_URL` (default `https://api.chessautoprep.com`),
`PUBLIC_TURNSTILE_SITE_KEY` (empty disables the CAPTCHA widget).
`npm run dev` and `npm run build` also prepare the engines the pages
download: `tools/prepare_hypebeast_web.py` checks the committed HypeBeast
WebAssembly build in `public/hypebeast-engine/` against its `build.json` and
puts Fairy-Stockfish's bughouse net, pinned by checksum, in gzipped parts
beside it (set `HYPEBEAST_NNUE` to a local copy to skip the download; the
script's `--import` takes in a new engine build with its source);
`tools/bughouse_web/prepare_assets.py` puts
[Hivemind 3's browser build](../../../tools/bughouse_web/README.md), its
network and ONNX Runtime under `/bughouse-engine/` (the Expectimax tab's Maia
runs on the same ONNX Runtime); and `tools/prepare_prep_web.py` splits Maia's model into
checksum-verified chunks. Every file fits Cloudflare Pages' 25 MiB asset limit.

## Layout

- `src/layouts/Base.astro` — the site's tokens (dark only, a muted blue
  accent; shared with the clock), nav, footer, and the primitive vocabulary: `.btn*`, inputs,
  `.card`, `.alert-*`, `.choice` chips, `.badge`, `.modal*`, `.status-panel`.
  Page-specific CSS lives with the page (`<style>`) or in `src/styles/`.
- `src/lib/` — the alerts feature and the clock. `api.ts` is the only place
  that talks to `server.py` (typed endpoints, `ApiError`); `alert-form.ts`
  owns one form (used for anonymous subscribe, create and edit);
  `alerts-list.ts` renders the signed-in cards;
  `filters.ts`/`eco-picker.ts`/`autocomplete.ts` are the filter builder;
  `board-preview.ts` is the dependency-free FEN renderer and the floating
  `HoverBoard`.
- `src/analysis/` — the bughouse board and the lila analysis pieces the PGN
  page shares with it:
  - `board.ts` the chessground board in analysis and editor modes, with the
    editor's spare-piece strips. The editor follows lila's: a castling right
    counts only while its king and rook are home (and is ticked by the board
    after Clear board), en passant is chosen among the squares the board
    allows, right-click swaps the colour of the piece in hand, F flips, the
    engine follows the edited position, and Shift-click marks a piece promoted
    (a dot on its square, in analysis too); `moves.ts` the move list (column or inline,
    folds, live ?!/?/?? marks, the right-click menu with Promote, Make main
    line, Force variation, Copy PGN, Delete); `variation-tree.ts` the
    rules-free move tree both pages extend (variations, promote, force
    variation, folds);
  - `ceval.ts` the engine panel (Show threat, progress bar, the board shown
    when hovering an engine move); `gear.ts` the engine gear's sliders;
    `shapes.ts` Lichess's arrows; `judge.ts` Lichess's winning chances, live
    marks and practice verdicts; `menu.ts` the ☰ menu (replay mode, the
    analysis switches) and the keyboard help; `settings.ts` the saved
    settings;
  - for `/bughouse` only: `tree.ts` (a board's move tree by bughouse rules,
    and hand edits), `engine.ts` (HypeBeast), `hivemind.ts` with its two
    workers (Hivemind 3) and `download.ts` (an engine's first download,
    checked and cached), `partner.ts` (the partner
    panel), `hand.ts` (a hand with + and −), `practice.ts` (Practice with
    computer), `editor-draft.ts` (the editor's side to move, castling, en
    passant, hands and move number), `saved-boards.ts` (both trees kept in
    this browser and the positions in the link) and `app.ts` (the page,
    both boards).
- `src/prep/` — the PGN and Expectimax tabs (below). `pgn.ts`,
  `pgn-client.ts`/`pgn.worker.ts` and `storage.ts` (IndexedDB
  `cap-preparation`) are also used by the Tactics Trainer.
- `src/tactics/`, `src/bughouse-puzzles/`, `src/bughouse-games/` — see below.
  `src/bughouse/` holds the small board, pocket, promotion and FEN helpers of
  the puzzle and games boards.
- `public/stockfish/` — stockfish.js 18 single-threaded build (`stockfish.js` +
  `stockfish.wasm`). `public/piece/` — cburnett SVGs used by every board.
  `public/_headers` — caching and cross-origin isolation (below).

## Bughouse board

`/bughouse` is bughouse analysis searched by
[HypeBeast](https://github.com/Zinkelburger/HypeBeast), a Fairy-Stockfish
fork that plays one board knowing the other. A captured piece leaves the
board for the partner's hand, as in bughouse (a promoted piece goes as a
pawn; `tree.ts`, pure, `npm run test:analysis`), and never reaches the
capturer's own hand. PGN is written with `[Variant "Bughouse"]`. Under
FEN and PGN a link leads to HypeBeast's "How it works"; the board editor
hides it.

**One board or two** is a setting (the two-boards button under the panel,
kept in this browser; one by default). With one, what a partner would send
arrives through a hand edit, and the engine searches the board alone
(`Coordination=false`, its MultiPV lines). With two, the partner board
stands beside the board, smaller and facing the other way, with its hands,
its evaluation and best move; clicking it (or S) makes it the board worked
on. Each board keeps its own moves, as on the desktop app, and a new capture
puts the piece in the partner's hand as a hand edit at the move the partner
board is at. Practice with computer is for one board.

A hand edit is kept on its position and carried through the moves after it.
Hands are capped at 16 of a piece and 64 pieces in all. Both trees are kept
in `localStorage` and come back on a plain `/bughouse` and on reload; a
`?fen=` link opens that position on board 1 unless it is the saved one, and
`&fen2=` opens board 2 and both boards. The FEN box, links and PGN write the
hand as Lichess does, a ninth rank (`…/RNB1K2R/PNpnb w …`); they and the
board editor read that or brackets, and positions inside the page stay in
chessops' bracket form.

`engine.ts` runs HypeBeast compiled to WebAssembly with Fairy-Stockfish's
bughouse NNUE, multi-threaded on the page's main thread. It is always given
both boards (`position fen A|B`, with one board shown board 2 is the
starting position, out of play) and the seat to search: the board and its
side to move. Jobs run one at a time:

1. The shown board, for the search time (10 seconds by default). With two
   boards HypeBeast first searches the partner board, forecasts what
   arrives, and measures what one more piece is worth there to price
   captures; the lines are then the move it chose and the others it
   compared, scored with what each sends the partner (so a score can differ
   from the one-board score of the same position).
2. With two boards, the partner board, for the same time. Its report
   includes what one more piece is worth on the shown board, which the
   partner panel shows at once.
3. The piece values on the shown board, measured deeper (`hbvalues`: the
   position with and without each piece, deepening for the gear's Piece
   values time, 3 seconds by default).

The partner panel (`partner.ts`, under the engine lines) shows those piece
values for both colours, in pawns gained by that colour, Mate where the
piece makes a mate possible; clicking a cell adds the piece to that hand.
With two boards, a block of fixed height under the partner board shows what
may arrive from it in its next two moves (HypeBeast's forecast, with chances
and the likely moves there) and why HypeBeast chose its move, so their
arrival moves nothing. Practice with computer answers after 600,000 nodes.

Every score is from White's side of the board searched, as on Lichess, and
says so: one board names it "This board only"; two boards "White's team"
(this board plus what the line's captures are worth on the partner board,
where the partner plays Black) with this board's own share, and the partner
board's score likewise "White's team" of that board. The lines' rows are
kept, blank, before the engine reports, so its first lines move nothing.

Every control works by keyboard (? lists the keys). The board is one Tab
stop, as on the puzzle page: the arrows move a square cursor, Enter or Space
presses the square as a click does, Escape puts back; Enter on a piece in
hand picks it and hands the focus to the board, and the promotion picker
takes the focus. Each engine line is one Tab stop (arrows along it, its
board shown on focus), and the focus stays put while the hands, the piece
values and the lines are drawn again. On touch screens and in
the one-column layout the controls are 44px, and a line plays on a tap, not on
touching down.

The right column is as tall as the board, or as the window when the window's
width keeps the board small, so half a screen still shows the moves; FEN and
PGN then sit beside its lower part. `/pgn` and `/expectimax` share this
(`analysis.css`). One column is for windows up to 680px and touch screens up
to 860px.

The first download (the net, about 28 MB) shows its progress in the engine
header and is kept in the Cache API, checked against `net.json`'s checksums;
on a phone, tablet or data-saving connection the header asks first
(Download). A failed download or an engine error stops the engine with a Try
again button. The gear has the engine choice, then sliders for Search time
(2 s to 5 minutes; no ∞, as both engines decide within a time), Multiple
lines, Threads (1 to every
thread up to 32, with a tick on the recommended count, all but one, as lila)
and Piece values; changing Threads restarts the running search with them.
The hash is 256 MB, or 64 MB on a device with less than 8 GB of memory.

### Hivemind 3

The gear's first row is the page's one choice of engine: **HypeBeast** (the
default) or **Hivemind 3**, kept in this browser. Hivemind 3 is the
neural-network engine's release 3.0.3 compiled to WebAssembly
([how it is built](../../../tools/bughouse_web/README.md)), on the CPU. A
visitor who never picks it requests none of its files; the note under the
choice says what picking it downloads (15 MB, once). The download shows its
progress in the engine header, is checked against `model.json` and kept in
the Cache API; a phone or a data-saving connection is asked first, as for
HypeBeast. If it cannot run (no shared memory, a failed download, an engine
error) the page says why in a message and in the gear, goes back to
HypeBeast and remembers that.

`hivemind.ts` drives it as the desktop app drives the native engine: both
boards as `position fen A|B`, the team of the side to move on the board
asked about (`Team`), level clocks (`TimeModel clock`, `TimeLeadMs 0`; the
page holds no clocks) and `go movetime` for the gear's Search time. It
answers with joint lines, `(e2e4,pass) (g8f6,d2d4)`; the page shows each as
the moves on the board asked about, one row per first move there.

- **Two boards:** one search answers for the team to move on the board
  shown, and for the partner board as well when the same team is to move
  there; otherwise the partner board is asked next, for the other team. A
  best plan that does not move on the board shown yet says so under the
  partner board.
- **One board:** the same search with board 2 at the starting position, out
  of sight, and a move required on board 1 (`RequireMoveOn A`). Hivemind's
  own single-board search plays crazyhouse rules, which this board does not.
- **Scores** are percentages: Hivemind's estimate of the chance to win for
  White on the board searched (with their partner), named in the header
  (`White’s team`, or `White to win` with one board). `judge.ts` gets the
  centipawns Lichess would give the same chances, so move marks and Practice
  work as with HypeBeast; they are never shown.
- **What it leaves out:** Threads and Piece values (the gear hides them), the
  "One more piece in hand" table, and HypeBeast's forecast and reasons.
  Hivemind sets its own threads: four search threads and up to four copies
  of the network, two on a device with less than 8 GB of memory.
- **Speed:** about a third of the desktop engine's on the same computer;
  see [the numbers](../../../docs/HIVEMIND.md#the-web-build).

## Cross-origin isolation

HypeBeast's threads, and Hivemind 3's, need SharedArrayBuffer, so `/bughouse`,
`/hypebeast-engine/*` and `/bughouse-engine/*` are cross-origin isolated,
and `/_astro/*` (the bundled scripts) carries COEP too (`public/_headers`,
and the dev server in `astro.config.mjs`). Every bundled worker is then isolated, so
`/stockfish/*`, which the Expectimax tab's worker starts, is isolated as
well. The other pages are not cross-origin isolated.

## PGN and Expectimax

`/pgn` and `/expectimax` are one page (`src/components/AnalysisPage.astro`,
`src/prep/app.ts`) opened on the tab its address names; switching tabs (or E)
changes the address and the highlighted nav link without reloading. It is the
bughouse board's lila layout without the hands, built from the shared
`src/analysis/` pieces. Above the tabs is Stockfish's panel (`live-engine.ts`,
`stockfish.ts`): Stockfish 18's single-threaded build from
`public/stockfish/`, the gear's search time (2 s to ∞) and 1 to 5 lines, Show
threat, hover boards and click-to-play lines, as on Lichess.

- **PGN** (`tree.ts`, `games.ts`): a file (Open file, drag and drop), a paste
  under the board or anywhere on the page, or a `?fen=` link opens games. A
  file or paste replaces the open games; a FEN, the board editor and ☰ New
  analysis add one. A worker splits files with chessops (10 MiB, 20,000 games
  at most); a paste with nothing playable in it is refused and the open games
  stay. Several games get a list with a filter and ‹ › between them. The move
  list is lila's, with comments (clock and eval tokens hidden, kept in the
  PGN), the game's own glyphs in lila's colours, and a right-click Comment
  beside Promote, Make main line, Copy and Delete. Games, the game shown, the
  move shown and the orientation are saved in IndexedDB (`analysis-v1`) shortly
  after a change and come back on reload; an older `current` workspace is
  read when nothing newer exists. Download writes every open game; Find
  tactics hands them to the Tactics Trainer through same-tab session storage.
- **Expectimax** (`expectimax.ts`, `expectimax-runner.ts`, `expectimax-view.ts`):
  the desktop's practical search
  ([Interactive Expectimax](../../../docs/ALGORITHM.md#interactive-expectimax-search-tab)).
  One Search press runs it twice from the board, with White and then Black as
  the prepared side. Our moves are Stockfish's MultiPV shortlist (First moves
  4, Later moves 4); their replies are Maia's likeliest at the Rating until
  they cover the Reply share (90%), at most Replies (5), renormalised; a line
  met less than once in Rare lines (100) games keeps its engine score. Breadth
  first, one ply at a time; positions are searched once at the Engine depth
  (12). Leaves score 1 / (1 + e^(−0.00368208·cp)); checkmate and the rules'
  draws are exact; threefold repetition is not known from a FEN. Rating
  (600–2600, default 1600) and Depth (1–8 plies, default 4) sit on the bar as
  − box + steppers; the rest is in its gear. A side holds at most 8,000
  positions.
  The table at the board's position shows Move, Played (Maia's share),
  White, Black (each side's value, as an engine score from White's side) and
  Engine; clicking a row plays it, hovering draws it. Browsing never
  searches: a position no search reached says so. Searches are found again by
  position, kept in IndexedDB (`expectimax-v1`, the last 16), saved after each
  complete ply, and a search the page closed on comes back as stopped.
  Stockfish runs on a pool of workers (cores − 1, at most 6; 2 on a device
  with 4 GB or less) started one at a time; a worker that fails hands its job
  to another. Maia runs in its own worker on ONNX Runtime Web's WASM build
  (one thread, `maia.worker.ts`), its chunks kept in the Cache API once
  verified. A failed download says so on the status line; the next Search
  tries again. These are model estimates, not measured win probabilities, and
  closing the tab ends a search.

## Tactics trainer

```
sources.ts      fetch games (Lichess PGN with evals=true; Chess.com monthly archives)
pgn.ts          split/parse PGN, keep [%eval] comments
miner.ts        replay a game → user-move sites → fan out to the engine pool → Puzzle[]
engine/         UciWorker (one Stockfish worker, promise API) and EnginePool (N workers, one queue)
store.ts        IndexedDB: puzzles per game+depth, opening evals by FEN+depth
win-chances.ts  lila's thresholds over the shared winning-chances formula (src/analysis/judge.ts)
board.ts        Chessground wrapper (legal moves from chess.js, arrows, review)
app.ts          page controller: setup → analysing → train
settings.ts     localStorage settings
```

Besides account downloads, the trainer accepts local PGNs (choose White or
Black), including custom starts, and the games the PGN page sends it.
Uploaded PGNs stay on the device. The puzzle set, outcomes and the selected
puzzle save in IndexedDB and can be resumed; the current puzzle restarts
rather than restoring a half-played solution.

Speed comes from the same tricks as the Dart app's tactics import:

1. **A pool of single-threaded engines, not one multi-threaded engine.** Every
   position of a game is submitted at once; the pool keeps every core busy.
2. **Best-move skip.** If the user played the engine's first PV move, the
   position after it is not searched.
3. **Lichess server evals.** With `evals=true` the PGN carries `[%eval]` on every
   ply of analysed games; those decide the verdict without an engine, and only
   real candidates are searched (for the best line).
4. **Caches.** Opening positions (fullmove ≤ 12) are memoised across games and
   persisted; a game analysed once at a depth is never analysed again.
5. **Training starts before analysis ends.** Puzzles stream into the session;
   the banner shows the count until the run finishes.

Verdicts use lila's winning-chances model and thresholds, so this trainer,
the Dart app, and Lichess agree on what a mistake is.

## Bughouse puzzles

Two sets, both generated, not hand-edited, from `tools/` with a
Fairy-Stockfish binary:

- `public/bughouse-puzzles/`, from FICS games between people:
  `python3 -m bughouse_db puzzles --year 2017 --games 1500 --engine PATH`
  (see `tools/bughouse_db/puzzles.py`);
- `public/bughouse-puzzles/engine/`, from HypeBeast's engine games (the
  arena referee's `games.bpgn` files):
  `python3 -m bughouse_db puzzles --arena ~/Projects/HypeBeast/logs --arena ~/Projects/HypeBeast-v5/logs --engine PATH`
  (see `tools/bughouse_db/arena.py`). The same scan and verify, plus
  candidates from the games' own recorded evaluation swings, a cheap
  pre-check of tactics, and deduplication against the FICS set and per
  opening line. `--scan-cache` and `--verify-log` make a long run resumable,
  and `--export-verified` exports what a stopped run's verify log holds
  (`--from-candidates` names its candidate file, so the log gives the share
  checked; the source sentence on the page leaves it out).

  The published engine set is such a partial mine. The page says only
  "8,287 engine games played by HypeBeast, most of them against other builds
  of itself"; the facts are these: 8,287 games (8,266 HypeBeast self-play, 17
  against HiveMind, 4 against Fairy-Stockfish) gave 109,540 distinct candidate
  positions, of which the first 50,336 were checked (pre-check or full verify)
  before the run was stopped. 816 were sound; 611 are published (542 mates, 69 tactics) after
  the mate-in-one rule (the engine found 108 of them), the one-move-tactic
  rule below (95) and the FICS and repeated-line deduplication (2). Of the
  1,177 pre-check rejects verified in full anyway, none was sound.

Each puzzle is one board of a real game with the reserves frozen: captures go
to the partner and nothing arrives. The engine plays that rule through
`tools/bughouse_db/frozenhouse.ini` (crazyhouse with `capturesToHand = false`);
Fairy-Stockfish's own `bughouse` variant also searches drops of pieces a
partner might send, which made most early tactics wrong.

Two kinds. A **mate** puzzle is a forced mate: every solver move but the last
is check and the only move that keeps the mate, and the last accepts any mate.
A check a dropped piece could block is not mate, as on FICS. A **tactic** wins
material and keeps the initiative:

- the first move is the only one worth the name (lila's win-chance gap, or
  `--unique-cp`, 300 in the published set, over the second best);
- every solver move before the last is a check or a capture (`--forcing`), so
  the defender never gets a quiet moment to sit and wait for their partner;
- where several moves would follow, the line takes one more step only if its
  best move takes something, accepting any capture or check that wins nearly
  as much (`--collect-cp`), so a fork is played out to the capture;
- at least `--min-gain` (3) material is won, counted a few moves into the
  engine's line and against the board before the opponent's last move, so a
  recapture or a piece taken straight back wins nothing;
- the solver is still at least 2 pawns ahead when the defender is handed a
  pawn, then a knight (`--sit`), as a partner might.

Two export rules decide what is published, for both sets. A mate in one is
kept only when the player missed it, or when it is a drop in a position with
at least 20 legal moves. A one-move tactic is not kept when the solver starts
in check: taking the checking piece is not a puzzle. A one-move tactic the
player played counts as found (the published FICS set marks 67 of them missed,
which also adds a difficulty point). The FICS set was exported before the
check rule and that `found` fix; both apply at its next re-export.

`--candidates-out` keeps a scan and `--from-candidates` verifies it again under
other rules; every run prints why candidates were turned down. Themes use
lila's camelCase vocabulary (including `fork`) and a static difficulty 1–3
(Easy / Medium / Hard).

The set is served as a small index plus immutable shards (`public/_headers`
caches `index.json` for ten minutes and `s*.json` for a year):

```
index.json          {version: 2, source, generated, count, shards: [...],
                     puzzles: [{id, kind, mate, moves, themes, difficulty, side, board, found, shard}]}
s00-<10 hex>.json   {puzzles: [full records]}, 50 per shard, named by content hash
```

A full record carries the FEN with reserves (`fen`), the board before the
opponent's last move (`prev`, animated in at the start when present), both
boards as the archive recorded them (`dual`), the UCI and SAN line, the legal
moves at each solver step (the page has no move generator), `mates` at the
last step of a mate puzzle, `cp` for an advantage puzzle, and the game
context (players, ratings, FICS game number, date, time control, what was
played and whether the player found it). In the engine set the players are
engine names (HypeBeast, HiveMind, Fairy-Stockfish), ratings are 0, `game` is
a stable number for the match and round, and ids start with `e`, so a deep
link names its set.

```
set.ts          index/shard types, pure filtering + facet counts, theme/difficulty labels,
                deep-link hash parsing, PuzzleStore (index once, shards on demand, prefetch of the next)
puzzle.ts       data types, frozen-reserve moves, one Attempt (pure, tested in tests/puzzles.ts)
board.ts        one chessground board with each side's frozen reserve above and below it
app.ts          page controller: play, reply, Solution, Retry, #<id> deep links (opening the id's
                set), results per set in localStorage (bughouse-puzzles-v2 for FICS,
                bughouse-puzzles-engine-v1 for engine games, the chosen set in bughouse-puzzles-set);
                a Settings sheet holds the set (From: Human games / Engine games), the filters
                (kind, length, level, theme, missed in the game), progress and the notes on the set
../bughouse/    the reserve as lila's crazyhouse pocket, the promotion picker, FEN reading
```

Solving shows only the board, its two pockets, one feedback box in lila's
words ("Black to move", then "Best move!" or "Solved!"; no mate count, no
goal and no icon), the moves (two lines tall, scrolling inside when longer)
and four buttons, with one fixed line under them: "Reserves are frozen: no
new pieces arrive for either side." The moves are clickable: a click, ←/→,
Home/End or the two small arrows beside them show an earlier board of the
line, and the board stays locked until play is back on the latest move. Once a
puzzle is over, a block under the buttons whose room is kept from the start
says who played the game ("Plotno (2061) – shadew (2047) · FICS 2017") and
what the solver's side did there, and **Analyse this board** opens its
position on `/bughouse`. Nothing on the page moves or changes size while
solving or at the moment of solving. "Solved after a miss" is drawn neutral,
not as a failure, though the progress grid records it as missed.

Every control works by keyboard, and the Keys section in Settings lists them.
The board is one Tab stop: the arrows move a square cursor (drawn only after a
key is pressed on the board), Enter or Space picks up and puts down, Escape
puts back, and once a puzzle is over Enter goes to the next. Enter or Space on
a reserve piece picks it and hands the focus to the board. A polite live line
says where the cursor is, what was picked and the opponent's reply. The
progress grid is one Tab stop too (arrows, Home/End, Enter). A tap on a
reserve piece picks it on a touch screen, as a click does (the analysis board
on `/bughouse` shares this).

Styles: the shared trainer vocabulary (`src/styles/trainer.css`, also used by
the Tactics Trainer), the board and pocket in `src/styles/bughouse-board.css`
(Lichess's default brown at full brightness, lila's pocket; also used by the
analysis boards), plus `src/styles/bughouse-puzzles.css`.

## Bughouse games

`/bughouse-games` lists bughouse games played by engines (HypeBeast
against itself or another engine) and opens one with both boards as partners
sit, board B turned the other way. The files under `public/bughouse-games/`
are written by the HypeBeast repo's builder, never by hand; their format, a
fixed contract with that builder, is
[src/bughouse-games/README.md](src/bughouse-games/README.md). Every position
of the game is a FEN from the data. The page shows the moves, clocks, the
engines' scores and waits; the annotator's summaries, notes, lines and glyphs
in the files are not shown. The first moves of a game, which come from a
human game and not from an engine, are labelled as such.

HypeBeast runs on the page itself, off until the reader switches it on (the
switch above the current move, or L). It then searches the board in focus
(the current move's board) with both boards as the game has
them, and follows the reader through the game; finished searches are kept, so
stepping back shows them at once. The panel is the analysis board's
(`src/analysis/ceval.ts`, `engine.ts`) and its lines, threads and search time
are that board's settings. Pressing a move of an engine line shows the line on
that board under an "Engine line" tag until the reader moves, Esc or **Back
to the game**; the engine keeps searching the game's position. So the page is
cross-origin isolated like `/bughouse` (`public/_headers`, `astro.config.mjs`).
Its lines' rows are kept, blank, while it is off, and the engine-line bar
covers the current move's card, so neither moves the list. The panel names
its score "White's team", from White's side of the board searched; the
card gives the mover's engine's own score "from White's side".

The move list is one Tab stop, the current move, which the focus follows.
Below 1180px the step buttons are a bar along the bottom of the window, so
the boards and the buttons are on screen together; a game that could not be
read shows its problem first, without skeleton boards, and the engine switch
is off until a game is read. Touch targets are 44px.

```
games.ts        types, contract checks (parseIndex, parseGame), #<id>:<move> links, GameStore
view.ts         the cursor (a move) and what each board shows there
words.ts        waits, scores, clocks, seats and results in words
board.ts        one read-only chessground board with its pockets, engines and clocks
engine.ts       HypeBeast on request for the board in focus, in the analysis board's panel
app.ts          page controller: the list, a game, keys (← → Home End ↑ ↓, F flip, L engine, Esc)
```

`public/_headers` caches `index.json` for ten minutes. Game files are named by
content hash but share the directory with `index.json`, so no rule marks
them immutable. `npm run test:games` checks the served files and the pure
modules; `npm run test:games:browser` drives the built page at desktop,
1024×768 and phone sizes (at desktop it also switches HypeBeast on, opens one
of its lines and steps on, and checks that neither moves the list), checks
contrast, the one-stop move list, the step bar below 1180px, touch targets
and a failed game's problem on the first screen, and writes screenshots to
`build/bughouse-games-web/`.

## Meow Chess

`public/meow-chess/` is the browser build of
[Meow-Chess](https://github.com/Zinkelburger/Meow-Chess), a separate Flutter app,
committed here as built files because Pages cannot build Flutter. **It does not
update itself.** When Meow-Chess gains a feature or fix worth having on the
site, rebuild and replace it from the Meow-Chess checkout:

```sh
python3 scripts/build_web.py --site ../Chess-Auto-Prep   # in Meow-Chess
```

then commit `public/meow-chess/` here. `public/meow-chess/meow-build.json`
names the Meow-Chess commit it came from. Meow-Chess's `docs/WEB.md` describes
what differs from the desktop app.

`functions/meow-chess/fetch.js` is a Cloudflare Pages Function, the site's only
server-side code apart from `server.py`: Pages runs every file under
`functions/` at its path. It fetches pages for the app at
`/meow-chess/fetch?url=…`, because US Chess, FIDE and club websites send no CORS
headers and a page cannot read them itself. It fetches only HTTPS URLs on its
host allowlist; add a host there when Meow-Chess learns to read a new site.
`npx wrangler pages dev dist` runs it locally after a build.

## Checks

`npm run test:analysis`, `test:puzzles`, `test:games` and `test:prep` bundle the focused
TypeScript tests in `tests/` with esbuild and run them in Node (`npm run
build` runs all four and `astro check` first). Lichess answers non-browser
user agents with 404, so a headless run that reaches it needs
`page.setUserAgent(...)`.

These browser checks drive the built site in headless Chrome (`puppeteer-core`
is a dev dependency; Chrome must be installed, `CHROME_BIN` overrides
`/usr/bin/google-chrome`). All serve `dist/` on loopback with
`public/_headers` applied (`scripts/static-server.mjs`), so an isolation
mistake fails locally. From the repository root:

```sh
scripts/ci.sh with -- npm --prefix python/twic-position-finder/frontend run build
scripts/ci.sh with -- npm --prefix python/twic-position-finder/frontend run test:prep:browser
scripts/ci.sh with -- npm --prefix python/twic-position-finder/frontend run test:bughouse:browser
scripts/ci.sh with -- npm --prefix python/twic-position-finder/frontend run test:bughouse:hivemind:browser
scripts/ci.sh with -- npm --prefix python/twic-position-finder/frontend run test:games:browser
scripts/ci.sh with -- npm --prefix python/twic-position-finder/frontend run test:puzzles:browser
```

- `test:prep:browser` uses a fresh profile, blocks external requests, and
  exercises the PGN tab (games list, comments, variations, an engine line's
  move, reload, a refused paste, the `?fen=` handoff, Download), real
  Stockfish and Maia expectimax for both sides (table, following a move,
  reload, Stop, a search offline) and uploaded PGN tactics. Screenshots go to
  `build/prep-web/`.
- `test:bughouse:browser` drives `/bughouse` with the real engine at desktop,
  1366×768, half-screen and phone sizes, with one board and two (a capture reaching the
  partner's hand, the partner board's search, switching boards), through a
  failed download and a phone's first visit, and writes screenshots to
  `build/bughouse-web/`. It also checks that the scores name their side,
  that nothing moves when the lines, the partner's score or the forecast
  arrive, the move list in view with two boards, the gear under its header,
  focus kept through redraws, a move and a drop by keyboard alone, contrast
  and 44px touch targets on a phone.
- `test:bughouse:hivemind:browser` checks Hivemind 3 on `/bughouse`: a
  HypeBeast visitor requests none of its files; the gear names the real
  download size; picking it downloads, checks and caches the files with
  progress; the starting position gets legal lines with percentages on one
  board and on two, and the partner board its own answer; nothing moves while
  it reports; the next visit remembers it and downloads nothing large; a
  failed download says so and leaves HypeBeast running; a phone is asked
  first. It writes screenshots and the speed it measured
  (`hivemind-check.json`) to `build/bughouse-web/`.
- `test:puzzles:browser` drives `/bughouse-puzzles`: the FICS set by default,
  Settings switching to engine games, one engine puzzle solved on the board
  and stepped back through, results kept per set, and deep links opening the
  right set; then the layout at twelve window sizes (no clipping, the buttons
  in the first screen), boxes that do not move from loading to the next
  puzzle at three sizes, touch taps and drags on the reserve, Space on a
  focused button, a solve by keyboard alone with a drop, contrast, touch
  target sizes and reduced motion. Screenshots also go to
  `build/bughouse-web/`.
