import 'package:flutter/material.dart';

import '../../ui/app_icons.dart';
import '../../ui/list_row.dart';
import '../../ui/listening_state.dart';
import '../../ui/longest_fit.dart';
import '../../ui/move_notation.dart';
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../board/line_preview.dart';
import '../board/move_hover.dart';
import '../board/preview_target.dart';
import '../document/document_session.dart';
import 'book_mark.dart';
import 'book_moves.dart';
import 'gap_hunt.dart';
import 'gap_walk.dart' show MissingReply;
import 'repertoire_tree.dart' show TreePlace;
import 'replies.dart';

/// The Replies tab of the reading card: what the opponent plays at the
/// position on the board, how often, and whether the book answers it.
///
/// One row per move, most likely first: the share in a gutter, the move,
/// and a tick when the chapter already plays it, with how much of what the
/// opponent goes on with is answered, so a thin line shows before it is
/// opened. At our own move a column
/// after the move holds what a search said the move is worth, read off the
/// document's `[%score]` tokens, or `not searched` where no run
/// reached it, and is left out where none did; nothing is worked out while
/// browsing. A reply the opponent plays
/// often enough and no chapter of the book answers is a gap and its row says
/// so; the gap Next took the user to is the tinted row. Clicking a row plays
/// the move, which at the opponent's move adds their reply and puts the
/// board on our answer to write. Resting the pointer on a row draws its move
/// on the board ([MoveHover]).
class RepliesPane extends StatefulWidget {
  const RepliesPane({
    super.key,
    required this.session,
    required this.replies,
    required this.gaps,
    required this.book,
    this.onOpenGap,
  });

  final DocumentSession session;
  final Replies replies;

  /// Marks the moves the player's book plays, in this chapter or another.
  final BookMoves book;

  /// The walk the status line counts, and the gap whose row is tinted.
  final GapHunt gaps;

  /// Opens the chapter a gap is in, where it is.
  final ValueChanged<TreePlace>? onOpenGap;

  @override
  State<RepliesPane> createState() => _RepliesPaneState();
}

