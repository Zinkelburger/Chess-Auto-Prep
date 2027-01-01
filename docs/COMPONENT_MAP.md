# Component map

Where things live in the code and how the pieces connect. Production code is
under `lib/`, tests under `test/`; `lib/main.dart` is the entry point for local
and release builds. Use [the architecture contracts](ARCHITECTURE.md),
[mode specifications](features/README.md) and
[the tooling map](agents/tooling.md) for detail.

## Entry points and ownership

- [`main.dart`](../lib/main.dart) configures native directories, logging,
  bundled licenses, the optional agent driver and packaged-app self-tests.
- [`app/app_binding.dart`](../lib/app/app_binding.dart) hands keys over after the
  clicks made before them, which the desktop engines do not while a frame is slow.
- [`app/app.dart`](../lib/app/app.dart) owns the Flutter app lifetime.
  [`app/environment.dart`](../lib/app/environment.dart) wires filesystem,
  engine and network boundaries; the native engine launches (Stockfish,
  Hivemind, the Maia and DSC opponent models) are in [`app/native_engines.dart`](../lib/app/native_engines.dart)
  and the desktop's browser, file manager, full screen and updates in
  [`app/native_desktop.dart`](../lib/app/native_desktop.dart). App
  composition passes concrete owners.
- [`app/workspace_requests.dart`](../lib/app/workspace_requests.dart) coordinates
  opens, mode changes and dirty-draft decisions; its `analysis`
  ([`app/analysis_requests.dart`](../lib/app/analysis_requests.dart)) puts up
  analysis boards, its `imports`
  ([`app/import_requests.dart`](../lib/app/import_requests.dart)) makes
  repertoires of files and the clipboard, and its `studies`
  ([`app/study_requests.dart`](../lib/app/study_requests.dart)) adds chapters
  to a study.
  [`app/document_tabs.dart`](../lib/app/document_tabs.dart) keeps a tab with
  its document through renames, moves and deletes; its parts close them
  ([`app/tab_closing.dart`](../lib/app/tab_closing.dart)) and hold what is not
  saved ([`app/tab_drafts.dart`](../lib/app/tab_drafts.dart)). [`app/mode.dart`](../lib/app/mode.dart)
  defines every top-level mode.
- [`workspace/document/document_session.dart`](../lib/workspace/document/document_session.dart)
  owns the active parsed document, edits and save state; its
  `DocumentCursor` (`session.cursor`, `document_cursor.dart`) owns where the
  reader is and a comment's line on the board. The shared
  board, move tree, engine and explorer are reused across mode panels.
- [`storage/`](../lib/storage/) owns file/SQLite I/O, settings, revisions,
  backups, recovery and accepted durable writes. UI and pure algorithms do
  not write files directly.

## Directory reference

| Directory | Responsibility |
|---|---|
| [`chess/`](../lib/chess/) | Pure chess/PGN, generation, training, puzzles and tournament algorithms |
| [`diagnostics/`](../lib/diagnostics/) | Logging facade without Flutter dependencies |
| [`engines/`](../lib/engines/) | Engine installation, supervised processes, UCI and finite engine jobs |
| [`net/`](../lib/net/) | Service clients, downloads and login callbacks |
| [`ui/`](../lib/ui/) | Shared controls, theme, shortcuts, notation and selection |
| [`workspace/`](../lib/workspace/) | Shared workspace view and panes, over `document/`, `board/`, `reading/`, `analysis/`, `review/`, `explorer/`, `book/` and `search/` |
| [`features/`](../lib/features/) | Mode-specific owners and panels; no cross-feature imports |
| [`app/`](../lib/app/) | Composition, cross-mode commands, lifecycle, desktop close and updates |
| [`debug/`](../lib/debug/) | Opt-in headless control and packaged-app checks |

## Modes and shared workflows

