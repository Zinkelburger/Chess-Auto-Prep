import 'dart:math' show max;

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/generation/evaluation_source.dart';
import '../../chess/generation/expectimax_options.dart';
import '../../chess/generation/finds.dart' show Find;
import '../../chess/generation/search_node.dart' show OpponentNode;
import '../../chess/generation/traps.dart' show trapRepliesAt;
import '../../storage/finds_store.dart' show KeptFind;
import '../../storage/settings_store.dart';
import '../../ui/theme.dart';
import '../document/document_session.dart';
import 'board_search.dart';
import 'finds.dart';
import 'search_results.dart';
import 'search_sentence.dart';
import 'search_states.dart';

/// The Expectimax panel's status: one line of fixed height with how far the
/// search has got, what it did, what went wrong, or, where there are no
/// results, what a search would tell here. Over results it starts with the
/// side they are for. While a search with no depth runs, the way to let it
/// finish the depth it is on sits at the line's end.
class SearchStatusLine extends StatelessWidget {
  const SearchStatusLine({
    super.key,
    required this.search,
    required this.session,
    required this.settings,
    this.problem,
    this.namesSide = true,
    this.onShowPositions,
    this.onOpenTrap,
  });

  final BoardSearch search;
  final DocumentSession session;
  final SettingsStore settings;

  /// Why the last press did nothing, or what is typed and cannot be taken;
  /// said instead of the search's own state.
  final String? problem;

  /// Whether the line starts with the side, on the button that turns the
  /// board: over results, but not where the settings under it have one.
  final bool namesSide;

  final VoidCallback? onShowPositions;

  /// Puts a trap the search found on the board, with the opponent to move.
  final ValueChanged<KeptFind>? onOpenTrap;

  ExpectimaxOptions get _options => settings.value.expectimax;

  static String _positions(int n) => n == 1 ? '1 position' : '$n positions';

