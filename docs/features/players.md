# Players

One mode for preparing against named people: a tournament field, a club
regular, or yourself. It has two levels. The **list** is a page of everyone
the user prepares for and the groups they are in. Choosing a person opens the
**board** with what they play, their games and where they go wrong, and
everything kept about them beside it. The user leaves with the games on disk,
the weak spots found, and their answer saved in a prep study or a prep sheet.

Code: `lib/features/players/` (owners `Players`, `PlayerAnalysis`,
`PlayerHunt`, `PlayerBook`, `SavedGames`; `PlayersScreen` is the list,
`AnalysisPanel` the open person's column with `person_header.dart` and
`PersonAbout`; `PersonActions` is what both do with a person; tabs
`PlayerTreePane` and `PlayerBookPane`; `PlayerReads` reads their games,
`likely_lines.dart` finds the ways into the book and `lines_to_train.dart` the
lines to train for them), composed in
`lib/app/player_wiring.dart` (`PlayerModes`) and `lib/app/player_views.dart`.
Who is open is the window's to know (`WorkspaceRequests.opened`).
Shared: `lib/chess/players/` (`Player`, `PlayerGroup`, `readPlayerList`,
`PlayerDownloadRange`), `lib/storage/player_files.dart`,
`lib/storage/player_reports.dart`, `lib/storage/saved_players.dart`,
`lib/storage/master_players.dart` and `lib/chess/players/master_names.dart`
(a player's games in the master database),
`lib/chess/players/found_player.dart` and `lib/net/player_search.dart` (who US
Chess and FIDE have for a name; `NameSearch` asks for the dialog),
`lib/storage/my_games_files.dart` (download cache), `lib/net/recent_games.dart`,
`lib/net/player_ratings.dart`, and the Study owner
(`lib/features/study/studies.dart`) for prep studies.

## Screen

The mode opens at the level it was left on, on the same person, also after a
restart (`lastPlace`); someone removed since leaves it on the list. Back and
Forward go between the list and the people opened, and name them (`Players ·
Jane Doe`).

### The list

A full page (no board), capped at `playersPageWidth`: one table in an outline,
a line to a person, hairlines between.

- **Over it** — `All players` / `Groups`, the search (`Search name, ID or account`
  / `Search groups` on hover) and, at the right, the one filled button (`Add
  player`, `New group` over the groups). Inside a group a line above says where
  one is: a back arrow (`Back to groups`), the group's name and `2026-10-10 · 5
  rounds · 18 players · 5 prepared`; its study is `Prep study` and `Train` beside
  the filled button.
- **People** — `Player`, `Rating`, `Accounts`, `Games`, and `Prepared` ticks in a
  group. What is not known is an empty cell. Accounts are the usernames, one
  that is the same on both sites once, then `1 suggested` where research found
  more; `Games` is how many are saved. On hover: the US Chess and FIDE IDs on the
  name, the sites on the accounts, `Downloaded 3d ago · 2 PGN files` on the games.
  In a narrow window the accounts go under the name. A click opens the person;
  the person opened last has the selected row. The row's menu (a right click, or
  the `⋯` under the pointer) holds `New prep study` / `Open prep study`, `Edit
  player`, `Link study`, `Unlink prep study`, `Delete saved games` (only when some
  download can go) and `Remove player`, or in a group `Remove from group`.
- **Groups** — `Group`, `Date`, `Players`, `Prepared`. A click opens one; its menu
  holds `Edit group` and `Remove group`.
- **Notices** — a fixed-height progress line, the rating lookup status with
  `Stop`, unreadable player rows and group files, `Could not count the saved
  games.` with `Try again` (the counts from before stay), and a failed save
  (`Could not save.`, plus what the disk says, such as `The disk is full.`)
  with `Retry save` / `Discard failed edit and reload` (or `Try again` for a
  failed load). A failed save stays on screen, through reloads, until one of
  those settles it. The open person's column says it too.

### A person

Each person has a tab of their own over the window, with their own board and
games ([Tabs](workspace.md#screen)). The column (`AnalysisPanel`) beside the
shared board; pane tabs
`Player openings` (pinned), `Game`, `My book` and `Explorer` open, `Expectimax`
from the pane's `+`.

- **Top** — the back arrow (`Back to all players`, `Back to Club Open`) and the
  name of the list, which is found as it was left: the same group, search and
  place in it. In a group, `‹ 3 of 18 ›` steps to the player before and after
  in the list's order, whatever the search shows of it. The next one's games
  are read ahead, and those of the last few people are kept while their files
  stay as they were, so a step waits only for someone not read yet.
- **Name and rating**, with one `⋯` (`Player actions`): `Edit player`, `Get
  games…` when they have an account, `Add PGN`, `Add master games`,
  `Refresh`, `Unlink prep study`, `Delete saved games`, `Remove player`.
- **`New prep study` / `Open prep study`**, and in a group the `Prepared` tick.
- **About** — one line of the notes, the suggested accounts and the accounts.
  It unfolds, and stays unfolded from person to person: accounts and IDs,
  saved-research suggestions (`PlayerLookup`, see Data), the whole notes, the
  groups they are in (a click steps through that group from here, × removes
  them from it, `Add to group`), and the linked studies (a click opens one, ×
  unlinks it, `Link study`).
- **Status** — `412 games · Chess.com (jdoe) · downloaded 3d ago`, plus
  `n unmatched` / `n unreadable or nonstandard`; while busy, the step with
  `Cancel` and a bar; errors with `Try again` and `Details`.
- **`As White` / `As Black`**, `Search games`, the game count beside a
  `Filters` fold (`Filters (n)` when some are on). They are there while the
  games are read, so nothing moves when they come. The colour chosen is kept
  from person to person; one who has no games of it is shown with the other.
- **`Positions` / `Games` / `Findings`** switch. It and the colour stay in sight
  while the rest scrolls.
- No game yet: `Get games` (with an account), `Add PGN` and `Add master
  games…`.

Lists:

- **Positions** — up to 100 rows; header `Position`, `Games`, `Score`, and
  `Eval` once a pass has run; the headers sort (Games most first, Score worst
  then best, Eval worst first). A row shows the moves over `+4 =2 −3`.
- **Games** — a row per game naming the opponent by surname (the whole name on
  hover), with ECO and event.
- **Findings** — `Analyze with engine` (`Stop · done / total` while running),
  `Analysis settings` fold, progress words, `Dismissed (n)` / `Back to findings`,
  then the finding rows: the kind in full (`Strong reply absent from these
  games` or `Unfavourable position`, wrapping in a narrow column) with the
  score at its end, the moves to the position and `n games · <engine line>`,
  each on up to two lines; the whole engine line on hover.

Tabs:

- **Player openings** — `<name> as White · n games`, then `Add line to prep
  study` (off until the board is past the start), a move table (`Move`, `Games`,
  `White / Draw / Black` bar) for the board position, then the games reaching
  it, newest first, as everywhere their games are listed. A move the book in
  use plays has the tick of the other tables, and the book's moves these games
  never had follow the rest. A common reply of theirs that is a gap (see
  below) says `gap` instead. Off their games: `None of
  these games reached the position on the board.` with `Go to the first move`.
- **My book** — the ways this person goes into the book in use, for the colour
  looked at. `Train these lines`, the book's chip, `136 games as White · 1 gap`,
  then up to eight rows the book answers and eight gaps, most likely first
  (`Line`, `Likely`, `Your book`): the moves up to the one of theirs to be
  answered, over `20 games · +19 =0 −1 · <chapter>` (from their side; with the
  repertoire's name when several play that colour); how often they go there
  when the moves of the line are played against them; and
  `move 20`, how far its longest line there goes, or `gap` when it has no
  answer to a common reply there or further on, which the tooltip names.
  Resting on a row shows the position, a click puts it on the board in their
  newest game that had it, and `gap` opens the book at the position the answer
  is missing from. The row's `⋯`: `Open in Repertoires`, `Add line to prep
  study`. Under the rows the other colour is one button (`As Black: 5 lines, 2
  gaps`).
  With fewer than ten games every reply counts, and `Get games` (or `Add
  master games…`) is beside the count. Otherwise one line says what is missing
  with the one thing that helps: `No games as White, 31 as Black.` (`As Black`),
  `Your book has no Black repertoire.` (`Choose book`), `None of them go into
  your Black book.`, `No games match. Loosen the filters.`

## Actions

On the list, File has its add button, `Paste players`, `Update US Chess ratings`
and `Refresh`, and in a group there is a `Group` menu: `Edit group`, `Copy prep
sheet`, `Export prep sheet`, `Unlink prep study` and `Remove group`. With a
person open File has `Get games` (where they have an account), `Add PGN`, `Add
master games` and `Save a copy`, and the Player menu `Analyze with engine`,
`Train these lines`, `New prep study` / `Open prep study` and `Add line to prep
study`.

**Add or edit a player** — `Add player` / `Edit player` → dialog with `Name`,
`Chess.com`, `Lichess` and, on one line, `US Chess ID`, `FIDE ID`, `Rating`, and
linked PGN files as removable chips where there are some → `Add` / `Save`.

- **Search** — as a name is typed, the people US Chess and FIDE have for it are
  listed under the box, over the rest of the dialog: `Hikaru Nakamura GM 2846` over
  `US Chess 12641216 · FIDE 2016192 · NY`. A click, or the arrows and Enter, fills
  the name, both IDs and the rating (regular US Chess, else standard FIDE) and
  leaves the accounts alone; Enter with no row walked to saves the name as
  typed. A US Chess ID of eight digits or a FIDE ID typed there finds its owner.
  `Nobody found at US Chess or FIDE.` and `US Chess could not be reached.` are one
  line in the list's place.
- **Usernames** — one is only typed. A comma or a space after it makes it a
  removable chip and the box takes another; Backspace takes the last one back. A
  profile's address counts as its username.
- Refusals: `Enter a name.`, `Use digits only.`, `Use 10 digits at most.` (FIDE ID
  and rating), `Not a Lichess username.`

Nothing saves per keystroke, and what the dialog does not show (notes, names used
in PGN files) stays as it was. Changing the open player's names, accounts, FIDE ID
or files reads their games again at once. Somebody added on `All players` is
opened, and where they have an account their games are fetched at once, as far
back as `Get games` starts with; `Cancel` stops it.

**Paste players** — `Table with headings (Name, Rating, Chess.com, Lichess) or
opponents JSON` → `Preview players` → `Add players`
(`Add to group` inside a group). Tables: tab, pipe or comma delimited with a
`Name`/`Player` column; also `USCF ID`/`US Chess ID`, `Chess.com`, `Lichess`,
`Rating`, `Notes`, `FIDE ID`. JSON: a list, or `people` / `opponents` / `players`.
Rows match an existing person by US Chess ID, then account, then exact name or
alias, and fill only empty fields; aliases, PGN files and game sets are unioned.
A cell in quotes may hold the delimiter, a doubled quote or a line break; a
profile address counts as its username, and a rating such as `1850P7` or
`1850/7` as 1850. Refusals: `Include column headings, such as Name, Rating,
Chess.com and Lichess.`, `Include a Name column.`, `Every player needs a name.`,
`Line 3 has more cells than there are headings. Put a name with a comma in it in
quotes.`, `A quote on line 3 is never closed.`, `Entry 3 is not a player.`

**Groups** — `New group` / `Edit group` → `Group name`, `Event date (YYYY-MM-DD,
optional)`, `Rounds` (default 5) → `Save group`. `Add player` in a group picks
from the directory, or takes a name nobody has as `New player “Bea Lu”`, which
opens the dialog above and adds them to the group. `Remove group` moves the
group file to `opponents/.removed/`; players, games and studies stay.

**Update US Chess ratings** — for the visible people with a US Chess ID, one
request at a time (700 ms apart, 20 s timeout) to
`ratings-api.uschess.org/api/v1/members/<id>`; status
`Looking up Jane Doe · 3 / 18`, `Stop`, then `7 ratings updated · 2 unavailable`.

**Prep study** — `New prep study` creates `Documents/studies/Prep – <name>.pgn`
with `As White` and `As Black` chapters (each its own orientation), links it as
`prep_file`, and opens it in Study; `Open prep study` opens the link. A linked
file that is gone is made again; a file already under that name that nobody
links is adopted; an unreadable one is reported, never replaced.
`Link study` picks a PGN and adds it to `studies`; a chip opens it (at its
chapter when the link names one).

**Add line to prep study** — Player openings button or Player menu → the moves to
the one on the board, with their notes, arrows and circles, become a new
chapter `As <our side>, 9. b4` in the prep study, turned to our side; the study
opens there at that move. From one of their games only the line to the move is
taken, with what goes on from it when it is a side line; a board that holds no
game is taken whole.

**Group study** — `Prep study` / `Train` in a group → created once as
`Prep – <group>.pgn` from members' non-empty prep chapters
(`Jane Doe · As White`, keeping orientation; a `Preparation` chapter when none),
linked as the group's `study`. Members whose prep study is missing or unreadable
are left out and named. Train opens it in Study's Train pane on Whole study,
each chapter from its own side.

**Prep sheet** — `Copy prep sheet` / `Export prep sheet` (native Save dialog,
`<group>.md`) → Markdown: group name, event line, a `Player | Rating | US Chess |
Accounts | Prepared` table, then per person the notes and each prep chapter's
movetext (`(no moves yet)`; a missing study is noted, not fatal).

**Delete saved games…** — confirm `Delete <name>'s saved games?` → their
downloads move to the recovery folder and their engine reports are deleted.
Linked PGN files stay, as does a download another reader shares (one of the
user's own accounts, or an account another person holds or links as a PGN
file); the confirm names
each one kept. `Remove player` offers `Remove and delete games` /
`Remove, keep games`, and removes them from every group.

**Their games** — opening a person reads each account's download and their
linked PGN files; none are read while the list is up. Games are deduplicated; the player's colour
comes from their name, an alias or a handle: `Oskar Lindqvist` and `Lindqvist,
Oskar` are one name, without regard to case or accents. In a file of five games
or more, a name that only could be theirs (`Lindqvist,O`) is, when four games in
five name them so; and a file that never names them, but is all one player's
games, is theirs under that name. Other games are excluded and counted; when
none are theirs, the column says that the games read do not name them and where
the name they use goes. Where a game carries FIDE IDs and the person's is known, from their
record or from the master games chosen for them, the ID decides: the side with
it is theirs, and a side of their name with another ID is not. A game giving
both sides to them goes to the one spelled most like their name.

**Get games** — `Get <name>'s games` dialog: `Last games` (`Games per account`,
1–10000, default 500) or `Recent months` (1–120), and time controls (Bullet …
Correspondence; default all but bullet) → `New games are added to the ones
already saved.` The choice is stored on the person (`download`). Per-site
failures (`Lichess: username not found`, `download limit reached; try again
later`, otherwise `could not download; showing saved games`) show under `Some
games could not be updated. Showing saved games.` A Chess.com month that
cannot be read, or a Lichess export that keeps breaking off, does not cost the
rest: the games that came down are saved and the line names what was not
(`Chess.com: could not read 2026-08; the other games were saved.`). It does not
change when the games last came down; the next download reads the gap again.

**Add master games** — from the `⋯`, the empty state or File: the
player's games out of the [master games database](databases.md), with no
network. `Add <name>’s master games` lists every person there who could be
them, found by their name, their `Names used in PGN files` and their FIDE ID,
the certain ones first: `Carlsen, M / Carlsen, Magnus · 2310 games · 1999–2026 ·
up to 2882 · FIDE 1503014`. `Carlsen,M` and `Carlsen, Magnus` are one person
when one FIDE ID joins them; the same name under two IDs is two rows, and with
the player's own FIDE ID known, games under any other ID are left out. One
certain match, or the only one, starts ticked; otherwise nothing is, since
people share names. `Add 2310 games` (the filled button counts what is ticked)
writes them to a PGN file of the player's own, `<name>.pgn` or the next free
`<name> (2).pgn`: a file no player's record names, such as one kept when its
player was removed, is left as it is. The games are read like any linked PGN
file; the ticked names and IDs say which side is the player's in it and in no
other file, so `Names used in PGN files` stays what the user typed. Run again, it starts from the names chosen last time and brings the same file
up to date: games already there stay as they are, notes included, new ones go
before them, newest first, and those of a name no longer ticked go. Names are
matched without regard to case, accents, apostrophes or `ü`/`ue` spellings, and
a FIDE ID of 0 counts as none. `There are no master games
on this computer. Download TWIC or import a PGN in Databases.` with `Open
Databases`; `No master games by <names>. …` when none match.

**Filters** — `Dates` (`All dates`, last 30/90/180/365 days), `Time controls`
(none chosen = all; `Other` for an unreadable time control), `Minimum games`
(default 1), `From move` (default 1; move N lists both sides' positions at
move N and later). They narrow Positions, Games, Findings and
both tabs.

**Analyze with engine** — Findings button or Player menu → a finite, cancellable
Stockfish pass over the most played positions: `Depth` (8–30, default 14),
`Positions to check` (1–1000, default 100). A finding is a position at or below
−50 cp for the player, or a strong reply (≤ +30 cp) their games never met, by
any order of moves, ranked by games × badness. A position that only goes on
from a bad one listed already is left out until it is a quarter of a pawn
worse. `Include practical chances` (needs the opponent
model, the one Settings ▸ Repertoire chooses) adds
`Player rating` (default 1800) and `Positions to probe` (default 10): up to
three engine moves within 50 cp of best, each against the model's five likely
replies. A report with practical chances is one model's: choosing the other
starts a new one. It is an engine job like a search or an audit: the top bar
names it (`Player check · running`), the board engine goes on beside it on the
cores it leaves, and while another job runs the button says which one to stop
first. Changing source, colour, filters or settings stops the run; a stopped
run keeps its partial report. Findings can be dismissed and restored.

**The ways into the book** — follow the filtered games of one colour through
every chapter of the book in use for the other, by position, so any order of
moves counts. Model games are no part of it. The user's moves are the book's;
one with fewer than a fifth of the lines of its repertoire's main move there is
an aside and not followed. Where the book has no move, one that comes back to a
line of it is an answer, as in `Replies` ([Repertoires](repertoires.md)).

- **Common** — a reply played more than once and in at least one game of twenty
  there; with fewer than ten games of the colour, any reply.
- **Likely** — how often they go there when the user plays the moves of that
  line: the product of the shares of the replies along it, at least 2%. A reply
  played once says nothing, unless there are fewer than ten games. The
  likeliest way is split into its common replies while their games mostly agree
  on them, until the book would answer more than eight; the eight likeliest
  gaps come on top. A way is written in the order of moves most of the games
  had, and opens in the newest of those.
- **Several moves of the user's** in one position (1...e5 in one repertoire,
  1...g6 in another) are each followed, so lines of different ones add up to
  more than 100%. One met in fewer than ten games, and not half as often as
  another, says too little: it gets no row, no gap and no line to train, and
  does not keep the others from being followed.
