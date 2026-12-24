import 'dart:math' show max;

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/generation/evaluation_source.dart';
import '../../chess/generation/expectimax_options.dart';
import '../../chess/generation/finds.dart' show Find;
import '../../chess/generation/mainline_book.dart' show MainlineConfig;
import '../../chess/generation/search_node.dart' show OpponentNode;
import '../../chess/generation/traps.dart' show trapRepliesAt;
import '../../storage/finds_store.dart' show KeptFind;
import '../../storage/settings_store.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/theme.dart';
import '../document/document_session.dart';
import 'fill_gaps.dart';
import 'fill_states.dart';
import 'finds.dart';

/// The Expectimax panel's status: one line of fixed height with the side,
/// then what will run, how far the search has got, what it did, or what
/// went wrong. While a search with no depth runs, the way to let it finish
/// the depth it is on sits at the line's end.
class SearchStatusLine extends StatelessWidget {
  const SearchStatusLine({
    super.key,
    required this.fill,
    required this.session,
    required this.settings,
    this.problem,
    this.onShowPositions,
    this.onOpenTrap,
  });

  final FillGaps fill;
  final DocumentSession session;
  final SettingsStore settings;

  /// Why the last press did nothing, or what is typed and cannot be taken;
  /// said instead of the search's own state.
  final String? problem;

  final VoidCallback? onShowPositions;

  /// Puts a trap the search found on the board, with the opponent to move.
  final ValueChanged<KeptFind>? onOpenTrap;

  ExpectimaxOptions get _options => settings.value.expectimax;