  /// Whether the pane has the last search's results for the board.
  bool get _hasResults => SearchResults.shows(search, session);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // What became of a search is said over its results; over another file, or
    // a position it did not hold, a new one is what there is to speak of.
    final state =
        search.state is SearchDone && (search.isElsewhere || !_hasResults)
        ? const SearchIdle()
        : search.state;
    final (words, brief, error) = _said(state);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: error ? theme.colorScheme.error : null,
      // Figures of one width, so the count does not come and go as it ticks.
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return SizedBox(
      height: searchStatusHeight,
      child: Padding(
        padding: EdgeInsets.only(
          left: namesSide ? Space.xs : Space.m,
          right: Space.xs,
        ),
        child: LayoutBuilder(
          builder: (context, line) {
            // With large text in a narrow pane the two buttons can want more
            // than the line: neither may have more than its half.
            final half = BoxConstraints(
              maxWidth: max(0, (line.maxWidth - Space.s) / 2),
            );
            return Row(
              children: [
                if (namesSide) ...[
                  ConstrainedBox(
                    constraints: half,
                    child: SearchSideButton(
                      session: session,
                      enabled: !search.running,
                    ),
                  ),
                  const SizedBox(width: Space.s),
                ],
                // The line is one line; resting on it says the rest.
                Expanded(
                  child: Tooltip(
                    message: problem ?? _hover(state, words),
                    child: LayoutBuilder(
                      builder: (context, room) => Text(
                        _fits(context, words, style, room.maxWidth)
                            ? words
                            : brief,
                        style: style,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                ConstrainedBox(constraints: half, child: _statusEnd(state)),
              ],
            );
          },
        ),
      ),
    );
  }

  /// What is said, what is said when that does not fit, and whether it is a
  /// problem. The short wording of a run cut short is the reason alone.
  (String, String, bool) _said(SearchState state) => switch (state) {
    _ when problem != null => (problem!, problem!, true),
    SearchIdle() => _idle(),
    SearchRunning(:final lastPly?, :final nodes, stopping: false) => (
      'Pausing after depth $lastPly · ${_positions(nodes)}',
      'Pausing after depth $lastPly',
      false,
    ),
    SearchRunning(
      :final depth,
      :final of,
      :final nodes,
      :final stopping,
      :final levelShare,
      :final thinking,
    ) =>
      () {
        final progress =
            '${stopping ? 'Pausing at depth' : 'Depth'} $depth'
            '${of == null || stopping ? '' : ' of $of'}'
            '${levelShare == null || stopping ? '' : ' (${(levelShare * 100).floor()}%)'}';
        if (thinking && !stopping) {
          return (
            '$progress · new to ChessDB, asking Stockfish',
            'Asking Stockfish',
            false,
          );
        }
        return ('$progress · ${_positions(nodes)}', progress, false);
      }(),
    SearchDone(:final depth, :final nodes) => () {
      // A book's lines end where the games do, not all at one depth, and one
      // gone on from has a depth only once it has looked.
      final outcome = _ofBook && (state.complete || depth == 0)
          ? _ended(state)
          : '${_ended(state)}${state.complete ? '' : ' at'} depth $depth';
      final (why, whyBrief) = _why(state);
      final finds = _findsWords();
      return (
        '$outcome · ${_positions(nodes)}${why == null ? '' : ' · $why'}$finds',
        '${whyBrief ?? why ?? outcome}$finds',
        false,
      );
    }(),
    SearchFailed(:final reason) => (reason, reason, true),
  };

  /// How a run that is over ended: at its depth, by the player's Pause, or
  /// cut short by something else.
  static String _ended(SearchDone done) {
    if (done.complete) return 'Finished';
    final paused =
        !done.budgetReached && !done.sourceLost && done.stoppedBy == null;
    return paused ? 'Paused' : 'Stopped';
  }

  /// What cut a run short, whole and in the few words a narrow line holds;
  /// null when nothing did.
  (String?, String?) _why(SearchDone done) => switch (done) {
    SearchDone(sourceLost: true) => ('ChessDB stopped answering', null),
    SearchDone(budgetReached: true) => (_budgetWords(), 'Stopped at its limit'),
    SearchDone(:final stoppedBy?) => (
      stoppedBy,
      '${stoppedBy[0].toUpperCase()}${stoppedBy.substring(1)}',
    ),
    _ => (null, null),
  };

  bool get _ofBook => search.found?.request.method == SearchMethod.mainline;

  /// What one run may ask for was used up. Resume starts another.
  String _budgetWords() => _ofBook
      ? 'asked ChessDB all one build may; Resume goes on'
      : 'added all one search may; Resume goes on';

  /// Whether [words] can be read whole in [width] on the one line.
  static bool _fits(
    BuildContext context,
    String words,
    TextStyle? style,
    double width,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: words, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final fits = painter.width <= width;
    painter.dispose();
    return fits;
  }

  /// What there is to say with no search to speak of: nothing over results
  /// another board's search left, else why there are none here, or what one
  /// would tell.
  (String, String, bool) _idle() {
    if (_hasResults) return ('', '', false);
    if (search.found == null) {
      return _options.method == SearchMethod.mainline
          ? (
              'Writes down ChessDB\'s best play from here',
              'ChessDB\'s best play from here',
              false,
            )
          : (
              'Shows what each move here should score in a game',
              'What each move should score',
              false,
            );
    }
    if (_otherSettings) {
      return (
        'This board was searched with other settings',
        'Searched with other settings',
        false,
      );
    }
    if (_otherSide case final side?) {
      final words =
          'The last search was for ${side == Side.white ? 'White' : 'Black'}';
      return (words, words, false);
    }
    return _back == null
        ? ('No results open here', 'No results open here', false)
        : (
            'This position is outside the last search',
            'Outside the last search',
            false,
          );
  }

  /// Whether a search made with other settings covers the board: its values
  /// are not shown beside these settings'.
  bool get _otherSettings => search.nodeAtBoard() != null;

  /// The side the last search was for, where it covers the board and only the
  /// side at the bottom keeps its results from being shown.
  Side? get _otherSide {
    final found = search.found;
    return found != null &&
            found.side != session.orientation &&
            search.nodeAtBoard(request: found.request, side: found.side) != null
        ? found.side
        : null;
  }

  /// The way back to the last search, offered where the board has left it.
  VoidCallback? get _back => _hasResults || _otherSettings || _otherSide != null
      ? null
      : SearchResults.wayBack(search, session);

  /// What resting on the line adds to its [words].
  String _hover(SearchState state, String words) {
    final found = search.found;
    if (state is SearchDone && found != null) {
      return '$words\n${searchPlan(found.request)}';
    }
    if (state is! SearchIdle || words.isEmpty) return words;
    if (found != null) {
      return '$words. ${_ofMainline ? 'Build' : 'Expectimax'} goes on from '
          'this board\'s last search with these settings, or starts one.';
    }
    final what = _ofMainline
        ? 'Plays the chapter\'s move, else ChessDB\'s best, against the '
              'replies masters play.'
        : 'The share of the points each move brings when you play your best '
              'moves and the opponent replies as players do.';
    return '$what Goes on from a search saved here, if there is one.';
  }

  bool get _ofMainline => _options.method == SearchMethod.mainline;

  static Widget _oneLine(String words) => Text(
    words,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
  );

  /// The status line's end: `Finish depth N` while a search with no depth
  /// runs, `Next trap` after a run that found one, `N found` after one that
  /// found only other positions, else a gap.
  Widget _statusEnd(SearchState state) {
    if (state case SearchRunning(
      of: null,
      lastPly: null,
      stopping: false,
      :final depth,
    )) {
      return Tooltip(
        message:
            'Score every position at this depth, then pause and '
            'keep the tree',
        child: TextButton(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          onPressed: search.finishLevel,
          child: _oneLine('Finish depth ${depth < 1 ? 1 : depth}'),
        ),
      );
    }
    if (_outcome case (:final from, :final finds)?) {
      if (finds.traps > 0 && onOpenTrap != null) {
        return Tooltip(
          message:
              'Go to a position where players often go wrong, the most '
              'worth knowing first',
          child: TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: () => _nextTrap(from),
            child: _oneLine('Next trap'),
          ),
        );
      }
      if (finds.count > 0 && onShowPositions != null) {
        return Tooltip(
          message: 'Show the positions this search found',
          child: TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: onShowPositions,
            child: _oneLine('${finds.count} found'),
          ),
        );
      }
    }
    if (state is SearchIdle && problem == null) {
      if (_back case final back?) {
        return Tooltip(
          message: 'Go to where the last search started',
          child: TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: back,
            child: _oneLine('Go back'),
          ),
        );
      }
    }
    return const SizedBox(width: Space.s);
  }