- **Gap** — a common reply without an answer, also where a line of the book
  ends before it or on it. `n gaps` counts each once, listed or not,
  however many ways lead to it. `Player openings` marks the same ones, in place of the tick.
- **A chapter that starts from a set-up position** is come to by the user's
  moves most of the games that came to it had, and by replies played more than
  once. A move on the way there is no gap; a common one that goes elsewhere in
  19 games of 20 is, unless the book answers it, and so is a common first move
  when no way leads there.

It is worked out from the stored games and the book alone as soon as the tab is
up; no engine runs.

**Train these lines** — My book tab or Player menu → a sitting over the opening book
with the lines through those ways ticked, twenty at most, only those of the
colour the user will have: every way gets one, the rest go by how likely each
way is, and inside one by how often they played each reply. A line that ends
on a move of theirs is trained although that is a gap; of a reply the book does
not have, one line that goes as far as the position before it, when none of the
others does. It is an ordinary sitting ([Training](training.md)): the grades
and the schedule are the lines' own. A sitting not over yet comes back up
instead. When the book has only model games or paused lines there, it says so.

## Data

- `Documents/opponents/people.json` (`chess-auto-prep/people@1`): per person
  `id`, `name`, `aliases`, `chesscom`, `lichess`, `uscf_id`, `fide_id`, `rating`,
  `notes`, `prep_file`, `studies` (path + optional chapter), `pgn_files`,
  `game_sets`, `download`, `dismissed_findings`, timestamps, and the MCP
  tooling's `lookup` block. `Documents/opponents/tournaments/<id>.json`
  (`chess-auto-prep/tournament@1`): `name`, `date`, `rounds`, `study`,
  `entries` (`person`, `prepared`). Unknown fields — e.g. MCP pairing data —
  survive every edit. Writes go through `PendingWrites` under a folder lock,
  re-reading first; a row changed elsewhere is refused
  (`This player changed in another window. Reload before editing.`). A row
  that cannot be read (no ID, a second row of one ID, a name that is not text)
  is skipped with one warning (`1 player in people.json could not be read. It
  is kept in the file as it is.`) and a log line, and every save writes it back
  where it was; a `people.json` that cannot be read at all shows no players and
  refuses saves. One unreadable group file is reported and skipped. A field of
  the wrong type in a readable row or group (a `date` that is a number, a
  `studies` that is not a list, a `chapter` that is not text) reads as absent,
  is named in the log, and stays in the file: edits write only what they change.