All mode names are defined in `app/mode.dart`: Repertoires,
PGN Viewer, Study, My games, Players, Databases,
Engine tournament and Bughouse. The optional Bughouse mode is offered when its
engine assets are present. `ModeShape` says what a mode fills the window with: a
list beside the board, a page, or (Players) a page whose things each open on the
board. `WorkspaceRequests` holds what is open from such a page:
`openFromPage(mode, id)` and `showPage(mode)` move between the two, `switchTo`
comes back to the level it was left on, and Back and Forward keep the id.

- Library and chapter outline share guarded PGN storage; edits, moves, deletes,
  restore and accepted training outcomes use the existing recovery owners.
- Repertoires has two views over one list, one set of documents and one switch
  at the card's foot (`app/repertoire_views.dart`): `RepertoiresView` on Read
  and Edit, `TrainingView` on Train. `WorkspaceRequests.training` says which is
  up and `TrainDoors` turns the card; `Mode.kept` maps the settings' `trainer`
  and `books` names to it. `BooksPanel` takes the list's place while
  `WorkspaceRequests.editingBooks`, which every book chip's pencil asks for.
- Train in Repertoires and in Study share one owner (`Trainer`) and one home
  (`TrainingHome`). `TrainingSelection` follows the chapter on the board and
  keeps the scope, picks and pauses; `TrainingOptions` persists the repertoire,
  review choice and pauses. `TrainingQueues` is what of the scope is due, new,
  paused or next, worked out from both. `DueToday` counts what is due for the
  list and the Repertoire menu, reading only the files with a line due today or tomorrow.
  The lesson puts its position, verdict, arrows and slide on the board through
  one `BoardClaim` (`Trainer.board`, then `Trainer.recap` once it is over);
  `BoardBadge` in `workspace/board/` is the mark on a square's corner.
  Analysis/Explorer help opens a scratch study detour at the lesson position;
  Resume restores the retained lesson. A mode, card, tab or file detour suspends the current
  lesson and its timers; Resume reclaims the board in the visible Train pane.
  `Stop for now` ends it. Accepted ratings finish saving while paused; the lesson
  follows every change to its files. Training records remain under Documents.
- The analysis board (`chess/pgn/analysis_board.dart`, `DocumentSession.showAnalysisBoard`)
  takes the clipboard and the board editor through `app/board_doors.dart`.
  Ctrl+V reads by content: a FEN (quoted, a `[FEN "…"]` tag, or cut short and
  filled in as `w - - 0 1`), a PGN or bare moves becomes an analysis board,
  except a PGN in Repertoires with a chapter up, which becomes a
  repertoire; Board ▸ `Paste FEN` takes a FEN only. A FEN faces the side to move. A
  blank board (nothing played or edited) is reused rather than opening another
  tab. The puzzles of My games and the modes without a board send it to
  Repertoires; Bughouse names its own paste. `Edit position`
  opens the shared `workspace/board/board_editor.dart` on the board's
  position and returns an analysis board the same way up. While the Analysis
  tab is up, both fill that tab's scratch game instead.
- `Read | Edit`, with `Train` in Repertoires (`workspace/reading/edit_switch.dart`,
  at the start of `NavRow`), is on the card of Repertoires, the viewer and Study, bound to the
  shell's editing notifier, which keeps a side per mode
  (`ModeView.startsEditing`: Repertoires and Study). `ReadEdit`
  (`app/read_edit.dart`), one in each of those modes, answers their
  `ModeView.handEdits` (held on Read) and keeps the held edits first when
  turned to Edit; the shell gives the rule of the mode up to
  `DocumentSession.handEdits`, and what has the board in the document's place
  (a `BoardClaim`, the Analysis tab) to `DocumentSession.boardHold`, under which
  the document takes no edit by hand in any mode. Training reads `DocumentSession.savedChapter`, without them.
- The viewer and Study share `_ReadingView` (`app/document_views.dart`). `DocumentSession.apply(writes:
  true)` is for Study's own commands, written even while edits are held. Both
  views supply Solitaire, My books, the book deviation line, `Analyze game` /
  `Analyze all`, Play through and `Add line to study`,
  and open tools under the moves (`opensBeside`).