class _RepliesPaneState extends State<RepliesPane>
    with ListeningState<RepliesPane> {
  late final _hover = MoveHover(
    pointed: () => widget.session.cursor.pointed,
    board: () => widget.session.cursor.boardFen,
  );

  @override
  Listenable listenableOf(RepliesPane widget) => widget.replies;

  /// A row rebuilt or gone from under the pointer never hears it leave, so
  /// what it showed goes whenever the table does.
  @override
  void changed() => _hover.leave();

  @override
  void initState() {
    super.initState();
    widget.book.watch();
  }

  @override
  void didUpdateWidget(RepliesPane old) {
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

  void _play(ReplyRow row) {
    _hover.leave();
    widget.session.playMove(row.uci);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.replies,
        widget.gaps,
        widget.session,
        widget.book,
      ]),
      builder: (context, _) => LinePreviewOverlay(
        preview: _hover.preview,
        orientation: widget.session.orientation,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Status(
              replies: widget.replies,
              gaps: widget.gaps,
              session: widget.session,
              onOpenGap: widget.onOpenGap,
            ),
            Expanded(
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: repliesMaxWidth),
                  child: _body(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget sentence(String words) => Padding(
      padding: const EdgeInsets.all(Space.m),
      child: Text(words, style: text.bodySmall),
    );
    return switch (widget.replies.table) {
      RepliesEmpty() => sentence('Open a chapter to see what they play.'),
      RepliesPending() => const SizedBox.shrink(),
      RepliesFailed(:final reason) => sentence(reason),
      RepliesShown(:final rows, :final ourMove) =>
        rows.isEmpty
            ? sentence('No moves here.')
            : _rows(rows, ourMove: ourMove),
    };
  }

  Widget _rows(List<ReplyRow> rows, {required bool ourMove}) {
    // Known for the rows the last walk went into; a dash says it left one out
    // as too rare. The column keeps its room while the chapter is walked
    // again, so an edit does not move the ticks.
    final walking = widget.gaps.walking;
    final covered =
        !ourMove &&
        (walking || rows.any((row) => row.covered != null && !row.gap));
    // The values a search wrote into the document; the column is left out
    // where none did, rather than saying so on every row.
    final valued = ourMove && rows.any((row) => row.score != null);
    final marked = switch (widget.gaps.highlighted) {
      MissingReply(:final uci) => uci,
      _ => null,
    };
    final session = widget.session;
    final book = widget.book.at(
      session.cursor.fen,
      widget.book.side,
      repertoire: session.source?.repertoire,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(ours: ourMove, covered: covered),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              return _ReplyRow(
                key: ValueKey(row.uci),
                row: row,
                book: book.leadingTo(row.after),
                covered: covered,
                walking: walking,
                marked: row.uci == marked,
                valued: valued,
                onHover: (anchor) => _hover.rest(
                  anchor,
                  from: session.cursor.fen,
                  line: [(uci: row.uci, after: row.after)],
                ),
                onLeave: _hover.leave,
                onTap: () => _play(row),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One line above the rows: how the book does on from the board's position —
/// the share of what they play it answers and the gaps left — then the model and its rating, which goes
/// first where the pane is too narrow for all of it; and at its end the way
/// to the next gap, off while there is none.
class _Status extends StatelessWidget {
  const _Status({
    required this.replies,
    required this.gaps,
    required this.session,
    required this.onOpenGap,
  });

  final Replies replies;
  final GapHunt gaps;
  final DocumentSession session;
  final ValueChanged<TreePlace>? onOpenGap;

  /// How the book does from here, as far as the last walk can say.
  List<String> get _facts {
    // An old walk is not shown as the answer once a new one failed.
    if (gaps.problem != null) return const ['Could not find gaps'];
    final walk = gaps.walk;
    if (gaps.walking && walk == null) return const ['Finding gaps…'];
    // Where the model could not answer, the replies are unknown rather than
    // covered: a model that answered nothing found nothing, and one that
    // missed some positions cannot say how much the chapter covers.
    if (walk == null ||
        (walk.positionsAsked > 0 &&
            walk.positionsUnanswered == walk.positionsAsked)) {
      return const [];
    }
    final here = session.cursor.fen.position;
    if (walk.reachOf(here) == null) {
      // Of a line the opponent hardly lets happen, only that is known.
      return [
        if (walk.book.opens(here) && walk.positionsUnanswered == 0)
          'Under 1 in ${replies.onceIn} games',
      ];
    }
    final covered = walk.coveredAt(here);
    final found = walk.gapsFrom(here).length;
    return [
      if (covered != null) '${_percent(covered)} covered',
      found == 1 ? '1 gap' : '$found gaps',
    ];
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final facts = _facts;
    final all = [...facts, replies.opponent].join(' · ');
    bool narrow(BoxConstraints room) =>
        room.maxWidth < repliesStatusBreak * textScaleOf(context);
    return SizedBox(
      height: repliesStatusHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.m),
        child: LayoutBuilder(
          builder: (context, room) => Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: '$all\n$_coveredTip',
                  child: LongestFit(
                    choices: [
                      all,
                      facts.join(' · '),
                      // The word `Covered` is over the column too.
                      facts.join(' · ').replaceFirst(' covered', ''),
                      if (facts.isNotEmpty)
                        facts.first.replaceFirst(' games', ''),
                    ],
                    style: text.bodySmall,
                  ),
                ),
              ),
              const SizedBox(width: Space.s),
              // Its symbol goes before any of the words beside it do.
              OutlinedButton.icon(
                onPressed: gaps.canNextGap
                    ? () => gaps.nextGap(open: onOpenGap)
                    : null,
                style: narrow(room)
                    ? const ButtonStyle(
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: Space.m),
                        ),
                      )
                    : null,
                icon: narrow(room)
                    ? null
                    : const Icon(AppIcons.skip, size: IconSize.action),
                label: const Text('Next gap'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _coveredTip =
    'Covered is how much of what they play from here your book answers, in '
    'any chapter. Where this chapter has two moves the weaker one counts, '
    'and rare replies are left out.';

/// The column names over the rows, in the rows' own widths.
class _Header extends StatelessWidget {
  const _Header({required this.ours, required this.covered});

  /// The rows are our own candidates, not the opponent's replies.
  final bool ours;

  /// Whether any row says how much of it is covered.
  final bool covered;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    return SizedBox(
      height: explorerHeaderHeight,
      child: Row(
        children: [
          SizedBox(
            width: replyShareWidth * textScaleOf(context),
            child: Text('Played', style: style, textAlign: TextAlign.center),
          ),
          Expanded(
            child: Text(ours ? 'Our move' : 'Their reply', style: style),
          ),
          if (covered)
            Tooltip(
              message: _coveredTip,
              child: Text('Covered', style: style),
            ),
          const SizedBox(width: Space.m),
        ],
      ),
    );
  }
}

class _ReplyRow extends StatelessWidget {
  const _ReplyRow({
    super.key,
    required this.row,
    required this.book,
    required this.covered,
    required this.walking,
    required this.marked,
    required this.valued,
    required this.onHover,
    required this.onLeave,
    required this.onTap,
  });

  final ReplyRow row;

  /// The move as the player's book has it, null when it does not play it.
  final BookMove? book;

  /// Whether the table says how much of a reply is covered.
  final bool covered;

  /// The chapter is being walked: what is not known yet is not said to be
  /// left out.
  final bool walking;

  /// This is the gap Next took the user to.
  final bool marked;

  /// Whether the row has a column for the value a search wrote.
  final bool valued;
  final ValueChanged<Rect> onHover;
  final VoidCallback onLeave;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: marked ? scheme.secondaryContainer : Colors.transparent,
      child: PreviewTarget(
        onHover: onHover,
        onLeave: onLeave,
        onTap: onTap,
        child: RowLine(
          child: SizedBox(
            height: replyRowHeight,
            child: Row(
              children: [
                SizedBox(
                  width: replyShareWidth * textScaleOf(context),
                  child: Text(
                    _percent(row.share),
                    textAlign: TextAlign.center,
                    style: monoText.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                if (row.elsewhere != null)
                  Expanded(child: _named(context))
                else ...[
                  Expanded(child: _move(context)),
                  if (valued) _score(theme),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _mark(context),
                    ),
                  ),
                ],
                const SizedBox(width: Space.m),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _move(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Text.rich(
      TextSpan(
        children: [
          if (row.label.isNotEmpty)
            TextSpan(
              text: '${row.label} ',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          TextSpan(text: displaySan(context, row.san)),
        ],
      ),
      style: monoText.copyWith(color: scheme.onSurface),
    );
  }

  /// The move and the chapter that answers it, whose name has all the room
  /// the move leaves.
  Widget _named(BuildContext context) => LayoutBuilder(
    builder: (context, room) => Row(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: room.maxWidth / 2),
          child: _move(context),
        ),
        const SizedBox(width: Space.s),
        Expanded(
          child: Align(alignment: Alignment.centerRight, child: _mark(context)),
        ),
      ],
    ),
  );

  /// What a search made of the move, or that none reached it.
  Widget _score(ThemeData theme) {
    final value = row.score;
    return Padding(
      padding: const EdgeInsets.only(right: Space.m),
      child: Text(
        value == null ? 'not searched' : 'scores $value',
        style: theme.textTheme.labelSmall,
      ),
    );
  }

  /// The name of the chapter that answers a reply this one does not, or a
  /// tick for any other move the player's book plays, and at their turn how
  /// much of what comes after it is answered; the word for a reply nothing
  /// answers. Nothing for the rest.
  Widget _mark(BuildContext context) {
    final theme = Theme.of(context);
    final book = this.book;
    final Widget mark;
    if (row.elsewhere case final chapter?) {
      mark = Tooltip(
        message: switch (row.by) {
          final move? => '${displaySan(context, move)} comes to $chapter',
          null => book == null ? chapter : BookMark(book).tip,
        },
        child: Text(
          chapter,
          style: theme.textTheme.labelSmall,
          overflow: TextOverflow.ellipsis,
        ),
      );
    } else if (book != null) {
      mark = BookMark(book);
    } else if (row.inRepertoire) {
      mark = Icon(
        AppIcons.tick,
        size: IconSize.menu,
        color: theme.colorScheme.onSurfaceVariant,
      );
    } else if (row.gap) {
      return Text('gap', style: theme.textTheme.labelSmall);
    } else {
      return const SizedBox.shrink();
    }
    if (!covered) return mark;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: mark),
        SizedBox(
          width: replyCoveredWidth * textScaleOf(context),
          child: Text(
            switch (row.covered) {
              final part? => _percent(part),
              null => walking ? '' : '–',
            },
            textAlign: TextAlign.right,
            style: monoText.copyWith(color: theme.colorScheme.onSurface),
          ),
        ),
      ],
    );
  }
}

/// `31%`, or `<1%` for a share the chapter plays but the model barely does.
String _percent(double share) {
  final percent = (share * 100).round();
  return percent < 1 && share > 0 ? '<1%' : '$percent%';
}
