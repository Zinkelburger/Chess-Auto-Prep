import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/comment_layout.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pv_text.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import '../board/line_preview.dart';
import '../board/preview_target.dart';
import '../document/document_session.dart';
import 'comment_line.dart';

/// Asked when the pointer rests on a move written in a comment, with where
/// on the screen it is; and when it leaves.
typedef HoverMove = void Function(PvMove move, Rect anchor);

/// Asked to show the line [moves], written from the position the comment
/// belongs to, as far as its move at [at].
typedef ReadMoves = void Function(List<PvMove> moves, int at);

/// What a view that shows comments does with the moves written in them: a
/// board under the pointer once it rests on one, and a click puts the line
/// on the board as far as that move, without writing it into the file. The
/// view hands [preview] to a [LinePreviewOverlay], and follows what changes
/// the moves it shows: the board goes with them.
mixin CommentPreviews<T extends StatefulWidget> on State<T>, ListeningState<T> {
  DocumentSession get session;

  final preview = HoverPreview<LinePreview>();

  @override
  void changed() => leaveMove();

  @override
  void dispose() {
    preview.dispose();
    super.dispose();
  }

  /// The board appears once the pointer has rested on a move, level with
  /// [anchor].
  void hoverMove(PvMove move, Rect anchor) =>
      floatBoard(move.after, move.uci, anchor);

  void floatBoard(Fen fen, String lastMove, Rect anchor) => preview.rest(
    () => LinePreview(fen: fen, lastMove: lastMove, anchor: anchor),
  );

  void leaveMove() => preview.leave();

  /// Shows [moves], written in the comment on the move at [from], as far
  /// as the one at [at].
  void readFrom(NodePath from, List<PvMove> moves, int at) {
    leaveMove();
    session.cursor.showCommentLine(from, moves, at);
  }
}

/// [child] set in a line of text. The text enlarges what is in it as the
/// reader's text size asks, so [child] is laid out at the plain size, or its
/// own words would be enlarged twice.
WidgetSpan spanOf(Widget child, {bool onBaseline = true}) => WidgetSpan(
  alignment: onBaseline
      ? PlaceholderAlignment.baseline
      : PlaceholderAlignment.bottom,
  baseline: TextBaseline.alphabetic,
  child: MediaQuery.withNoTextScaling(child: child),
);

/// A comment as it reads: paragraphs at a book's measure, headings, quotes,
/// diagrams, and lines of analysis whose moves float a board under the
/// pointer and, when they follow on from the move the comment is on, go on
/// the board when clicked; the move on the board is marked.
class CommentBlocks extends StatelessWidget {
  const CommentBlocks({
    super.key,
    required this.comment,
    required this.at,
    required this.orientation,
    required this.onHover,
    required this.onLeave,
    required this.from,
    required this.shown,
    required this.onRead,
    this.aside = false,
  });

  /// Whether it is on a move of a side line, whose words are set quieter than
  /// the main line's.
  final bool aside;

  /// The comment as the file has it, tokens and all.
  final String comment;

  /// The position the comment is read from.
  final Fen at;

  final Side orientation;
  final HoverMove onHover;
  final VoidCallback onLeave;

  /// The move the comment belongs to.
  final NodePath from;

  /// The comment line on the board, to mark its move.
  final ValueListenable<CommentLine?> shown;
  final ReadMoves onRead;

  @override
  Widget build(BuildContext context) {
    final blocks = layoutComment(comment, at: at);
    if (blocks.isEmpty) return const SizedBox.shrink();
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: proseMaxWidth),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final block in blocks)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: _block(context, block),
            ),
        ],
      ),
    );
  }

  Widget _block(BuildContext context, CommentBlock block) {
    final scheme = Theme.of(context).colorScheme;
    return switch (block) {
      Paragraph(:final spans) => _paragraph(context, spans),
      Heading(:final text) => Text(
        text,
        style: _prose(context).copyWith(fontWeight: FontWeight.w600),
      ),
      Quote(:final spans) => Container(
        padding: const EdgeInsets.only(left: Space.m),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: scheme.outline, width: 2)),
        ),
        child: _paragraph(context, spans),
      ),
      Diagram(:final fen) => StaticChessboard(
        size: diagramSize,
        orientation: orientation,
        fen: fen.value,
        settings: BoardTheme.of(context).previewSettings,
      ),
    };
  }

  Widget _paragraph(BuildContext context, List<CommentSpan> spans) => Text.rich(
    TextSpan(
      style: _prose(context),
      children: [for (final span in spans) _span(span)],
    ),
  );

  TextStyle _prose(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return aside
        ? sideLineText.copyWith(color: scheme.onSurfaceVariant)
        : readingProseText.copyWith(color: scheme.onSurface);
  }

  /// The comment as part of another text: a note that runs on with the moves
  /// around it ([runsOn]), as it reads there.
  List<InlineSpan> inText(BuildContext context) => [
    for (final (index, block) in layoutComment(comment, at: at).indexed) ...[
      if (index > 0) const TextSpan(text: ' '),
      if (block case Paragraph(:final spans))
        for (final span in spans) _span(span)
      else
        spanOf(_block(context, block), onBaseline: false),
    ],
  ];

  InlineSpan _span(CommentSpan span) => switch (span) {
    Words(:final text) => TextSpan(text: text),
    MoveRun(:final moves, :final fromComment) => TextSpan(
      children: [
        for (final (index, move) in moves.indexed) ...[
          if (index > 0) const TextSpan(text: ' '),
          spanOf(
            _InlineMove(
              move: move,
              from: from,
              shown: shown,
              aside: aside,
              onHover: onHover,
              onLeave: onLeave,
              onTap: fromComment == null
                  ? null
                  : () => onRead(
                      fromComment,
                      fromComment.length - moves.length + index,
                    ),
            ),
          ),
        ],
      ],
    ),
  };
}

/// One move written in the prose: set in the move face, in the accent when
/// it can be read on the board, marked as the move list marks the cursor
/// while it is on the board, and under the pointer a board with the
/// position after it.
class _InlineMove extends StatelessWidget {
  const _InlineMove({
    required this.move,
    required this.from,
    required this.shown,
    required this.aside,
    required this.onHover,
    required this.onLeave,
    required this.onTap,
  });

  final bool aside;
  final PvMove move;
  final NodePath from;
  final ValueListenable<CommentLine?> shown;
  final HoverMove onHover;
  final VoidCallback onLeave;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PreviewRegion(
      onHover: (anchor) => onHover(move, anchor),
      onLeave: onLeave,
      moved: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: moveTokenRadius,
        hoverColor: hoverTint,
        child: ValueListenableBuilder<CommentLine?>(
          valueListenable: shown,
          builder: (context, line, child) => DecoratedBox(
            decoration: BoxDecoration(
              color: line != null && line.shows(from, move) ? cursorTint : null,
              borderRadius: moveTokenRadius,
            ),
            child: child,
          ),
          child: Text(
            move.text,
            style: (aside ? sideLineText : readingProseText).copyWith(
              color: onTap != null
                  ? scheme.primary
                  : aside
                  ? scheme.onSurfaceVariant
                  : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