- `PgnViewer` owns the open file, its search, sort and followed player.
  `PgnViewer.recent` (`RecentPgns`) owns the files opened before with their
  store, queue and retry; `ViewerReading` reads the viewer and keeps the place in
  each file. Analysis tabs preserve their source draft. Export uses the exclusive PGN exporter. It opens
  on the moves alone (`viewerTabs`), has its own Explorer starting on `This
  file` (`Explorer.independent(starting:)`), and supplies the Filter tab
  (`ViewerFilterPane`) and the followed player's colour choice
  (`PlayerSideChoice`) through `ModeView`.
- `GameReview` (`workspace/review/game_review.dart`) reviews the game on the board
  (`start`) or every game of the file without a review in turn (`startAll`);
  marks come from `moveReviewMark` in `chess/pgn/game_review.dart`, Lichess's
  winning-chance drop and mate rules.
- Solitaire (viewer and Study) uses `engines/solitaire_evaluator.dart` for depth-14,
  five-line comparisons, with a 50-centipawn tolerance and better-move badges.
  `chess/pgn/solitaire_record.dart` builds a spoiler-free progress tree and
  full annotated review; `MoveTreeView.preview` reads these without document
  edits. The final PGN can be copied or added to a study. See
  [the viewer spec](features/pgn-viewer.md#actions).
- Study uses the same document session for chapters, tags, starts, cleanup,
  quiz markers, import/export and retained retry commands. `studyTabs` and
  `Train` over the chapters expose the shared trainer without leaving Study; Train opens
  under the moves. The chapter
  list has search, drag ordering and move-to-position; the import preview joins
  PGN files, pasted PGN and Lichess URLs with new/current-study destinations.
  `TrainingSide` separates practice choices from board orientation, with chapter
  or whole-study scope. Deleted-study restoration retains uncertain moves for
  exact retry. `StudySender` (`features/study/study_sender.dart`) sends the
  open study to Lichess through `net/lichess_study_writes.dart`, formatting
  each chapter with `chess/pgn/study_lichess.dart` and recording the returned
  chapter links (`ChapterURL`) through the session, or through `Studies` on
  disk once the study is no longer open. See
  [Study](features/study.md).
- My games is one view (`app/my_games_view.dart`) over the games, the openings
  and the puzzles made of the mistakes. `MyGamesRequests`
  (`WorkspaceRequests.myGames`) holds which part is up: leaving the puzzles
  takes their set off the board for the game last open, coming back goes on
  with the sitting, and `openGame` leads from a puzzle to its game with Back to
  return by. `PuzzleInView` puts the puzzle down away from its controls and
  keeps the set's answers hidden while none is up; `Mode.kept` maps the
  settings' `tactics` name to the puzzles.
- It mines downloaded games into `tactics_sets/Default.pgn`, trains puzzles
  on the shared board and can inspect the source game. Text search and filters
  define both the visible puzzle list and Play's counted queue.
  `PuzzleTrainer.continueSession` restores a parked run as it was left, and
  `startGame` plays one game's puzzles with the run under way set aside. A puzzle's
  right moves are found once by a supervised finite engine job and kept in it;
  unavailable checks do not invent grades.
- It reads saved games against the book in use, which is every
  repertoire (`Book.everything`) until a book is chosen. Its
  initial Game tab has Book and Game review beside it.
- Players owns identities, groups, downloads, findings, prepared flags and
  linked prep studies. `PlayerBook` is what the open person plays into the book
  in use: it asks `BookMoves` for the book, `likelyLines` for the ways into it
  and `linesToTrain` for the lines, which `TrainDoors.trainChosen` hands to
  `Trainer.startChosen`. `PlayerReads` keeps the last few people's games and
  reads the next one's ahead, two people at once at most. `PersonNotes` writes
  notes as they are typed, on the row as it is then; a `PlayerCorpus` names who
  is in the files that do not name the player (`strangers`). Failed analysis offers Try again and diagnostic Details;
  an unsuccessful refresh retains the previous corpus and its source revisions.
  `PlayerPosition.addGame` owns result counting for both the corpus and filtered
  statistics; its game and move collections are read-only to consumers. Filtering
  chooses the included games once per statistics calculation before aggregating
  their positions. Cross-mode wiring lives in `app/`, not panel imports.
- Databases searches/imports/downloads master games and reports storage usage.
  `DatabaseLibrary` owns the search (a position and rules), `PositionBoard`
  the board that sets the position and steps through a game found; the table
  is the explorer's (`explorerRows`, `workspace/explorer/explorer_rows.dart`).
  Its rules are the PGN Viewer's (`chess/game_filter.dart`, shown by
  `workspace/explorer/filter_rules.dart`); `storage/master_search.dart` turns
  them into a query, `storage/master_shapes.dart` keeps the per-game
  material and castling index they read, and `storage/master_lines.dart` the
  packed moves (`chess/packed_line.dart`) a position is searched in, both
  written by `storage/master_index.dart`. The explorer's TWIC source uses the
  same search past its table (`workspace/explorer/whole_games.dart`). Cleanup is limited to explicitly
  selected derived data.