- `lookup` (`status`, `confirmed`, `candidates` with `evidence`, `next_steps`)
  is written by the chess-prep MCP tools; the row shows the candidates and
  `Use account` adds one to the person and marks it `confirmed_by: user`.
  See [OPPONENT_PREP.md](../OPPONENT_PREP.md) for the MCP side.
- Who a name is: `ratings-api.uschess.org/api/v1/members` (`Fuzzy`, the ten highest
  rated) and `lichess.org/api/fide/player`, asked together 400 ms after the last
  letter, from three letters or six digits, each for 15 s at most. They are sent
  what is typed in `Name` and nothing about the user. Rows with one FIDE ID are one
  person, under FIDE's name, which is the one game files write. One that fails or
  is slow does not hide the other. Nothing is kept but what is picked.
- Downloads: `Documents/games_library/<site>_<user>.pgn` — the same cache My
  games uses. Older archive copies: `games_library/player_archives/`.
- Master games: `Documents/pgn_collections/master games/<name>.pgn`, written
  through the guarded document store and linked in `pgn_files`. The person's
  `master_games` field remembers `file` and the chosen `players` (`name`,
  `fide_id`). It is saved before the file is written, so a try that stops half
  way is taken up again in the same file.
- Engine reports: `<support>/player-reports/<sha256>.json`, disposable, keyed by
  source fingerprint, colour, filters and engine settings.
- Prep and group studies are ordinary Study files under `Documents/studies/`;
  Study, Repertoires and the PGN Viewer read them.
