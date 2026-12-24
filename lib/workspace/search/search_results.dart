import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/generation/search_node.dart';
import '../../storage/chapter_files.dart';
import '../../ui/theme.dart';
import '../document/document_session.dart';
import 'fill_gaps.dart';
import 'fill_states.dart';
import 'search_line.dart';
import 'search_table.dart';

/// The Expectimax panel's results for the position on the board: the
/// search's line from it, over the table of moves the search looked at, or
/// one sentence saying why there is neither here.
class SearchResults extends StatelessWidget {
  const SearchResults({
    super.key,
    required this.fill,
    required this.session,
    required this.book,
    required this.onHover,
    required this.onLeave,
    required this.onPlay,
  });

  final FillGaps fill;
  final DocumentSession session;

  /// The search builds a mainline book (`Build`) rather than running
  /// expectimax.
  final bool book;

  /// The pointer rests on a row's move, or on the last of these of the
  /// line.
  final void Function(List<SearchStep> steps, Rect anchor) onHover;
  final VoidCallback onLeave;

  /// Asked to play moves from the board in order: a row's one, or the line
  /// as far as the move clicked.
  final ValueChanged<List<SearchStep>> onPlay;

  String get _run => book ? 'Build' : 'Expectimax';

  @override
  Widget build(BuildContext context) {
    final found = fill.found;
    if (found == null) {
      return _sentence(
        context,
        fill.running
            ? 'Evaluating the first moves…'
            : 'Press ▶ $_run to see what each move here scores against '
                  'the replies players make.',
      );
    }
    final side = session.orientation;
    final both = found.request.mirrored;
    final mine = fill.nodeAtBoard(request: found.request);
    final other = both
        ? fill.nodeAtBoard(request: found.request, side: side.opposite)
        : null;
    final rows = searchRows(side: side, mine: mine, other: other);
    if (rows.isNotEmpty) {
      // The line is the search made for the board's side, the other's
      // where only that one holds the board.
      final (shown, prepared) = mine != null
          ? (mine, side)
          : (other!, side.opposite);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SearchLine(
            node: shown,
            forWhite: prepared == Side.white,
            onHover: onHover,
            onLeave: onLeave,
            onPlay: onPlay,
          ),
          Expanded(
            child: SearchTable(
              rows: rows,
              ours: session.cursor.fen.whiteToMove == (side == Side.white),
              side: side,
              sides: both ? const [Side.white, Side.black] : [side],
              valueTip: found.request.method == SearchMethod.mainline
                  ? bookScoreTip(side)
                  : searchScoreTip(side),
              engineDepthAt: fill.engineDepthAt,
              scoredBy: found.request.method == SearchMethod.mainline
                  ? 'ChessDB'
                  : 'Engine',
              model: found.request.model,
              shareTip: (from) => repliesFromTip(
                from,
                database: found.request.replies.label,
                elo: found.request.elo,
                fallbackUnder: found.request.fallbackUnder,
                model: found.request.model,
              ),
              onHover: (row, anchor) =>
                  onHover([(uci: row.move.uci, after: row.after)], anchor),
              onLeave: onLeave,
              onPlay: (row) => onPlay([(uci: row.move.uci, after: row.after)]),
            ),
          ),
        ],
      );
    }
    return switch (mine ?? other) {
      null => _offTree(context, found),
      TerminalNode() => _sentence(context, 'The game is over here.'),
      _ => _sentence(
        context,
        fill.running
            ? 'Not reached yet.'
            : 'The search ended before this position. $_run goes on from '
                  'here.',
      ),
    };
  }

  Widget _offTree(BuildContext context, FillFound found) {
    final tree = session.tree;
    // A search made with other settings covers the board: its values are
    // not shown beside these settings', and the pane says why it is empty.
    final otherSettings = fill.nodeAtBoard() != null;
    final start = found.target.cursor;
    final canGo =
        tree != null &&
        tree.rootFen == found.target.rootFen &&
        _sameLine([
          for (final move in tree.lineTo(start)) move.san,
        ], found.target.sans);
    // Large text in a low pane is more than it has the height for.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            otherSettings
                ? 'The results here are from a search with other settings. '
                      '$_run searches again with these.'
                : canGo
                ? 'This position is outside the last search.'
                : 'No results open here. $_run goes on from this board\'s last saved '
                      'search, or starts one.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (canGo) ...[
            const SizedBox(height: Space.s),
            OutlinedButton(
              onPressed: () => session.cursor.goTo(start),
              child: const Text('Go to where it started'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sentence(BuildContext context, String words) => SingleChildScrollView(
    padding: const EdgeInsets.all(Space.m),
    child: Text(words, style: Theme.of(context).textTheme.bodySmall),
  );
}

/// What a draft chapter on the board offers: the [chapter] its [lines] are
/// proposed for, and [add], which moves them all there.
typedef DraftOffer = ({String chapter, int lines, VoidCallback add});

/// Under a finished search on a repertoire chapter: the way to turn it
/// into lines, or what became of that; on a draft chapter, the way to add
/// its lines to the chapter they are for. Nothing when none applies.
class SearchLinesRow extends StatelessWidget {
  const SearchLinesRow({
    super.key,
    required this.fill,
    this.offer,
    this.onOpenChapter,
    this.onSaveBoard,
  });

  final FillGaps fill;

  /// The draft on the board, when it is one whose chapter is known: said
  /// before anything about the last search, since it is what is on screen.
  final DraftOffer? offer;

  /// Opens the draft the lines were written to.
  final ValueChanged<ChapterRef>? onOpenChapter;

  /// Saves the analysis board into a repertoire, where the lines of the
  /// search made on it can be written; null where the board is not one.
  final VoidCallback? onSaveBoard;

  /// Whether [fill] has a lines row to show: lines made or to make, or,
  /// with [savesBoard], a finished search of a board that has no chapter to
  /// make them in yet.
  static bool shows(FillGaps fill, {bool savesBoard = false}) =>
      fill.lines is LinesWritten ||
      fill.canMakeLines ||
      fill.lines is LinesWriting ||
      _needsChapter(fill, savesBoard: savesBoard);

  static bool _needsChapter(FillGaps fill, {required bool savesBoard}) =>
      savesBoard &&
      fill.state is FillDone &&
      fill.found != null &&
      !fill.canMakeLines &&
      fill.lines == null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = fill.lines;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.m,
          vertical: Space.s,
        ),
        child: offer != null
            ? _proposed(theme, offer!)
            : lines is LinesWritten
            ? _written(theme, lines)
            : _needsChapter(fill, savesBoard: onSaveBoard != null)
            ? _saveBoard()
            : _makeLines(theme, lines),
      ),
    );
  }

  /// The count stays whole; a long chapter name is cut in the button,
  /// and said whole on hover.
  Widget _proposed(ThemeData theme, DraftOffer offer) {
    final count = offer.lines == 1 ? '1 line' : '${offer.lines} lines';
    return Row(
      children: [
        Text('$count proposed', style: theme.textTheme.bodySmall, maxLines: 1),
        const SizedBox(width: Space.m),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Tooltip(
              message:
                  'Move these lines into ${offer.chapter} and delete this '
                  'draft. Delete a line you do not want first.',
              child: OutlinedButton(
                onPressed: offer.add,
                child: Text(
                  'Add to ${offer.chapter}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _written(ThemeData theme, LinesWritten lines) {
    final open = onOpenChapter;
    final count = lines.lines == 1 ? '1 line' : '${lines.lines} lines';
    return Row(
      children: [
        Expanded(
          child: Text(
            '$count in ${lines.draft.name}',
            style: theme.textTheme.bodySmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (open != null)
          OutlinedButton(
            onPressed: () => open(lines.draft),
            child: const Text('Open'),
          ),
      ],
    );
  }

  Widget _saveBoard() => Align(
    alignment: Alignment.centerRight,
    child: Tooltip(
      message:
          'Save the board as a repertoire chapter; the lines of this '
          'search are made there',
      child: OutlinedButton(
        onPressed: onSaveBoard,
        child: const Text('Save to repertoire…'),
      ),
    ),
  );

  Widget _makeLines(ThemeData theme, LinesState? lines) => Row(
    children: [
      Expanded(
        child: lines is LinesFailed
            ? Tooltip(
                message: lines.reason,
                child: Text(
                  lines.reason,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              )
            : const SizedBox.shrink(),
      ),
      Tooltip(
        message:
            'Write the best moves as lines in a draft chapter beside '
            'this one, traps marked ?',
        child: OutlinedButton(
          onPressed: fill.canMakeLines
              ? () => unawaited(fill.makeLines())
              : null,
          child: const Text('Make lines'),
        ),
      ),
    ],
  );
}

bool _sameLine(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