  static String _positions(int n) => n == 1 ? '1 position' : '$n positions';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = fill.state is FillDone && fill.isElsewhere
        ? const FillIdle()
        : fill.state;
    final problem = this.problem;
    // Beside the way into another board's results, what a new search would
    // be says nothing about what is shown.
    final silent = state is FillIdle && problem == null && _outcome != null;
    final (words, brief, error) = silent ? ('', '', false) : _said(state);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: error ? theme.colorScheme.error : null,
      // Figures of one width, so the count does not come and go as it ticks.
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return SizedBox(
      height: searchStatusHeight,
      child: Padding(
        padding: const EdgeInsets.only(left: Space.xs, right: Space.xs),
        child: LayoutBuilder(
          builder: (context, line) {
            // With large text in a narrow pane the two buttons can want more
            // than the line: neither may have more than its half.
            final half = BoxConstraints(
              maxWidth: max(0, (line.maxWidth - Space.s) / 2),
            );
            return Row(
              children: [
                ConstrainedBox(constraints: half, child: _sideButton()),
                const SizedBox(width: Space.s),
                // The line is one line; resting on it says the rest.
                Expanded(
                  child: Tooltip(
                    message: !silent && state is FillIdle && problem == null
                        ? _plan
                        : words,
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
  (String, String, bool) _said(FillState state) => switch (state) {
    _ when problem != null => (problem!, problem!, true),
    FillIdle() => (_summary(), _summary(brief: true), false),
    FillRunning(:final lastPly?, :final nodes, stopping: false) => (
      'Pausing after depth $lastPly · ${_positions(nodes)}',
      'Pausing after depth $lastPly',
      false,
    ),
    FillRunning(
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
    FillDone(:final depth, :final nodes) => () {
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
    FillFailed(:final reason) => (reason, reason, true),
  };

  /// How a run that is over ended: at its depth, by the player's Pause, or
  /// cut short by something else.
  static String _ended(FillDone done) {
    if (done.complete) return 'Finished';
    final paused =
        !done.budgetReached && !done.sourceLost && done.stoppedBy == null;
    return paused ? 'Paused' : 'Stopped';
  }

  /// What cut a run short, whole and in the few words a narrow line holds;
  /// null when nothing did.
  (String?, String?) _why(FillDone done) => switch (done) {
    FillDone(sourceLost: true) => ('ChessDB stopped answering', null),
    FillDone(budgetReached: true) => (_budgetWords(), 'Stopped at its limit'),
    FillDone(:final stoppedBy?) => (
      stoppedBy,
      '${stoppedBy[0].toUpperCase()}${stoppedBy.substring(1)}',
    ),
    _ => (null, null),
  };

  bool get _ofBook => fill.found?.request.method == SearchMethod.mainline;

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

  /// What the next search will be, in the fewest words that say it: who
  /// replies and how many of our moves it compares. [brief] is shorter
  /// still, for a narrow pane; [_plan] says it in full on hover.
  ///
  /// Example: `Maia 2200 · best 4 moves`, or briefly `Maia 2200 · best 4`.
  String _summary({bool brief = false}) {
    if (_options.method == SearchMethod.mainline) {
      return brief
          ? 'ChessDB best, master replies'
          : 'ChessDB\'s best moves, master replies';
    }
    final e = _options;
    final model = settings.value.opponentModel.at(settings.value.opponentElo);
    final best = 'best ${e.rootMoves}';
    return [
      if (e.replies == ReplySource.maia)
        model
      else if (e.maiaFallback)
        brief ? model : '$model under ${e.fallbackUnder} games',
      if (brief)
        best
      else if (e.candidateMoves == 1)
        '$best ${e.rootMoves == 1 ? 'move' : 'moves'}'
      else
        '$best ${e.rootMoves == 1 ? 'move' : 'moves'}, '
            'then ${e.candidateMoves}',
      if (e.bothSides) 'both sides',
      if (e.source != EvaluationSource.stockfish) e.source.label,
    ].join(' · ');
  }

  /// [_summary] as a sentence, for the line's tooltip.
  ///
  /// Example: `Compares your best 4 moves here, then 1 at each later move,
  /// against replies from Maia 2200.`
  String get _plan {
    if (_options.method == SearchMethod.mainline) {
      return 'Plays the chapter\'s move, else ChessDB\'s best, against the replies '
          'masters play for ${_options.depth ?? MainlineConfig.defaultBranchPlies} '
          'half-moves.';
    }
    final e = _options;
    final model = settings.value.opponentModel.at(settings.value.opponentElo);
    final first = e.rootMoves == 1 ? 'move' : '${e.rootMoves} moves';
    final from = e.replies == ReplySource.maia
        ? model
        : e.maiaFallback
        ? '${e.replies.label}, or $model where those have under '
              '${e.fallbackUnder}'
        : e.replies.label;
    return 'Compares your best $first here, then ${e.candidateMoves} at '
        'each later move, against replies from $from'
        '${e.bothSides ? '; the same for the other side' : ''}.'
        '${e.source == EvaluationSource.stockfish ? '' : ' Positions are scored by ${e.source.label}.'}';
  }

  /// The side the search prepares, which is the bottom of the board, as a
  /// button that turns the board to the other. Held while a search runs,
  /// as the rest of its settings are.
  Widget _sideButton() {
    final white = session.orientation == Side.white;
    return Tooltip(
      message: AppKey.flip.tip(
        'Search for ${white ? 'Black' : 'White'} and turn the board',
      ),
      child: TextButton.icon(
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: Space.s),
        ),
        onPressed: fill.running ? null : session.flip,
        icon: const Icon(AppIcons.flip, size: IconSize.action),
        label: _oneLine(white ? 'White' : 'Black'),
      ),
    );
  }

  static Widget _oneLine(String words) => Text(
    words,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
  );

  /// The status line's end: `Finish depth N` while a search with no depth
  /// runs, `Next trap` after a run that found one, `N found` after one that
  /// found only other positions, else a gap.
  Widget _statusEnd(FillState state) {
    if (state case FillRunning(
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
          onPressed: fill.finishLevel,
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
    return const SizedBox(width: Space.s);
  }

  /// What went wrong keeping what the run pointed out.
  String _findsWords() => switch (fill.finds?.recorded) {
    FindsUnsaved() => ' · search positions not saved',
    _ => '',
  };

  /// The last run and what it pointed out, once kept, while its results are
  /// the board's: on what was searched, or on a line of it another board
  /// shows.
  ({FillFound from, FindsKept finds})? get _outcome {
    final from = fill.found;
    final finds = fill.finds?.recorded;
    if (from == null || finds is! FindsKept || fill.state is! FillDone) {
      return null;
    }
    return !fill.isElsewhere || fill.nodeAtBoard(request: from.request) != null
        ? (from: from, finds: finds)
        : null;
  }

  /// Whether [trap] is one in [from]'s own results, which its table marks:
  /// deeper or older searches found others on the same lines.
  static bool _holds(FillFound from, KeptFind trap) {
    if (trap.side != from.side) return false;
    final KeptFind(:rootFen, find: Find(:sans, :keyPly)) = trap;
    final node = from.at(rootFen, sans.take(keyPly).toList());
    return node is OpponentNode &&
        trapRepliesAt(node).any((reply) => reply.$1.move.san == sans[keyPly]);
  }

  void _nextTrap(FillFound from) {
    final trap = fill.finds?.nextTrap((kept) => _holds(from, kept));
    // Every one of them taken off the list since: the list says so.
    trap == null ? onShowPositions?.call() : onOpenTrap?.call(trap);
  }
}
