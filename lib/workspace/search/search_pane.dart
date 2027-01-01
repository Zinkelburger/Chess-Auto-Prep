import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../chess/generation/finds.dart' show trapsAfter;
import '../../chess/generation/search_node.dart' show MoveRef;
import '../../storage/chapter_files.dart';
import '../../storage/settings_store.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import '../board/line_preview.dart';
import '../board/move_hover.dart';
import '../document/document_session.dart';
import 'board_search.dart';
import 'chessdb_scores.dart';
import 'find_tree.dart' show lineWords;
import 'search_form.dart';
import 'search_line.dart';
import 'search_results.dart';
import 'search_run_bar.dart';
import 'search_states.dart';
import 'search_status.dart';

/// The Expectimax panel: the expectimax search from the
/// board and its values.
///
/// One bar heads the panel and never moves: the button that starts,
/// pauses and resumes the search, and the gear. Under it one line says what
/// the search is doing, or what one would tell.
///
/// Until there are results at the board, the rest is the settings of the next
/// search under their own heading ([SearchForm]). While a search runs, and
/// where it has results, they give their room to those and the gear brings
/// them back.
///
/// The results are, for the position on the board, the search's line from it, written
/// as an engine line is and played by a click, and every move the search
/// looked at: what it is worth with the opponent replying as the model
/// predicts, what the engine alone says and what ChessDB does, all from
/// White's side. Each move of theirs says how often it is played, each
/// of ours the reply it meets most, a reply that is a trap by the one rule
/// the Traps use is marked `?`, and a move with traps in the lines after
/// it says how many. The
/// table follows the board and fills in while the search runs; the search
/// itself stays where it was started. Clicking a row plays the move;
/// resting on it draws it on the board ([MoveHover]).
///
/// A search on a repertoire chapter can then be turned into lines, written
/// into a draft chapter beside it; nothing is written until asked.
class SearchPane extends StatefulWidget {
  const SearchPane({
    super.key,
    required this.search,
    required this.session,
    required this.settings,
    this.chessDb,
    this.onOpenChapter,
    this.onSaveBoard,
    this.draftOffer,
    this.onShowTraps,
    this.onToggleTraps,
  });

  final BoardSearch search;
  final DocumentSession session;

  /// Where the search's settings are kept: the bar, the gear and
  /// Settings ▸ Expectimax all change them here.
  final SettingsStore settings;

  /// What ChessDB says of the moves at the board; null for no such column.
  final ChessDbScores? chessDb;

  /// Opens the draft the lines were written to.
  final ValueChanged<ChapterRef>? onOpenChapter;

  /// Saves the analysis board into a repertoire: offered after a search of
  /// one, whose lines are made in the chapter it becomes.
  final VoidCallback? onSaveBoard;

  /// What the draft chapter on the board offers: its lines added to the
  /// chapter they are for. Asked as the pane is drawn; null on other boards.
  final DraftOffer? Function()? draftOffer;

  /// Shows the Traps list, for the traps of one move.
  final VoidCallback? onShowTraps;

  /// The bar's `Traps`: shows what every search found, or puts back what that
  /// is in place of.
  final VoidCallback? onToggleTraps;

  @override
  State<SearchPane> createState() => _SearchPaneState();
}

