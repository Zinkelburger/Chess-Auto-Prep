# My games

A player gives the app their Lichess and/or Chess.com username, or a PGN file
with their games in it. It gets the games and says two things about them:
where each left their opening book, and which of their moves were mistakes,
each of those a puzzle to replay. They leave having fixed a line or replayed
their own blunders, one click from the game it happened in. With no book
chosen the games are read against every repertoire.

Code: `lib/features/my_games/`: the column (`MyGamesPanel`, `MyGamesBlock`,
`addPgnGames`, `GamesList`, `PuzzleList`, `PuzzleActions`, `PuzzleFilters`), the
card
(`PuzzlePane`, `SourceGamePane`, `BookPane`), the owners (`GameBook`,
`TacticsSet`, `PuzzleTrainer`, `SourceGames`, `MyGames`, the usernames'
`MyAccounts`, `GamesDownload`, `PgnFiles`, `SetAdditions`), the engine's pass
over one game (`engine_pass.dart`) and the copy (`book_words.dart`,
`my_games_words.dart`). `MyGamesView` (`lib/app/my_games_view.dart`) composes
them, `MyGamesRequests` (`lib/app/my_games_requests.dart`) holds which part is
up and the ways between the games and the puzzles, `PuzzleInView`
(`lib/app/training_visibility.dart`) keeps a puzzle on the board only beside
its controls, and `lib/app/mode_wiring.dart` wires it all. Pure parts are in
`lib/chess/tactics/` and `lib/chess/book/`; downloads in
`lib/net/recent_games.dart`; the games cache and usernames in
`lib/storage/my_games_files.dart`, `my_games_notes.dart` and
`my_accounts.dart`; which moves solve a puzzle in
`lib/chess/tactics/right_answers.dart` and
`lib/engines/right_answers_check.dart`. The verdict panel, the repertoire
index and the opening book's menu rows are shared with other modes
(`lib/workspace/book/`).

## Screen

Reached from the mode menu (`My games`, last under `Study & games`). One column
left, board middle, reading card right; no game counter under the board. The
column's switch changes what the column lists and what the board is for; the
column, the board and the card stay where they are.

### Column

- **Top line** — `My games`, the download button and the puzzles as one button,
  the same whichever part is up.
  - The download is a symbol in one place: `Get games`, `Pause` while it runs,
    `Resume` after a pause, each in full on hover.
  - `Play 228` is how many puzzles are not solved yet of what the filters and
    the search let through, or all of them once they are solved; `Play` alone
    where the number has no room. `Resume` while a sitting waits, `Show` while
    a puzzle is up. With none to play it is not there.
- **Under it** — only once there is something to say, where the fetching
  stands: one line while it runs, what it came to on two at most, all of
  either on hover, and a failure whole. `Could not read the puzzles` with `Try
  again` on the games and the openings; the puzzles say it in place of their
  list.
- **No username** — `Add your Lichess or Chess.com username, or a PGN of your
  games, to see where they left your book and to turn your mistakes into
  puzzles.` with `Add accounts` and `Add PGN`, and nothing else while there
  are no puzzles either.
- **Games | Openings | Puzzles** — what the rest of the column lists. Each
  part keeps its search, filters and place while another is up.
- **Games** — `Search by opponent, date or move` with a filter button (`Time
  controls`, with a site username; blue while one is off) that opens the
  `Bullet` / `Blitz` / `Rapid` / `Classical` chips under it; `{n} games,
  newest first` (`{shown} of {n} games` while searching); then the games that
  came the last time any did under `New (24)` and the others under `Earlier
  (176)`, or with none of them new no heading; one row per game: `Won vs rival
  (2105)` with the review's counts at the right (the worst of them, `1 blunder`, all on hover; `clean`; nothing
  when the review has not seen the game), over the verdict tag with the date
  at its right, so a narrow column cuts only a long name: `6.f3 left book`,
  `7.Nf3 not in book`, `5.d3 book ended`, `in book to the end`, `another
  opening`, and nothing when the book has no lines for that side (the Book tab
  says so). Counts with puzzles behind them that the
  filters' kinds let through are in the accent and play those puzzles. The
  game on the board is highlighted.