- Generation owns search trees and draft publication; Replies/gaps and Audit
  use the current workspace and chapter revision. A practical search from the
  board (`workspace/search/board_search.dart`) builds the board's side's tree,
  with the chapter's own moves as pins (`chapterPins`), and, when asked, the
  other side's beside it; `BoardSearch.nodeAtBoard(side:)` reads either, and
  `workspace/search/search_table.dart` turns them into the Expectimax table's
  value and Engine columns beside ChessDB's (`ChessDbScores`, `workspace/search/chessdb_scores.dart`), each row with the traps below it
  (`chess/generation/trap_scent.dart`, kept by subtree); over the table
  `workspace/search/search_line.dart` writes the search's line from the board
  (`expectedLine` in `chess/generation/search_node.dart`) on the row the
  engine pane uses (`workspace/board/move_line_row.dart`). On a draft chapter
  `app/draft_lines.dart` offers its lines to the chapter it was made for
  (`chapterDraftedFor`, `Library.moveLines`). A run stays where it
  was started while the board moves. Saved-tree loading shares one start
  generation: navigation, a newer accepted start/resume, or any stop command
  invalidates earlier pending starts, including an away-and-back navigation.
  Exact-root results take precedence while preserving newest-first order. Engine depths and continuation lines share the same source/depth scope.
  Turning a finished run into a draft chapter, and retrying that draft's save,
  is `workspace/search/search_drafts.dart`'s.
- `workspace/explorer/index_build.dart` owns each opening-index build. Incremental work
  and isolate messages use the same guarded completion: success, failure and
  cancellation close the timer, receive port and worker. Progress-consumer failures
  reach the result future, and late worker handles are stopped after completion.
- `workspace/explorer/main_lines_read.dart` reads the main lines (`chess/pgn/main_line.dart`)
  of a file too large to hold every game's tree of, for `IndexBuild` and `FileFilter`;
  both asking at once share one reading. `chess/pgn/game_listing.dart` is what the
  viewer's list says about a file's games.
- `workspace/book/book_moves.dart` (`BookMoves`, one per workspace at
  `RepertoireTree.moves`) says what the player's book plays at a position, for
  any table of statistics. `watch()` while the table is up; `at(fen, side)` for
  the board, with the `repertoire` on screen where there is one, whose chapters
  then go by their own names; `leadingTo(after)` is a row's mark, and
  `beside(afters)` the moves the table has no row for. `BookMark`
  (`book_mark.dart`) draws the tick and its hover, and `ExplorerMoveRow(book:)`
  has room for it. `side` is whose book the board on screen asks for, and
  `walked()` the same chapters as `walkGaps` (`gap_walk.dart`) takes them: a
  walk by position from one place, whose `GapWalk` says of any position after it
  what is covered and which gaps are ahead. `linesFor(side)` is the chapters
  without their model games. `WalkedBook.comingBack` is the one rule for a
  position no line answers but a move of ours takes back into the book.