class _SearchPaneState extends State<SearchPane>
    with ListeningState<SearchPane> {
  late final _hover = MoveHover(
    pointed: () => widget.session.cursor.pointed,
    board: () => widget.session.cursor.boardFen,
  );

  /// Whether the settings are shown in the results' place.
  bool _settingsOpen = false;

  /// What is typed in a box and cannot be taken; gone once it can.
  String? _invalid;

  /// Why the last press of the button did nothing. Cleared by the next.
  String? _refusal;

  /// The run and the position the rows are for.
  (SearchTarget?, Fen)? _rowsFor;

  (SearchTarget?, Fen) get _rowsNow =>
      (widget.search.found?.target, widget.session.cursor.fen);

  @override
  void initState() {
    super.initState();
    _rowsFor = _rowsNow;
    widget.chessDb?.watch();
  }

  @override
  void didUpdateWidget(SearchPane old) {
    super.didUpdateWidget(old);
    if (old.chessDb == widget.chessDb) return;
    old.chessDb?.unwatch();
    widget.chessDb?.watch();
  }

  /// Merged anew each time the pane is rebuilt from above, so [changed]
  /// runs once more then; it compares, so that costs nothing.
  @override
  Listenable listenableOf(SearchPane widget) =>
      Listenable.merge([widget.search, widget.session.anyChange]);

  /// A row that goes takes the pointer's exit with it, so what it showed
  /// goes with the rows: at another position, or when another run starts.
  /// The values filling in as the run goes keep it.
  @override
  void changed() {
    final rowsFor = _rowsNow;
    if (rowsFor == _rowsFor) return;
    _rowsFor = rowsFor;
    _hover.leave();
  }

  @override
  void dispose() {
    widget.chessDb?.unwatch();
    _hover.dispose();
    super.dispose();
  }

  SearchRequest get _request => SearchRequest.of(widget.settings.value);

  void _problem(String? invalid) {
    if (!mounted || invalid == _invalid) return;
    setState(() => _invalid = invalid);
  }

  void _toggleSettings() {
    // A box left mid-number puts its setting back before it goes.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _settingsOpen = !_settingsOpen);
  }

  /// Sets [depth], deeper than the one asked for, then on from the tree.
  Future<void> _deeper(int depth) async {
    if (_invalid != null) return;
    await widget.settings.update(
      widget.settings.value.copyWith(
        expectimax: widget.settings.value.expectimax.withDepth(depth),
      ),
    );
    if (mounted) await _search();
  }

  Future<void> _search() async {
    if (_invalid != null) return;
    setState(() {
      _refusal = null;
      _settingsOpen = false;
    });
    final refusal = await widget.search.resume(_request, orAfresh: true);
    if (!mounted || refusal == null) return;
    setState(() => _refusal = refusal);
  }

  /// Plays [steps] from the board in order: a row's move, or the line as
  /// far as the move clicked. A move that does not land, because the
  /// document refused it, ends the walk there.
  void _play(List<SearchStep> steps) {
    _hover.leave();
    for (final step in steps) {
      widget.session.playMove(step.uci);
      if (!widget.session.cursor.fen.isAt(step.after.position)) return;
    }
  }

  /// Lists the traps in the lines after [move], as the row counts them.
  void _showTraps(MoveRef move) {
    final search = widget.search;
    final tree = widget.session.tree;
    final found = search.found;
    if (tree == null || found == null) return;
    final node = search.nodeAtBoard(request: found.request);
    if (node == null) return;
    final before = [
      for (final played in tree.lineTo(widget.session.cursor.value)) played.san,
    ];
    search.finds?.showOnly(
      lineWords(
        tree.rootFen,
        [...before, move.san],
        before.length,
        before.length + 1,
      ),
      [for (final trap in trapsAfter(node, move.uci)) trap.after(before)],
      side: widget.session.orientation,
      rootFen: tree.rootFen,
      elo: found.request.elo,
    );
    widget.onShowTraps?.call();
  }

  /// The way to a chapter for the lines of a search made on the analysis
  /// board; null on any other board.
  VoidCallback? get _saveBoard =>
      widget.session.isScratch ? widget.onSaveBoard : null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.search,
      widget.session.anyChange,
      widget.settings,
      ?widget.search.finds,
      ?widget.chessDb,
    ]),
    builder: (context, _) => LinePreviewOverlay(
      preview: _hover.preview,
      orientation: widget.session.orientation,
      child: LayoutBuilder(
        builder: (context, size) => SingleChildScrollView(
          child: SizedBox(
            height: math.max(
              size.maxHeight,
              widget.search.treeSaveProblem == null
                  ? searchPaneMinHeight
                  : searchRecoveryMinHeight,
            ),
            child: _panel(),
          ),
        ),
      ),
    ),
  );

  /// The bar, the status line, the results or what the next search will be,
  /// and under them whatever a failed save or a finished run offers.
  Widget _panel() {
    final hasResults = SearchResults.shows(widget.search, widget.session);
    final results = hasResults && !_settingsOpen;
    // What was typed in a box went with it, as when the wheel steps the
    // board on to results: it must not hold the button.
    if (results) _invalid = null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchRunBar(
          search: widget.search,
          settings: widget.settings,
          settingsOpen: _settingsOpen,
          onToggleSettings: _toggleSettings,
          hasResults: hasResults,
          onSearch: () => unawaited(_search()),
          onDeeper: (depth) => unawaited(_deeper(depth)),
          onToggleTraps: widget.onToggleTraps,
        ),
        SearchStatusLine(
          search: widget.search,
          session: widget.session,
          settings: widget.settings,
          problem: _invalid ?? _refusal,
          namesSide: results,
        ),
        if (results) const Divider(height: 1),
        Expanded(child: results ? _results() : _settings(hasResults)),
        ..._foot(),
      ],
    );
  }

  Widget _results() => SearchResults(
    search: widget.search,
    session: widget.session,
    book: _book,
    chessDb: widget.chessDb,
    onHover: (steps, anchor) =>
        _hover.rest(anchor, from: widget.session.cursor.fen, line: steps),
    onLeave: _hover.leave,
    onPlay: _play,
    onShowTraps: _showTraps,
  );

  Widget _settings(bool hasResults) => SearchForm(
    settings: widget.settings,
    session: widget.session,
    locked: widget.search.running,
    onProblem: _problem,
    onShowMoves: hasResults ? _toggleSettings : null,
  );

  List<Widget> _foot() => [
    if (widget.search.treeSaveProblem case final problem?) _treeSave(problem),
    if (widget.draftOffer?.call() case final offer?)
      SearchLinesRow(search: widget.search, offer: offer)
    else if (!widget.search.isElsewhere &&
        SearchLinesRow.shows(widget.search, savesBoard: _saveBoard != null))
      SearchLinesRow(
        search: widget.search,
        onOpenChapter: widget.onOpenChapter,
        onSaveBoard: _saveBoard,
      ),
    if (widget.search.canDiscardDraft)
      TextButton(
        onPressed: widget.search.discardDraftSave,
        child: const Text('Discard draft save'),
      ),
  ];

  /// A search tree that could not be saved: why, and the two ways on.
  Widget _treeSave(String problem) => Padding(
    padding: const EdgeInsets.all(Space.m),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(problem),
        Wrap(
          spacing: Space.s,
          children: [
            OutlinedButton(
              onPressed: () => unawaited(widget.search.retryTree()),
              child: const Text('Retry save'),
            ),
            TextButton(
              onPressed: widget.search.discardTreeSave,
              child: const Text('Discard tree save'),
            ),
          ],
        ),
      ],
    ),
  );

  bool get _book =>
      widget.settings.value.expectimax.method == SearchMethod.mainline;
}