- **Openings** — `{n} games compared` with the same filter button, then the games that left the book grouped by
  the same move at the same position (or the same place the book ended), the
  ones with a new game first and then most games first, under `You left book
  (n)`, `Not in your book (n)` and `Book ended (n)`. A row reads `6.f3 · 3
  games, 1 new` over `Book 6.Be3 · {file}` (`after 5.d3` over the file for a
  book that ended).
- **Puzzles** — the search with the `Filters` button, blue while they are
  other than they start; `{queued} of {total}` with the kinds let through where
  they fit (`231 of 519 · 132 blunders, 99 mistakes`, else on hover); then the
  rows under `Not tried (9)`, `Failed (5)` (the last time)
  and `Solved (217)`, in that order and each the newest game first (no heading
  while none has been tried; during a sitting they stay where they were): the
  move (`23... Nxe5??`) with the record (`2/3`, tooltip `Solved 2 of 3 tries`;
  blank for one not tried, or `solved` / `failed` in the current sitting) over
  `date · vs opponent`. The puzzle on the
  board is highlighted.
- **Filters** (under the search, saved at once) — kind chips `Blunders ??`, `Mistakes ?`,
  `Inaccuracies ?!`, `Custom`; `Group by game`, `Random order` (within Not
  tried, Failed and Solved), `Hide one-star`; `Last [n] days` (tooltip `Counted
  from the date the game was played.`).
- **Messages, games** — `Reading your games and repertoires…`; `No games saved
  yet.` with `Get games`; `Nothing matches "{q}".`; `None of
  these games left your book.`; `Could not compare your games.` with `Try
  again` (a problem line over the last comparison when an earlier one is
  shown; books that could not be read compare nothing until they can).
- **Messages, puzzles** — `Reading puzzles…`; with an account and no puzzles,
  `Get games to turn your mistakes into puzzles.` with `Get games`, or while
  they are gone through `Your mistakes appear here as they are found.`; `Could not read the
  puzzles: {detail}` with `Try again`; `No puzzles from the last {n} days.`
  with `Include older puzzles`; `Your filters rule out every puzzle you have.
  Open Filters to loosen them.`; `Nothing matches "{q}".`

### Card

One set of tabs: `Game`, `Puzzle`, `Book`, `Review`, and `Explorer` when
opened. Turning to the puzzles brings `Puzzle` up, and turning away from them
`Game`.