- `workspace/book/gap_round.dart` (`GapRound`, `Workspace.round`) takes the board
  through the gaps `GapHunt` found, `start(open)`, `next()` and `end()`;
  `gap_strip.dart` (`GapStrip`) is the line under the moves that drives it, put
  there through `WorkspaceHooks.underMoves`. `features/library/make_chapters.dart`
  asks which moves get a chapter, and `Library.createChapters` makes them.
- `workspace/board/move_hover.dart` (`MoveHover`) is what resting on a move
  does in every pane: it writes the move to a `PointedMove`
  (`session.cursor.pointed`, or a board's own), which that board draws, or
  floats the board through `LinePreviewOverlay`. A pane gives it the anchor,
  the position the line starts from and the line, and calls `leave()` when its
  rows go.
- `workspace/reading/move_tree_view.dart` draws a game or chapter as rows and notes:
  `move_blocks.dart` lays them out as values, `move_list.dart` builds the ones near
  the screen, brings a move into view and holds the page as lines fold.
  `line_folds.dart` (`session.cursor.folds`) owns which side lines are folded;
  `line_frame.dart` draws the rule that folds one, and `move_mark.dart` marks where
  each move is written, for the page to be held by it.
- `workspace/board/board_room.dart` is the board's size: pure functions from the
  room and the engine's lines, used by `BoardAndCard` for the column and `board_column.dart` for the board in
  it. `ui/workspace_sizes.dart` holds the numbers, `ui/tab_fit.dart` how wide the
  tabs of a full strip are, `ui/list_fold.dart` the `«` a list column's top line
  ends in and the rail in place of a hidden one, `ui/shown_scrollbars.dart` the scrollbar kept in sight.
- Repertoires starts with one pane on Read and Edit: Moves, and Expectimax a tab
  beside it (`ActionLayout.startBuilding`; `restore` reads the two panes it
  started as before as these tabs). Library and
  chapter navigation share one column with Repertoires/Chapters tabs
  (`NavigationPages`) at every width. Both pages retain their
  search and selection while switching or resizing, and what is due ends the
  line of their tabs, or the column where that has no room
  (`ModeView.pagedList`). Hiding the column
  hides both pages; Traps selects the list page. Full names remain available
  in tooltips, and outline rows grow with larger text.
  The gap between two panes is a divider: dragged, it sets
  `ActionPaneSplit.share`, which the mode's layout remembers. Rendering clamps
  allocations to the selected tools' widths, including nested splits, without
  overwriting saved proportions. Moves reserves 280px before text scaling when
  space permits; insufficient space divides proportionally. Panes side by side
  without their tabs' least widths stand one above the other; a tab in a pane
  still narrower than its least scrolls sideways, with its scrollbar in sight.
  The least is 180px for Moves and 240px for the rest; in Expectimax's
  Settings a value too wide for its line goes under its name. Repertoires and
  the viewer open a tab picked from `+` under a lone pane with a single tab or a
  lesson (`ActionLayout.opensBeside`), and as one more tab where it has several; the lesson (`LessonView`) fits half
  the card, its moves taking the height left and scrolling to the latest
  move. As on Lichess, a book button
  leading the nav row shows the main Explorer under the moves
  (`ActionLayout.turnBook`, shut until pressed; the moves come up with it). Requests for a tab
  (`ActionLayout.reveal`) bring it up in the pane that already has it. The
  Explorer's narrowing folds under a button always labelled Filters
  (`ui/fold_button.dart`); where the databases do not fit side by side they
  become one typeable box (`ChoiceField`).
- Engine tournaments use the shared supervisor, retryable checkpoints, saved
  history, ratings/crosstables and viewer handoff. Bughouse keeps its own one- or
  two-board screen with + and − on every hand and live Hivemind lines.
- Text fields leave the typing area blank until the user enters a value.
  `SearchField` keeps its magnifier, clear action, accessible name and hover
  help; `ChoiceField` uses persistent labels. New-name dialogs start empty,
  while rename/edit dialogs retain saved values.
- Dialogs come from `ui/`: `FormDialog` (title, fields, held problem line,
  progress line, Cancel and one filled button, Enter and Escape) under
  `showNameDialog` and the feature forms; `confirmAction` for a yes/no;
  `showOptionsDialog` for a few answers (a side, a promotion piece);
  `showChoiceDialog` for a searchable list. `ui/theme.dart` gives them their
  graphite panel and the `dialogNarrow` / `dialogMedium` / `dialogWide`
  widths, and `DialogContent` (`ui/dialog_content.dart`) grows them with the
  text; `textScaleOf` (`ui/text_scale.dart`) is how far that is. A dialog or field that does one slow thing at a time mixes in
  `Attempting` (`ui/attempting.dart`): `busy`, the `problem` sentence, and
  `attempt()`, which refuses while busy and logs what threw; its `busy` and
  `problem` feed `FormDialog` directly. `DialogFocus` (`ui/dialog_focus.dart`),
  on the app's navigator, gives the focus back to the open dialog when
  something under it takes it, so Escape and every other key stay its own.
  `AppMenu` (`ui/app_menu.dart`) is the one button-and-menu: open, it has the
  focus and keeps every key, and Escape closes it alone.
- `AccessibleBoard` adds named squares, side-to-move/check announcements,
  orientation-aware arrow navigation, Enter/Space selection and keyboard promotion
  to the shared pointer board. Modified history shortcuts still pass through.
  Submitted notation errors use a stable feedback row below the board controls.
- `PlaceMemory` keeps the mode, the file on the board and the person
  open in Players in Settings (`lastPlace`) as they change; `WorkspaceRequests.resume`
  opens there at launch, and `PlayerModes` reads the person's games once they
  are on screen. A mode with a page and a board keeps the page under its name
  and the board under `Mode.boardName` (`playerAnalysis` for Players).
- `LayoutMemory` stores deliberate tool/split/board-width choices in Settings,
  per mode and, for document views, per file. Auxiliary modes keep their layout
  while browsing source games. Writes participate in exit settling. View
  holds Reset layout, Traps and Full screen; a pane's `+` and its tabs'
  menus hold the tabs and the splits; board width and pane sizes are dragged; tab context menus
  also open with Shift+F10. Mode navigation is grouped, with a search box at
  the head of its menu. The top bar's menus (`TopMenu`, `ui/app_action.dart`) are named
  by each `ModeView.menus` and filled when one opens. The reading surface names its Tools menu.
- Engine jobs publish a named kind through `EngineJobs`; the top bar's running
  task button returns to the owning tool without starting a second job. Discard
  of held edits confirms the named document and refuses stale dialog callbacks.
- Settings includes accounts, engine/training controls, diagnostics, shortcuts,
  licenses and verified update downloads/install-on-close.
  The engine pane (`workspace/analysis/engine_pane.dart`) is the switch, one status
  line and 28px rows of score gutter plus moves; the status
  (`workspace/analysis/engine_status.dart`) says depth, speed and nodes from UCI
  `info` (`EngineLine.nodes`/`nps`), then the engine's `id name`, and leaves
  out the depth a found mate runs out to. Its gear swaps the lines in place
  for typeable Lines shown, CPU cores and Memory steppers
  (`workspace/analysis/engine_settings.dart`, wording shared with Settings ▸ Engine
  through `EngineSettingCopy`); both write the same settings, which the
  workspace wiring applies to the running engine. CPU cores is automatic
  until chosen (`Settings.autoCores`, resolved by `Settings.coresOn` to half
  the machine) and the table defaults to 256 MB. Settings ▸ Engine ▸ Analysis engine picks the bundled Stockfish
  or an engine registered in Engine tournament (`Settings.analysisEngine`,
  the registry's id). `AppEnvironment.startAnalysisEngine` starts it for the
  board's lines and the Analysis tab through `engines/analysis_launch.dart`,
  with the same threads and table and only the UCI options the engine lists;
  one that is gone or does not start gives way to Stockfish with a
  `Started.notice` the status ends with. A long job's engine
  (`AppEnvironment.startJobEngine`) leaves the board's the cores
  `Settings.boardCoresBesideJob` gives it. Searches, reviews and audits keep
  Stockfish. Stockfish install failures give the player one plain sentence;
  the file, checksum or `tools/fetch_assets.py` hint goes to the log. The
  Expectimax tab's gear does the
  same for the search (`workspace/search/search_settings.dart`): its rows
  (`search_form.dart`) and
  Settings ▸ Expectimax write `Settings.expectimax`
  (`chess/generation/expectimax_options.dart`), and every way of starting a
  search reads `SearchRequest.of(settings)`. `opponentFor` in
  `workspace/search/search_opponents.dart` turns the request's reply source into the
  search's opponent: the request's opponent model (Maia or DSC,
  `Settings.opponentModel`), or a games database (Lichess explorer, local master
  book) with the model behind it. Each opponent node keeps who answered it
  (`OpponentNode.repliesFrom`, saved as `v2_replies_from`), and the table's
  Played share marks a model stand-in `~` with a tooltip naming the source
  and a visible legend explaining the marker.


## Persistence and shutdown

The app uses its existing Documents, Support and cache locations. The document
session owns the draft; storage owns commit/revision checks and compound
operations. Accepted writes survive panel disposal. Close flushes user data
before engine shutdown. Unreadable authoritative recovery data is kept or
quarantined; derived views can be rebuilt. See
[DATA_INTEGRITY.md](DATA_INTEGRITY.md) for every store and recovery file.

Line IDs, serialized records and fixtures are data contracts: the current
code reads exactly the formats it writes.

## Checks and tools

- [`test/`](../test/) mirrors the production areas; `test/support/` supplies
  scripted ports, fixtures and property generators.
- [`integration_test/desktop_test.dart`](../integration_test/desktop_test.dart)
  exercises the actual desktop app. Engine/native checks have separate targets.
- [`scripts/check_architecture.py`](../scripts/check_architecture.py) enforces the architecture
  rules under `lib/` and `test/` (the name is historical), including that
  only `ui/app_icons.dart` names `Icons.` and that `AlertDialog`, progress
  indicators, `SegmentedButton`, `CheckboxListTile`, Material chips and
  `IconButton` are built only in `ui/`, outside a short reasoned allow-list.
- `scripts/ci.sh analyze lint`, `scripts/ci.sh test` and `scripts/ci.sh tools`
  run through bounded jobs. The headless driver defaults to `lib/main.dart`.
- Platform runners, `packages/document_file_io`, engine assets/updaters,
  `tools/mcp/`, `tools/bughouse_db/` and the standalone C builder `tree_builder/`
  retain their own responsibilities. See [tooling](agents/tooling.md).

## Static browser preparation

The separately deployed Astro frontend exposes `/pgn`, `/expectimax`,
`/tactics`, `/bughouse` and `/bughouse-puzzles` from one site navigation.
`/pgn` and `/expectimax` are one lila-style analysis board with PGN and
Expectimax tabs (`python/twic-position-finder/frontend/src/prep/`):
Stockfish 18 lines over the board, PGN games with comments and variations,
and the desktop's practical expectimax (both sides, Played / White / Black /
Engine) run on a Stockfish worker pool and Maia in the browser. Its board and
editor strips, move list and rules-free variation tree, engine panel and
gear, judge, shapes and menu are shared with `/bughouse` (`src/analysis/`);
the Tactics Trainer reuses the PGN reader and browser storage from `src/prep/`
and the winning-chances formula from `src/analysis/judge.ts`. The viewer can
send its games to Tactics; both accept custom FEN starts. These browser
owners do not import Flutter/native storage. See the
[frontend guide](../python/twic-position-finder/frontend/README.md#pgn-and-expectimax)
for persistence, search semantics, asset preparation and browser verification.
