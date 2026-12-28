import 'package:flutter/material.dart';

import '../../chess/explorer_answer.dart';
import '../../chess/fen.dart';
import '../../ui/app_icons.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/list_sizes.dart';
import '../../ui/pane_header.dart';
import '../../ui/theme.dart';
import '../../workspace/board/line_preview.dart';
import '../../workspace/board/move_hover.dart';
import '../../workspace/book/book_moves.dart';
import '../../workspace/document/document_session.dart';
import '../../workspace/explorer/explorer.dart' show ExplorerRow, explorerRows;
import '../../workspace/explorer/explorer_rows.dart';
import 'player_analysis.dart';
import 'player_book.dart';

/// The Openings tab: what the chosen player's games did from the
/// position on the board, as the Explorer tab draws a database — a row per
/// move with its games and how they ended — then the games themselves.
///
/// The moves the user's own book plays are marked as in every table of moves,
/// and `gap` stands by a reply this person often plays that it has no answer
/// to. It follows the same board as the moves and the engine. A move clicked is
/// played on it, in the workspace's held analysis edits; a game clicked
/// opens at this position.
class PlayerTreePane extends StatefulWidget {
  const PlayerTreePane({
    super.key,
    required this.book,
    required this.session,
    required this.onOpen,
    required this.onStart,
    this.onSave,
  });

  /// The player's games, and what the user's book plays against them.
  final PlayerBook book;
  final DocumentSession session;
  final ValueChanged<int> onOpen;
  final VoidCallback? onSave;

  /// Puts the player's games on the board from their first move: the way
  /// out of a position none of them reached.
  final VoidCallback onStart;

  @override
  State<PlayerTreePane> createState() => _PlayerTreePaneState();
}

class _PlayerTreePaneState extends State<PlayerTreePane> {
  late final _hover = MoveHover(
    pointed: () => widget.session.cursor.pointed,
    board: () => widget.session.cursor.boardFen,
  );

  PlayerAnalysis get analysis => widget.book.analysis;
  DocumentSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    widget.book.watch();
  }

  @override
  void didUpdateWidget(PlayerTreePane old) {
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

  void _play(String uci) {
    _hover.leave();
    session.playMove(uci);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.book, session.anyChange]),
    builder: (context, _) {
      final corpus = analysis.corpus;
      if (corpus == null) {
        return analysis.busy
            ? const ListMessage.loading('Reading games…')
            : const ListMessage('No games read yet.');
      }
      if (corpus.games.isEmpty) {
        return const ListMessage('This player has no games yet.');
      }
      final fen = session.cursor.fen;
      final answer = corpus.openings.answer(
        fen,
        keeps: (i) => analysis.includes(corpus.games[i]),
      );
      if (answer.moves.isEmpty) return _withFoot(_offBook());
      return _withFoot(
        LinePreviewOverlay(
          preview: _hover.preview,
          orientation: session.orientation,
          child: ListView(
            children: [
              const ExplorerHeader(markGaps: true),
              ..._moves(fen, answer),
              const SectionLabel('Games'),
              for (final game in answer.games)
                ExplorerGameRow(
                  game: game,
                  names: corpus.names,
                  against: analysis.side.opposite,
                  onTap: () {
                    final index = int.tryParse(game.id);
                    if (index != null) widget.onOpen(index);
                  },
                ),
            ],
          ),
        ),
      );
    },
  );

  /// [body] over the way to keep the line on the board. Its line is there at
  /// the first move too, with nothing in it, so nothing moves as it comes.
  Widget _withFoot(Widget body) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: body),
      if (widget.onSave case final onSave?)
        SizedBox(
          height: rowExtent(context, columnLineHeight) + 2 * Space.s,
          child: _hasLine
              ? Container(
                  decoration: BoxDecoration(
                    border: Border(top: Divider.createBorderSide(context)),
                  ),
                  // The button's own words stand where the rows' do.
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.xs,
                    vertical: Space.s,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.s,
                        ),
                      ),
                      onPressed: onSave,
                      icon: const Icon(AppIcons.add, size: IconSize.action),
                      label: const Text('Add to prep study'),
                    ),
                  ),
                )
              : null,
        ),
    ],
  );

  bool get _hasLine =>
      session.cursor.value.indexes.isNotEmpty ||
      session.cursor.commentLine.value != null;

  /// Their moves, or at the user's turn the ones played against them: each
  /// marked when the book plays it, then the book's own that none of these
  /// games had. A reply of theirs that is a gap in My book is one here,
  /// though the book may have written the move and stopped there.
  Iterable<Widget> _moves(Fen fen, ExplorerAnswer answer) {
    final rows = explorerRows(fen, answer);
    final here = widget.book.moves.at(fen, analysis.side.opposite);
    final gaps = widget.book.as(analysis.side).gapsAt(fen);
    ExplorerMoveRow row(ExplorerRow row, BookMove? move) => ExplorerMoveRow(
      key: ValueKey(row.uci),
      row: row,
      book: gaps.contains(row.uci) ? null : move,
      gap: gaps.contains(row.uci),
      onHover: (anchor) => _hover.rest(
        anchor,
        from: fen,
        line: [(uci: row.uci, after: row.after)],
      ),
      onLeave: _hover.leave,
      onTap: () => _play(row.uci),
    );
    return [
      for (final move in rows) row(move, here.leadingTo(move.after)),
      for (final move in here.beside([for (final row in rows) row.after]))
        row(ExplorerRow.unlisted(move), move),
    ];
  }

  /// The board is somewhere the player's games never were, as it is when
  /// they are opened with another game up.
  Widget _offBook() => ListMessage(
    analysis.gameIndexes.isEmpty
        ? 'No games match. Try the other colour or loosen the filters.'
        : 'None of these games reached the position on the board.',
    action: analysis.gameIndexes.isEmpty
        ? null
        : OutlinedButton(
            onPressed: widget.onStart,
            child: const Text('Go to the first move'),
          ),
  );
}