- **Game** — the moves of the game on the board, headed by its players. While
  a puzzle is on the board it is the game the puzzle came from, read and not
  played: `White (Elo) – Black (Elo)`, the date, the review's counts,
  and the moves with the puzzle's in bold with its mark, scrolled into view.
  Until the answer is on view the moves stop at that one, over `The rest shows
  with the answer.`; after it the result and the whole game show, a move clicked opens the
  game there, `Open the game` opens it at the puzzle, and under `Answer` are
  the answer's own moves. `Play a puzzle to see its game.` / `This puzzle has
  no game.`
- **Puzzle, idle** — blank, but for a sitting that waits: `Session paused.`
  with `End session`.
- **Puzzle, solving** — `White to play` (`· 2 moves` for a longer line), `vs
  opponent · date`, `You played h5 (inaccuracy)` (after the answer: `, allowing
  Be2   +0.6 → -0.1`), a fixed-height feedback line, the buttons (`Show
  solution` → `Analyze` once finished; a reset icon `Try it again from the
  start`; `Skip` → filled `Next` once scored), `Rate` with five stars after
  finishing, then `‹ Puzzle 3 of 26 · 2 solved · 1 failed` with `End session`,
  and `Go to the next puzzle after a solve`. Nothing moves as feedback changes.
- **Recap** — `Session complete`, `Solved` / `Failed` / `Skipped` figures,
  `Accuracy 78% · 4m 12s total · avg 21s per puzzle`, `Retry mistakes ({n})`
  (filled; plays the failed and skipped puzzles again) and `Done`.
- **Book** — the verdict in full (`You left book: 6.f3 (book 6.Be3)`, `Not in
  your book: 7.Nf3`, `Book ended after 5.d3`, `In book to the end`, `Another
  opening`, `Your book has no Black chapters`) over the game line; then
  `Played` and the move, `Your book` with each move the book plays there, its
  line count, how the fullest file goes on and that file's name; `Show the
  move` and `Open in Repertoires`. `Open one of your games from the list to
  compare it with your book.`; for a saved game older than the ones compared,
  `This game is not among the ones compared with your book: the newest 200 of
  the time controls you chose.`
- **Review** — the engine review every mode has (`Game review` elsewhere), of
  the game on the board.
- While a puzzle is on the board Book and Review say `Hidden while the
  puzzle is up.`, and once it is finished `Open the game to compare it with
  your book.` / `Open the game to review it.` with `Open the game`.

### While an answer is hidden

The board shows the puzzle as far as it is found and the arrows go no further.
The Game, Book, Review and Explorer tabs, the Positions and the engine
show nothing that follows, the engine cannot be turned on, and the puzzle's own
row does not open its game. The puzzle set never shows its answers with no
puzzle up either: before a sitting and after its recap it stands where it was.

## Actions

The menus: File — `Get games` (`Pause`, `Resume`; once there is an account),
`Add PGN`, `My accounts`, with a game open `Save a copy`, `Opening book:
<name>`, which opens a searchable list to use another (once there is a book),
and `Edit opening books` ([Repertoires](repertoires.md)); Board — `Flip board`,
`Copy FEN`, `Copy game PGN`, `Edit moves` (the strip of marks and the note,
which has its own `Done`), and for a puzzle the first two; Puzzle, while one is
up — what a puzzle's row has on a right click (`Row menu` below). Playing the
puzzles is on the column's button and the rows, and solving has its buttons and
keys on the Puzzle tab.

**Add / change accounts** — `Add accounts`, or File ▸ `My accounts` → dialog
`My accounts` with `Lichess username`, `Chess.com username` and `Only your
username: your games are public. Leave one blank if you do not play there.`,
and with PGN files added `Names used in PGN files` (semicolon-separated) and
each file as a removable chip → `Save` stores them (a profile address as the
username in it); nothing downloads. A changed or cleared name drops games a
paused review left queued. Where a new name in PGN files makes the user the
other player of a saved game, or neither, that game counts as not reviewed and
the puzzles made for the wrong player go; a name nobody in the files has takes
nothing away. Failure: `Your account names could not be saved.` (the names are
still used).

**Add PGN** — the button or File → a PGN file, over-the-board games above
all → where a name or username of the user's is in it their games come in at
once; otherwise `Which player are you?` asks for one of its players (`Add 24
games`), filled in only where nobody else could be the user: the one in more
than half of the games, with no opponent in more than half too. The file stays
where it is and is read again by every `Get games`, so one kept up to date is
added once; a file that is gone has nothing new. The user's games in it go into
the games cache and from there are compared, reviewed and practised like
downloaded ones. `Vexler,A` is `Vexler, Ada`; `Vexler, Bruno` is not, and a
FIDE ID in the file decides. A game corrected in its file (a name, the date,
the last moves added) stays the same game with its puzzles and their history,
and is reviewed again only when its moves changed; one taken out of the file
goes, as do the games of a file taken away, unless another file has them. `No
games in {file}.`; `Could not read {file}: {detail}`. A file whose removal
could not be saved stays with its games: `Could not remove {file}. Try again.`

**Time-control chips** — at least one stays on; locked while a review runs →
saved in settings (`myGameSpeeds`), drops the paused queue. They decide both
the games compared with the book and the ones reviewed. A game with no
readable `TimeControl` always passes; daily/correspondence counts as
`Classical`.

**Get games** — the download button or File ▸ `Get games` → one pausable job
per press. For each account it downloads every game of the chosen speeds played
since the last download that left nothing out, however many there are; the
first time, or for a speed chosen for the first time, the newest 200 and
everything since the oldest of the newest 200 already saved, so a gap in an
older file is filled. They are saved into the games cache; then every game that
just came in, from any account or file, is reviewed, newest first (at most 100
of each), and after them, for an account or the files with fewer than 20 of
those, the newest older games no review has done, to make up the 20. A game
without a date counts as the oldest. Each is judged by a Stockfish of its own
at depth 15. The review is an engine job like a search or an audit: the top bar
names it (`Review of your games · running`, which leads back here), the board
engine goes on beside it on the cores it leaves, and while another job runs it
says which one to stop first and keeps the games queued. A move is `?!`, `?` or
`??` by the rule of a [game review](pgn-viewer.md), a forced mate missed or
allowed included; each becomes a puzzle from the position before it, the
engine's line as the answer and every other right move beside it (see Solve). A
mistake with more than four right first moves is marked but makes no puzzle,
since almost any move would solve it; nor does one where that closer look finds
the move played as good as the best, or where the game was decided and stayed
so (mated when already lost, a long mate let go with a won game). A mate in
three or less let go is a puzzle even in a won game, and there only a mate
answers. Status lines: `Getting your games…`, then how far it is (`340 games
downloaded`), `Looking for your mistakes… 3 of 20`, `24 games reviewed · 9 new
puzzles, 5 hidden by filters · 160 older games left`: another press goes on
with those; `No new games`. Failures: `Set a username first.`; `Analysis
failed: {detail}.`; `Analysis failed: the puzzles could not be read.`; per site
`Could not reach {site}, and no games are saved.`, `{site} is limiting
requests; try again in a few minutes.`, `{site} has no player by that
username.`, `{site} could not answer (HTTP {n}).` A site that cannot be reached
is answered from its saved games: `· Lichess not reached, using saved games`. A
download that got only part of the games keeps them, says what is missing (`·
Chess.com: could not read 2026-08`), and the next press asks for that part
again. A sitting goes on undisturbed while games come down and puzzles are
added.

Games that were never downloaded give puzzles too: `Add mistakes to puzzles`
in the [PGN Viewer](pgn-viewer.md#actions), on games reviewed there.

**Pause / Resume** — `Pause` → `Pausing…`, stops after the game being judged →
`Paused — {n} games left`; `Resume` carries on without downloading again. A
game's puzzles, its done mark and its counts are one write, so a game cut off
midway is judged again and none is mined twice.

**Check** — showing the games, the openings or the Book tab, a download, a
username or time-control change, another book in use or a repertoire file
written → the newest 200 saved games of each account, of the chosen time
controls, are read against the non-draft chapters of the book in use for the
side the user played. A later read overtakes an earlier one. A game is in the
book up to the *last* of its positions any chapter reaches, by any move order,
so a transposition counts and a game that leaves and comes back is judged from
where it last left. Fewer than two plies in the book is `another opening`, not
a deviation. The move played from that last position is the verdict.

**Open a game** — a row → the saved game on the board from the user's side, at
the move that left the book (after the book's last move when it ended). An
Openings row opens its newest game the same way. ↑/↓ walk the Games list as
the search leaves it.

**Show the move** — back to that moment after walking the game.

**Open in Repertoires** — the file with the most lines through the position,
in Repertoires at that position. Clicking a book move's file name (`Open
{file} here`) opens it after that move.

**Play** — `Play 228`, or a puzzle's row → the puzzles come up with the
Puzzle tab, and the queue (the filtered, searched list in its order, without
the solved ones while others are left) starts. From a clicked row it starts
there (a solved row plays the whole list), goes on to the end and then back to
the rows passed over. Deleting the puzzle on the board goes on to the next.

**Play a game's puzzles** — its counts in the Games list → a sitting of just
those, in the order they were played, of the kinds the filters let through
whatever their date (one-star puzzles are left out while `Hide one-star` is on). A sitting
under way waits with its results, and `Resume puzzles` goes on with it after
the recap.

**Solve** — play on the board. A right move: `Correct! (1/2)` and the
opponent's reply follows after 600 ms; the last one: `Correct!`. A wrong move:
`Incorrect — {san} is not it.`, the board stays at the puzzle.

Right is what holds the position, not the one move the engine named first:
every move that gives up less than 0.05 of the best one's winning chance
(-1 to 1; about 27 centipawns in a level game, more when one side is winning),
each mate of a mating side, and any checkmate; never the move played in the
game. That is half of what a review marks, because a search this short is now
and then that far out: compared with a deeper one, a move clearly worse got
through in 7% of cases, and in 23% at twice the width. A right move that is not
the stored one ends the puzzle and names the best: `Correct! Bd3 works too.
Best is Bf4.` Where the best move mates, `Correct! Qe5 wins too. Qh7 mates in
3.`; a checkmate is `Correct! Ra8# is mate.`

