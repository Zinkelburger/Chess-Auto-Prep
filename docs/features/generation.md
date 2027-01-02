# Expectimax search (generation)

The Expectimax tab searches from the position on the board and shows what each
move is worth against how real opponents reply. It compares our moves where
it starts and then goes deep along the lines games take, so someone exploring
a position sees where opponents go wrong and which move leads there, and
someone preparing a chapter has the lines written into a draft chapter beside
theirs. Every run also feeds the Traps list (traps, only moves, practical
choices).

Code: `lib/workspace/search/board_search.dart` (`BoardSearch`, the one run at a time),
`search_pane.dart` (with its `search_run_bar.dart`, `search_form.dart`,
`search_status.dart` and `search_results.dart`), `search_settings.dart`, `search_line.dart`,
`search_table.dart`, `score_text.dart`, `chessdb_scores.dart` (ChessDB's column),
`search_states.dart`, `search_drafts.dart` (a run's draft lines),
`search_trees.dart` (the trees found, and where the board is in them),
`search_tree_saver.dart`,
`search_opponents.dart`, `generated_draft.dart`,
`finds.dart`, `find_tree.dart`, `finds_panel.dart`, `engine_jobs.dart`; `lib/app/search_door.dart`,
`lib/app/draft_lines.dart`, `lib/app/trap_lines.dart` and `lib/app/trap_training.dart`; the pure core in
`lib/chess/generation/` (`search.dart`, `mainline_book.dart`, `finds.dart`,
`traps.dart`, `trap_scent.dart`, `draft_lines.dart`, `draft_chapter.dart`,
`tree_wire_v4*.dart`);
storage in `lib/storage/generation_trees.dart`, `finds_store.dart`,
`eval_cache.dart`; remote lookups in `lib/net/search_evaluator.dart` and
`remote_queue.dart`. Search policy and invariants:
[ALGORITHM.md](../ALGORITHM.md#interactive-expectimax-search-tab) ("Interactive Expectimax").

## Screen

The `Expectimax` tab of the action panes: open beside `Moves` by default in the
Repertoires on Read and Edit (on a chapter or the analysis board), and offered in Player
analysis. Modes without the tab (My games, Repertoires on Train) start no
search.

The tab is one of two things. Where the board has no results it is the
`Settings` of the next search. While a search runs, and where its results cover
the board, the moves have the room and the settings are behind the gear.

- **Bar** (never moves) — one filled button that reads `Expectimax`, `Pause`,
  `Resume` or `Deeper` (`Build` for the mainline book) in the same place, a
  `Traps` button, which shows the Traps list and puts it away again, and, over results, a gear (`Expectimax settings`; open,
  `Show moves`). Starting a search shuts the gear.
- **Settings** — headed `Settings`, with `Show moves` at the heading's end where
  the board has results. Each value is written to its setting as it is typed;
  the same settings are in Settings ▸ Expectimax (`Settings.expectimax` in
  `settings.json`, later moves as `laterMoves`). While a search runs they are
  shown and locked: `Pause the search to change these.`
  - The goal, two cards: `Score moves` (what each move should bring against
    real players) and `Build lines` (ChessDB's best move against each reply
    masters play).
  - **You** — `Side`, which turns the board (as F does); `Moves compared`, how
    many of our best engine moves are compared where the search starts (1–218,
    default 4); `Depth` in half-moves (1–64; a box with no number says `until
    paused`). Building lines has `Side` and `Replies followed for` N half-moves
    (empty is 8).
  - **Opponent** (scoring moves) — `Replies from`, a typeable choice: `Maia`,
    `DSC`, `Lichess masters`, `Lichess players` (with the speeds and ratings of
    the Explorer tab), `TWIC games`. Picking `Maia` or `DSC` also makes it the
    app's opponent model ([settings](settings.md)); a database leaves the model
    as it is and adds a ticked `Fall back to Maia under` N games at a position
    and `Opponent model` (`Maia` | `DSC`; every `Maia` here reads `DSC` when
    that is the model). `Opponent rating` (1100–2900) is the one Replies and
    gaps use; it is not shown where no model answers.
  - **More settings**, folded — `Moves compared later` (how many at every move
    of ours after the first; default 1, which goes deepest), `Skip replies
    rarer than 1 in` N games (default 100; 0 skips none), `Engine depth`
    (default 14, 1–40), `Evaluation` (`Engine`, `ChessDB`, `Lichess`), `Other
    side too` (off; the board searched for the other side as well, for its
    column, at about twice the time), `ChessDB column` (on). Building lines has `Skip replies rarer
    than 1 in` alone.

  What cannot be taken is said on the status line (`Opponent rating: 1100 to
  2900`, `Replies from: Lichess masters, Lichess players` where the words fit
  both), leaves the setting as it was before the typing, and starts nothing:
  the button pressed straight from a box uses what stands there or says why
  not. Left for anything else, the box shows its setting again.
- **Status line** — one line under the bar, always there. Over results it
  starts with the side they are for (`White` / `Black`, a button that turns the
  board; held while running), then says
  progress with how much of the depth under way is done (`Depth 3 of 8 (40%)
  · 95 positions`), the outcome (`Finished depth 8 · 412 positions`, `Paused
  at depth 5 · …` after Pause, `Stopped at depth 3 · … · ChessDB stopped
  answering` when something else ended it), or the failure in the error
  colour; resting on it adds what was searched (`Compared the best 4 moves
  against Maia 2200.`), which the settings may no longer say. Over the settings
  it says why there is nothing here once something was searched (`This position is outside the last
  search`, with `Go back` where the document holds the line it started from;
  `This board was searched with other settings`; `The last search was for
  White` once the board is turned; `No results open here`), and
  resting on it that `Expectimax` goes on from the last saved search, or starts
  one. Neither the outcome nor the foot is shown over another file than the
  one searched. Where the line is too narrow for all of it the count of positions
  is left out (`Finished depth 8`), a run cut short says only why (`ChessDB
  stopped answering`, `Stopped at its limit`), and resting on the line says the
  rest. At
  its end: `Finish depth N` while a search with no depth runs.
- **Line** — one row over the table, written as an engine line is: what to
  expect from here, then the search's line from the board
  (`+0.23  5.Nbd2 d6 6.c3`): our best move, the reply played most, and so on to
  where the search ends, a trap reply marked `?`. Clicking a move plays the line up to it, which
  on a repertoire chapter adds it to the chapter; resting on one draws the
  line's first move on the board and floats the position of a later one; the chevron opens a long line out.
- **Table** — at our move `Your move`, `Expected`, `Engine`, `ChessDB`, `They
  play`; at theirs `Their reply`, `Played`, `Expected`, `Engine`, `ChessDB`; then
  a button on each move with traps in the lines after it. The columns stand
  evenly apart, header and rows alike. `Expected`, `Engine` and `ChessDB` are
  evaluations from White's side, as everywhere in the app; resting on a column's
  name says which way is better for the side prepared (`Lower is better for
  Black.`). `Expected` is what the move is worth when the side
  prepared plays its best and the other replies as players do: the evaluation
  its expected share of the points stands for. Drafts carry that share in
  `[%score]` and the evaluation, from the side prepared, in `[%expectimax]`,
  which the Replies tab reads. (A `[%score]` beside a `[%games]`, in older
  drafts, is what players scored in that many database games.) With `Other side
  too` the one column is two, `White` and `Black`: each side's own search of the
  same board. `Engine` is the engine's word alone, its depth on hover. `ChessDB`
  is that database's, looked up online for the board's position once the board
  has rested there, never searched for; a move it has not scored is a dash, and
  with no answer from ChessDB there is no such column. `ChessDB column` in the
  settings turns it off, and then no position is sent.
  `They play` is the reply a move of ours meets most and how often (`Bc5  47%`,
  a trap's marked `?`; a long move is cut before the number is, and said whole
  on hover); `Played` is how often players make the move, a column only where a
  move has a share (their replies; our moves too with `Other side too`). The
  button reads `2 traps` and lists those two in the Traps list (on hover `2 traps in the
  lines after this move. The likeliest comes up in 1 of 12 games from here.`).
  A pane too narrow for all of them says `2` under `Traps`, then leaves out
  `They play`, then `ChessDB`, then `Engine`, never `Played` or `Expected`. A
  model stand-in share reads `~38%` with `~ Estimated by Maia where database
  games are sparse.` (the model named is the one the search used); a trap reply is marked `?` (`Trap: Played 34%, loses 1.8
  against their best`). The Engine hover's depth can be `Depth unknown (saved or
  database result)`. A number nobody has given is
  a dash (`Nothing has scored this move`). In a mainline book the last column is
  `ChessDB`. Clicking a row plays the move; resting on it draws the move on
  the board, except over the rows that come up under the pointer after a click,
  until the pointer moves.
- **Table states** — `Evaluating the first moves…`, `The game is over here.`,
  `Not reached yet.` / `The search ended before this position. Expectimax
  goes on from here.`, and while a search runs on another line `This position
  is outside the search.` with `Go to where it started`.
- **Foot** — `Make lines` (`Write the best moves as lines in a draft chapter
  beside this one, traps marked ?`), then `8 lines in Main (draft)` with
  `Open`, which opens the draft where the search started. While a draft chapter is on the board: `8 lines proposed` with
  `Add to Main` (the chapter the draft was made for). After a search of the analysis board in Repertoires,
  which has no chapter to draft beside, the foot offers `Save to
  repertoire…` instead. Save failures show `Retry save` / `Discard tree save` and
  `Discard draft save`.
- **Traps list** — takes the left column (View ▸ `Traps`, the bar's `Traps`, or
  a row's `2 traps`). `Back to the list` (the arrow at its top, the bar's
  button again, View) restores what was there. `Traps` | `Only moves` |
  `Practical` picks the kind; `This chapter` (shown while the board is a
  chapter or a line looked at from it; on from the start where the chapter
  plays to any of that kind, off where it plays to none, as after a first
  search from its last move) narrows it. Pressed where there are none, it says
  `None in this chapter.` over `Show all 12`. From a row's button it has that move's
  traps alone, headed `After 3…c6`, as many as the button said, also while the
  search runs; the `✕` there lists every search's again.

  The positions stand under the moves their lines share: `1.e4 e5 2.Nf3 Nf6
  3.Nxe5  9`, then `3…c6 4.d4  5` where more than four part, at most three
  headings deep, a click on one folding it. A trap alone has no heading. The
  most worth knowing comes first: how often it comes up times what it costs.
  Each has its position on a small board, the moves to it from its heading,
  `5.Bd2 Qxe5 6.Bc3?` (the whole line on hover), `Played 38%, loses 1.0`, the engine's evaluation after it (`+1.30`;
  on hover how often games get there), and `Add`, or `Added` once the chapter
  plays to it. The count's line has `Train` for the trap that is open and `Add
  all`. A right click has `Train this line`, `Copy FEN` and `Remove`. Empty:
  `What a search from the Expectimax tab finds is listed here.`

## Actions

**Search** — `Expectimax`, or Repertoire ▸ `Expectimax from here`
(where the tab exists and a position is on the board and not hidden; nothing
is written to the document) → searches the board for the side at the bottom:
our best `Moves compared` engine moves at the start, then `Moves compared
later` of ours at each move after, against the replies players make, the likeliest
positions of each depth first. On a repertoire chapter the search plays the
moves the chapter already has for its side, and at its first move sets the
chapter's move beside the engine's best. With `Other side too` the board is
searched for the other side as well, roles swapped, on the one engine; that
second tree's failure never fails the run. The board's engine goes on beside
it, on a few cores ([workspace](workspace.md#actions)). Values appear level by level. Refusals: `A search is already running.`,
`Nothing is on the board.`, `Finish the puzzle first.`,
`Finish saving the previous search tree first.`

**Pause / Finish depth** — `Pause` stops after the position under way and keeps
the tree; `Finish depth N` scores the whole current level, then pauses. A
search with no depth runs until paused or its 25,000-new-position budget.
Closing the window pauses a running search the same way and saves its tree
before the engines stop (`Saving the search before closing…`, for up to ten
seconds), so `Resume` continues it next time; a close the user backs out of
leaves the search running.

**Resume / Deeper** — `Resume` shows where a tree with the same settings
covers the board (in memory, else the newest saved tree for this board) and
continues from the board; `Deeper` shows where that tree already reaches the
asked depth and raises `Depth` by one; replies rarer than `Skip replies
rarer than 1 in` allows are valued where they stand at any depth and never hold
`Deeper` back. A saved tree that cannot be read is
passed over for an older match → `No saved search is available for this
board.`

**Browse while it runs** — a running search stays where it was started: moving
on the board reads its tree at the new position and starts nothing. It stops,
keeping what it has, when the document or the side at the bottom changes. To
search from another position, pause and press the button there: `Resume` goes
on from the board with the values already found, comparing `Moves compared`
candidates at it.

**Build lines** (the ChessDB mainline book) — `Build` → our move is the chapter's own where it has
one, else ChessDB's best (ties to the move masters played most); their replies are the masters' moves from
`master_games.db` within `Replies followed for` half-moves of the board (empty is 8):
the most played, and every other one met in at least one of `Skip replies
rarer than 1 in` games (default 100, counted from the board over all the games
there) and played ten times or more. Past that the line goes on with the most
played reply, and where masters never went with ChessDB's best, to at most 40
half-moves; `Resume` on a position inside a finished book runs its lines to 40
from there. Where ChessDB does
not know the board's position or a reply masters play, Stockfish gives the
score and our answer (depth 30, or after two minutes the depth reached once
that is at least 20; it starts only when first needed, and `Pause` does not
wait for it), so no reply is counted
as level for want of a score. A position neither could answer is left to do:
`Stopped at depth 8 · … · Stockfish could not answer where ChessDB had
nothing`, and `Resume` asks again. While Stockfish thinks the status line
reads `Depth 3 of 40 · new to ChessDB, asking Stockfish` (`Asking Stockfish`
where that does not fit). A position ChessDB is late with is asked about up to
three times, and three misses in a row end the build (`Stopped at depth 8 · … ·
ChessDB stopped answering`; at the board's own position `ChessDB did not
answer.`). Within those half-moves the masters' replies
are followed from positions ChessDB does not know too. ChessDB refusing or
1,000 requests stops it with what it built (`Stopped at depth 21 · … · asked
ChessDB all one build may; Resume goes on`); `Resume` continues. Progress is
said of the 40 half-moves (`Depth 13 of 40`), and a finished book is
`Finished · 733 positions`. A finished book reads `Deeper`,
which branches to the opponent's next choice; `Resume` with more half-moves
or rarer replies asked for adds those and keeps the lines it has. The
other settings are not the book's: changing them never costs
it its lines.

**Remote evaluation** — `Evaluation` ChessDB or Lichess sends positions only
when chosen, one request at a time, at most 1,000 per run; misses fall back to
Stockfish and an outage hands the rest of the run to Stockfish. Remote scores
never enter `eval_cache.db`.

**Make lines** — on a writable repertoire chapter, for its side, after a run
(started there, or on the analysis board since saved as that chapter and
still holding the line searched) → a draft chapter `<chapter> (draft)` (then `(draft 2)`…; a `/` in a course
section's name becomes `_`) beside it: one game
per line the search answered, at most 100, the lines that start with the same
reply together and the reply games take most often first; near-copies fold
into a kept line as a sideline of at most 6 plies. A line that comes to a
position another line or the chapter answers is written up to that answer,
which says `Transposes.`, so no answer found is left out and none is written
twice; lines whose
every move of ours the chapter already plays are left out; a trap no line
already plays follows the lines, unless the chapter has every move of ours in
it. A position is answered with one move whatever the move order: the
chapter's own where the search looked at it, else the move of the likeliest
line through it. Each line is continued by up to 6 plies of Stockfish's best
line, unvalued (in the mainline book only where the line ends on
Stockfish's own answer). Refusals: `The chapter already has these lines.`, `The chapter was moved, renamed or
deleted since …`. A write with an uncertain outcome is retried with the same
path and bytes, never written twice.

**Add a draft's lines** — `Add to <chapter>` on a draft, on the tab's foot or in
the Repertoire menu → every line of the
draft moves into the chapter it was made for (the one in its folder it is
named after), that chapter opens at the move the draft was at, the draft's tab
closes and the emptied
draft goes to Deleted chapters; the bar says `8 lines added to Main`. Lines
deleted from the draft first are left out. A draft whose chapter was renamed
or deleted has no such button: its lines move from the outline (`Move to
chapter…`). A refusal says why and moves nothing.

**Open a trap** — click its row (or ↑/↓ while the list is up) → the position in
the open chapter when it plays the line that far, else the whole line on an
analysis board from the searched side. Its tab is called `Trap · Petroff`
(`Only move · Petroff`, `Practical · Petroff`) after the repertoire it is
looked at for. While it is up the left column has the Traps, not the
repertoires, and in place of the arrow a button `← Petroff`, which goes back to
the chapter where it was left, with its lines in the column. `Edit opening
books` and `Deleted chapters` still open there. That board is used again for the next line until
something is played or edited on it or a search is started from it, so walking
the list leaves one tab, also after a restart. The list keeps its place on the
screen from the first click on, and its length when a line is added from it.

**Add / Add all** (in Repertoires, on lines for the chapter's side from where it
starts) → the lines go into the chapter as one edit, which one undo takes back,
and the board goes to the first of them there; from a trap's own tab the
chapter comes up first. `2 lines added to Main`. Written at once, on Read too,
unless moves already wait to be saved: then they wait with them.

**Train this line** (on traps for the chapter's side from where it starts) —
`Train` over the list, or a trap's right click → the line
is found in the open chapter or a sibling and trained in the Train tab;
otherwise, asked once, it is added to the chapter's draft and trained there.
From a trap's own tab the chapter it is looked at for comes up first.

## Data

- **Draft chapter** — a normal chapter file with `// Draft` in its heading
  ([repertoires.md](repertoires.md)). Each game is named (`Event`, plus
  `ECO`) after the last position of its main line the bundled opening book
  names, else the draft's name; the opening family two or more lines and
  most of the draft share is left off (`Two Knights Defense`, not `Italian
  Game: Two Knights Defense`), and lines that come out with one name add the
  last replies that part them (`Open Defense 5...Bb4+ 6...a5`). It carries `[CumProb]`. Every move's comment
  carries `[%expectimax +0.42]` (centipawn equivalent of the score)
  and `[%score 53.8%]`, both from the repertoire's own side; a line's first move `[%cumProb 29.3%]`; a trap reply
  is written with `?` and says why in words before its tokens (`Trap: played
  44%, loses 0.9.`). The values follow a line dragged into a real chapter.
- **Search trees** — v4 `tree.json` under
  `<repertoire>/.cap-generation/<chapter>.pgn/v2-<run id>/`, written under the
  document lock, one per side searched. Each save keeps that run plus the
  newest 16 earlier `v2-*` runs of the chapter; `v2-agent-*` runs and other entries are never pruned.
  A tree with no horizon is written as `max_depth` 512. Narrowed trees carry
  algorithm version 4. A search not started on a repertoire chapter (the
  analysis board, Players) keeps its tree in memory only.
- **Finds** — `finds.db` in the support folder: one row per kind, side and
  position, replaced by a newer finding; at most 1,000 per run.
- **Engine cache** — `eval_cache.db` in the support folder, keyed by position
  and depth, shared with the audit.
- **Agent searches** — the chess-prep MCP `expectimax_run {chapter}` writes
  `v2-agent-<run id>/tree.json` beside the chapter (engine depth 14, no loss
  window, the chapter's side), which the app's `Resume` continues;
  `expectimax_resume {chapter}` copies a compatible app tree into a new run,
  never editing it (`tools/mcp/chess_prep/expectimax_chapters.py`).
- Read by: the Replies tab's score column (comment tokens), the Traps
  list in every mode with a list.

## Invariants

- One heavy engine job at a time (`EngineJobs`: a search, its draft lines, an
  audit, a review of the user's games or a check of a player); the board's engine goes on beside it on the few cores the job's
  engine is started without.
- A search never writes into the chapter it was started from.
- Resume reuses a tree only when side, rating, reply source (and fallback),
  evaluation source, engine depth, candidate counts and reply coverage match;
  values of different settings are never mixed. A mainline book goes on from
  any book of its side.
- An engine or model that cannot answer one position stops the run, not the
  tree: what was built is saved, offered to `Make lines` and resumable. Only a
  board that cannot be scored at all fails the run.
- A database reply source that cannot be asked stops the run with its own
  sentence; it never silently becomes a model search.
- A search keeps the opponent model it started with, and a saved tree is
  resumed only under the model that built it.
- Find kinds and thresholds: trap (reply played ≥ 20% losing ≥ 50 cp against
  their best, leaving us ≥ 0 and ≥ 50 cp above our best at our last turn),
  only move (others lose ≥ 150 cp, our best between −150 and +300, and not a
  capture nobody would miss: of the piece that just moved, or of one worth
  more than the piece taking it), their only move, practical (≥ 30 cp worse for the engine, ≥ 0.02 better in expected
  score); a line whose own moves give up more than 300 cp is left out
  (`lib/chess/generation/finds.dart`, `traps.dart`).
