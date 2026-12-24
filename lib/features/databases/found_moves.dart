import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/explorer_answer.dart';
import '../../chess/fen.dart';
import '../../ui/app_icons.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import '../../workspace/board/line_preview.dart';
import '../../workspace/board/move_hover.dart';
import '../../workspace/book/book_moves.dart';
import '../../workspace/explorer/explorer.dart';
import '../../workspace/explorer/explorer_rows.dart';
import 'database_library.dart';
import 'found_games.dart';
import 'position_board.dart';

/// What the games found played from the position searched for: the
/// explorer's table, over whole games. A click plays the move and searches
/// from there. While another position is being looked for the last table
/// stays, dimmed, and takes no click.
class FoundMoves extends StatefulWidget {
  const FoundMoves({
    super.key,
    required this.library,
    required this.board,
    required this.book,
    required this.prompts,
  });
  final DatabaseLibrary library;

  /// Whether the way to index games is shown over the table.
  final bool prompts;
  final PositionBoard board;

  /// Marks the moves the player's own book plays.
  final BookMoves book;

  @override
  State<FoundMoves> createState() => _FoundMovesState();
}

class _FoundMovesState extends State<FoundMoves>
    with ListeningState<FoundMoves> {
  late final _hover = MoveHover(
    pointed: () => widget.board.pointed,
    board: () => widget.board.line.fen,
  );
  ExplorerAnswer? _answer;
  List<ExplorerRow> _rows = const [];

  @override
  Listenable listenableOf(FoundMoves widget) => widget.library;

  /// A row that goes takes the pointer's exit with it.
  @override
  void changed() => _hover.leave();

  @override
  void initState() {
    super.initState();
    widget.book.watch();
  }

  @override
  void didUpdateWidget(FoundMoves old) {
    super.didUpdateWidget(old);
    if (old.book == widget.book) return;
    old.book.unwatch();
    widget.book.watch();
  }

  @override
  void dispose() {
    widget.book.unwatch();
    _hover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final found = library.answer;
    if (found != null && !identical(found.answer, _answer)) {
      _answer = found.answer;
      _rows = explorerRows(found.position, found.answer);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.prompts) IndexPrompt(library: library),
        if (found != null)
          Expanded(
            child: IgnorePointer(
              ignoring: !library.answered,
              child: Opacity(
                opacity: library.answered ? 1 : 0.5,
                child: ListenableBuilder(
                  listenable: widget.book,
                  builder: (context, _) => _table(found.position, found.answer),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _table(Fen position, ExplorerAnswer answer) {
    final book = widget.book.at(position, widget.board.orientation);
    final beside = book.beside([for (final row in _rows) row.after]);
    if (_reached(answer) == 0 && beside.isEmpty) return const SizedBox.shrink();
    return LinePreviewOverlay(
      preview: _hover.preview,
      orientation: widget.board.orientation,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ExplorerHeader(),
          Expanded(
            child: ListView(
              children: [
                for (final row in _rows)
                  _row(position, row, book.leadingTo(row.after)),
                for (final move in beside)
                  _row(position, ExplorerRow.unlisted(move), move),
                ExplorerTotals(answer: answer),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(Fen position, ExplorerRow row, BookMove? book) => ExplorerMoveRow(
    key: ValueKey(row.uci),
    row: row,
    book: book,
    onHover: (anchor) => _hover.rest(
      anchor,
      from: position,
      line: [(uci: row.uci, after: row.after)],
    ),
    onLeave: _hover.leave,
    onTap: () {
      _hover.leave();
      widget.board.playFromSearch(row.uci);
    },
  );
}

/// How many games got to the position, however they went on or ended.
int _reached(ExplorerAnswer answer) =>
    answer.whiteTotal + answer.drawTotal + answer.blackTotal;

/// How many games no position, material or castling search can read yet,
/// with the button that indexes them, or stops the indexing under way.
/// Nothing once every game is indexed.
class IndexPrompt extends StatelessWidget {
  const IndexPrompt({super.key, required this.library});
  final DatabaseLibrary library;

  @override
  Widget build(BuildContext context) {
    final size = library.size;
    final left = size.unplaced > size.unindexed
        ? size.unplaced
        : size.unindexed;
    if (left == 0 && !library.indexing) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.all(Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            left == 1
                ? '1 game is not indexed. Searches for a position, material '
                      'or castling skip it.'
                : '${formatGames(left)} games are not indexed. Searches for a '
                      'position, material or castling skip them.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: Space.s),
          library.indexing
              ? OutlinedButton.icon(
                  icon: const Icon(AppIcons.stop, size: IconSize.action),
                  onPressed: library.stoppingIndex
                      ? null
                      : library.stopIndexing,
                  label: const Text('Stop'),
                )
              : OutlinedButton.icon(
                  icon: const Icon(AppIcons.run, size: IconSize.action),
                  onPressed: library.busy
                      ? null
                      : () => unawaited(library.indexGames()),
                  label: const Text('Index games'),
                ),
        ],
      ),
    );
  }
}