The review writes the right moves into the puzzle. A puzzle made before that,
or by hand, is looked up once by a private Stockfish (1 core, 64 MiB, depth 15)
while it is on the board, and keeps the answer; a move played before the
look-up ends reads `Checking…`. It ranks five moves. Where all five are right,
or ranking them takes more than 10 s, any other move is compared with the best
one by itself when it is played, and a right one is kept too. When no answer
comes (no engine, another 10 s) it reads `Not checked — {reason}` and grades
nothing. Only the first attempt at a puzzle in a sitting is recorded
(`ReviewCount`, `SuccessCount`, `LastReviewed`, `TimeToSolve`, `LastResult` in
its headers); a later solve reads `Solved, after a wrong try.` With
auto-advance on (default) the next puzzle comes 3 s after a solve. A write that
fails shows `Not saved: {reason}`.

**Leave and come back** — another part, tab or mode puts the puzzle down: its
sitting waits with its results, and nothing played elsewhere is judged. Coming
back to the puzzles goes on by itself at the same puzzle, with the moves
found, the words about the last one and the clock as they were. `Resume
puzzles` and `Show puzzle` do the same from anywhere in the mode.

**Open the game** — the Game, Book or Review tab of a finished puzzle,
or the menu of any row but that of the puzzle being solved → its game on the
Games side, at the move the puzzle is about, from the user's side, with
the engine on, its verdict in Book and its review a tab away. Back (Alt+←)
returns to the puzzle. A game no longer saved comes up from what the puzzle
kept of it, and a puzzle of no game (`Open on analysis board`) alone, both on
an analysis board.

