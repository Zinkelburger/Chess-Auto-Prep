import 'dart:async';

import 'package:flutter/material.dart';

import '../../chess/explorer_answer.dart';
import '../../ui/app_icons.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import '../../workspace/board/line_preview.dart';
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
    required this.prompts,
  });
  final DatabaseLibrary library;

  /// Whether the way to index games is shown over the table.
  final bool prompts;
  final PositionBoard board;

  @override
  State<FoundMoves> createState() => _FoundMovesState();
}

class _FoundMovesState extends State<FoundMoves>
    with ListeningState<FoundMoves> {
  final _preview = HoverPreview<LinePreview>();
  ExplorerAnswer? _answer;
  List<ExplorerRow> _rows = const [];

  @override
  Listenable listenableOf(FoundMoves widget) => widget.library;

  /// A row that goes takes the pointer's exit with it.
  @override
  void changed() => _preview.leave();

  @override
  void dispose() {
    _preview.dispose();
    super.dispose();
  }

  void _hover(ExplorerRow row, Offset anchor) => _preview.rest(
    () => LinePreview(fen: row.after, lastMove: row.uci, anchor: anchor),
  );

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
        if (found != null && _reached(found.answer) > 0)
          Expanded(
            child: IgnorePointer(
              ignoring: !library.answered,
              child: Opacity(
                opacity: library.answered ? 1 : 0.5,
                child: _table(found.answer),
              ),
            ),
          ),
      ],
    );
  }

  Widget _table(ExplorerAnswer answer) => LinePreviewOverlay(
    preview: _preview,
    orientation: widget.board.orientation,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ExplorerHeader(ticked: false),
        Expanded(
          child: ListView(
            children: [
              for (final row in _rows)
                ExplorerMoveRow(
                  key: ValueKey(row.uci),
                  row: row,
                  ticked: false,
                  onHover: (anchor) => _hover(row, anchor),
                  onLeave: _preview.leave,
                  onTap: () {
                    _preview.leave();
                    widget.board.playFromSearch(row.uci);
                  },
                ),
              ExplorerTotals(answer: answer, ticked: false),
            ],
          ),
        ),
      ],
    ),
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