  /// What went wrong keeping what the run pointed out.
  String _findsWords() => switch (search.finds?.recorded) {
    FindsUnsaved() => ' · search positions not saved',
    _ => '',
  };

  /// The last run and what it pointed out, once kept, while its results are
  /// the board's: on what was searched, or on a line of it another board
  /// shows.
  ({SearchFound from, FindsKept finds})? get _outcome {
    final from = search.found;
    final finds = search.finds?.recorded;
    if (from == null || finds is! FindsKept || search.state is! SearchDone) {
      return null;
    }
    return !search.isElsewhere ||
            search.nodeAtBoard(request: from.request) != null
        ? (from: from, finds: finds)
        : null;
  }

  /// Whether [trap] is one in [from]'s own results, which its table marks:
  /// deeper or older searches found others on the same lines.
  static bool _holds(SearchFound from, KeptFind trap) {
    if (trap.side != from.side) return false;
    final KeptFind(:rootFen, find: Find(:sans, :keyPly)) = trap;
    final node = from.at(rootFen, sans.take(keyPly).toList());
    return node is OpponentNode &&
        trapRepliesAt(node).any((reply) => reply.$1.move.san == sans[keyPly]);
  }

  void _nextTrap(SearchFound from) {
    final trap = search.finds?.nextTrap((kept) => _holds(from, kept));
    // Every one of them taken off the list since: the list says so.
    trap == null ? onShowPositions?.call() : onOpenTrap?.call(trap);
  }
}

/// What a search was made with, for the hover over its outcome.
///
/// Example: `Compared the best 4 moves against Maia 2200.`
String searchPlan(SearchRequest request) {
  if (request.method == SearchMethod.mainline) {
    return 'Played ChessDB\'s best moves against the replies masters play.';
  }
  final model = request.model.at(request.elo);
  final from = request.replies == ReplySource.maia
      ? model
      : request.fallbackUnder == null
      ? request.replies.label
      : '${request.replies.label}, or $model where those have under '
            '${request.fallbackUnder}';
  final best = request.rootMoves == 1
      ? 'best move'
      : 'best ${request.rootMoves} moves';
  return 'Compared the $best against $from.'
      '${request.source == EvaluationSource.stockfish ? '' : ' Positions are scored by ${request.source.label}.'}';
}