**Show solution** — the button or Space → `Solution: {moves}` and the
board steps to the next answer move. Nothing is written; the puzzle counts as
skipped in the sitting.

**Reset / Next / Previous / End** — reset icon (an attempt already made
stands); `Skip`/`Next` or ↓; ↑ or `‹` goes back; `End session` or Esc ends the
sitting and shows the recap.

**Rate** — 1–5 stars after finishing, written as `StarRating`; clicking the
current star clears it. One star means `hidden from training` (with `Hide
one-star` on); the sitting under way is not changed.

**Analyze** — after finishing, the Game tab with the engine on, the board
still the puzzle's.

**Row menu** — a right click on a puzzle, or the Puzzle menu for the one on the
board: `Open the game`, `Copy FEN`, `Copy game PGN` (the saved game,
else the puzzle's own text), `Add game to study` (shared study picker),
`Delete puzzle` → `Delete this puzzle?` /
`{label} goes, with its review history.` The replaced file version is kept
with the backups and the game stays reviewed. Failure: `Could not delete the
puzzle: {reason}` (e.g. `The puzzles changed on disk. Try again.`).

**Keys** — on the puzzles Space shows the solution, ↓/↑ are the next and the
previous puzzle and Esc ends the sitting; elsewhere ↓/↑ walk the games.

## Data

- **Puzzle set** `Documents/tactics_sets/Default.pgn`, one game per puzzle:
  `Event`, `White`, `Black`, `Date`, `Result "*"`, `FEN`, `SetUp "1"`,
  `GameId`, `UserMove`, `MistakeType` (`??`/`?`/`?!`; anything else is custom),
  `OpponentBestResponse`, `Answers`, `SolutionPv`, `SourceMovetext`; the
  trainable line is the mainline, the eval note a comment. `Answers` lists the
  right moves of each turn, `/` between them and a space between turns, the
  stored one first, and `*` last where there may be more (`Bf4/Bd3 Qxe5/*`).
  Attempts add `ReviewCount`, `SuccessCount`, `LastReviewed`, `TimeToSolve`,
  `LastResult` (`solved` or `failed`; without it a puzzle solved once counts as
  solved), `StarRating`. `HintsUsed`, `FlawTags`, `CorrectLine` are kept in
  place but not written or read. A puzzle is identified by its FEN; mining
  skips FENs already present. Every header and comment must survive a round
  trip; edits touch only the puzzle's own game, and only attempts, ratings,
  `Answers`, deletions and mining edit the file: the board writes nothing in
  it.
- **Heading lines** at the top of the set: `; ChessAutoPrep-Analyzed-v1: `
  (base64url JSON list of reviewed game ids; always the first line; an
  unreadable one blocks mining) and `; ChessAutoPrep-Mistakes-v1: ` (base64url
  JSON, game id → `[blunders, mistakes, inaccuracies]`; unreadable means no
  counts). Written in the same save as the game's puzzles.
- **One writer**: while the set is the workspace document the session saves
  it; otherwise `TacticsSet`/`SetAdditions` write against the revision read
  and retry a lost race up to 3 times.
- **Games cache** `Documents/games_library/{site}_{username}.pgn` (`lichess_`,
  `chesscom_`) with a `.fetched` note (ms since epoch). Downloads merge without
  duplicates; appending new games keeps no version copy. Read by the games
  lists, the explorer's `My games` source and Players. A game opened on the
  board is an ordinary document of it, so moves and notes made there save into
  that file; a drawing stays on the board. `my_games.json` beside them notes,
  for each file and speed, when the last download that left nothing out began
  (without it the next download asks for more), the user's PGN files and which
  games came last. `pgn_games.pgn` holds the user's games out of those files,
  each under a `GameId`. Lichess: one streamed export (correspondence games in
  a second one, from half a year further back, since Lichess goes by when a
  game began), standard chess, no clocks, a connected token sent as a bearer
  header and dropped if refused; 429 waits 60 s, 120 s, 240 s, then gives up;
  transport errors retry after 2 s. Chess.com: monthly archives newest first.
- **Settings**: `puzzles` (the filter; `days` null means every date, the
  default), `autoAdvance` (on), `myGameSpeeds` (all four). Usernames and
  last-download dates are the shared preferences `lichess_username` /
  `chesscom_username` / `pgn_player_names`. The last place is kept as
  `myGames`, or as `tactics` on the puzzles.
- Verdicts are not stored; they are worked out again on each read from the
  repertoires (`RepertoireShelf`, drafts left out) and the book in use. The
  book is a set of positions, so a game is in book while it reaches a position
  any book line reaches by any move order, and is judged from the last fork it
  never returned to (`chess/book/book_check.dart`). Measured on 7,537 games
  against four course exports: a move-prefix walk reported "left book at move
  1–2" for 12% of White games, 15% against 1.d4 and 45% against 1.c4 that in
  fact left and re-entered the book 6–10 plies deeper. The first move pair must
  match (`bookEntryPlies`) before a game counts as in the book. Two hundred
  games per account is where an opening leak starts to repeat; twenty gave one
  game per entry.
- Network and offline rules: [Architecture](../ARCHITECTURE.md).
