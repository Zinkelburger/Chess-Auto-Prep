import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../chess/generation/finds.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/tree_edit.dart' show positionOf;
import '../../storage/finds_store.dart';
import '../../ui/app_icons.dart';
import '../../ui/choice_field.dart';
import '../../ui/column_top.dart';
import '../../ui/list_message.dart';
import '../../ui/list_row.dart';
import '../../ui/list_sizes.dart';
import '../../ui/listening_state.dart';
import '../../ui/menu_entry.dart';
import '../../ui/move_notation.dart';
import '../../ui/pane_header.dart';
import '../../ui/problem_line.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../ui/tool_button.dart';
import '../board/line_preview.dart';
import '../board/preview_target.dart';
import '../document/document_session.dart';
import 'finds.dart';

/// The Positions column: everything the searches have pointed out, one row
/// a position, in the column a mode keeps its own list in.
///
/// Clicking a row puts its line on an analysis board at the position, so
/// the board, the move list and the engine all read it as they would any
/// line, and it can be played on, edited or saved. ↑ and ↓ walk the rows
/// the same way. Resting on a row floats the position beside it.
///
/// With a chapter open, `This chapter` narrows the list to the finds whose
/// move is played from one of the chapter's positions: what comes up in it.
/// It starts on where the chapter has any.
/// An analysis board opened from a find keeps the chapter's list; any other
/// board that is no chapter shows every find, with no `This chapter`.
class FindsPanel extends StatefulWidget {
  const FindsPanel({
    super.key,
    required this.finds,
    required this.onOpen,
    this.session,
    this.onTrain,
    this.onBack,
    this.concealed = false,
  });

  final Finds finds;

  /// The document on the board, whose chapter `This chapter` narrows to.
  final DocumentSession? session;

  /// Puts the find's line on the board at its position.
  final ValueChanged<KeptFind> onOpen;

  /// Trains a trap's line: offered on trap rows only.
  final ValueChanged<KeptFind>? onTrain;

  /// Puts the mode's own list back where the Positions are.
  final VoidCallback? onBack;

  /// Whether a lesson has the board: the rows are moves it may be asking.
  final bool concealed;

  @override
  State<FindsPanel> createState() => _FindsPanelState();
}

class _FindsPanelState extends State<FindsPanel>
    with ListeningState<FindsPanel> {
  final _preview = HoverPreview<LinePreview>();
  Side _previewSide = Side.white;

  /// Whether only the chapter's finds are listed, while one is open, as the
  /// user chose it; until then they are where it has any, so what a search
  /// just found past the chapter's lines is never an empty list.
  bool? _chosen;

  /// What [_chosen] comes to for the chapter on the board.
  bool _thisChapter = true;

  /// The chapter last read for its positions, and what they were.
  GameTree? _readTree;
  Set<String>? _chapterPositions;

  /// While the state moves to a rebuilt widget's session: that is mid-frame,
  /// and [didUpdateWidget] narrows after it.
  bool _following = false;

  @override
  Listenable listenableOf(FindsPanel widget) =>
      Listenable.merge([widget.session, widget.finds]);

  @override
  void changed() {
    if (!_following) _narrow();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.finds.load();
      _narrow();
    });
  }

  @override
  void didUpdateWidget(FindsPanel old) {
    _following = true;
    super.didUpdateWidget(old);
    _following = false;
    if (old.finds != widget.finds) {
      final gone = old.finds;
      WidgetsBinding.instance.addPostFrameCallback((_) => gone.within(null));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.finds.load();
        _narrow();
      });
    }
    // The list is built under this: telling its owner now would rebuild the
    // other views of it in the middle of the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _narrow();
    });
  }

  @override
  void dispose() {
    final finds = widget.finds;
    WidgetsBinding.instance.addPostFrameCallback((_) => finds.within(null));
    _preview.dispose();
    super.dispose();
  }

  /// Follows the open chapter: a file's tree, never the analysis board a
  /// find was opened on, which would narrow the list to that one line. A
  /// board that is neither a chapter nor a find's line has no chapter to
  /// narrow to: what was searched there is in no chapter yet.
  void _narrow() {
    final session = widget.session;
    final tree = session?.tree;
    if (session != null && session.source != null && tree != _readTree) {
      _readTree = tree;
      _chapterPositions = tree == null ? null : _positionsOf(tree);
    }
    final narrows = _narrows;
    final here =
        _chosen ??
        (!narrows ||
            widget.finds.all.isEmpty ||
            widget.finds.anyWithin(_chapterPositions!));
    if ((narrows != _narrowed || here != _thisChapter) && mounted) {
      setState(() {
        _narrowed = narrows;
        _thisChapter = here;
      });
    }
    widget.finds.within(narrows && here ? _chapterPositions : null);
  }

  /// Whether `This chapter` applies to the board: a chapter was read, and
  /// the board is it or the line of the find last opened from the list.
  bool get _narrows {
    if (_chapterPositions == null) return false;
    final session = widget.session;
    if (session?.source != null) return true;
    final tree = session?.tree;
    final selected = widget.finds.selected;
    if (tree == null || selected == null) return false;
    final opened = widget.finds.all
        .where((kept) => kept.id == selected)
        .firstOrNull;
    if (opened == null) return false;
    if (tree != _boardTree) {
      _boardTree = tree;
      _boardPositions = _positionsOf(tree);
    }
    return _boardPositions!.contains(opened.find.fen.position);
  }

  /// [_narrows] as last shown.
  bool _narrowed = false;

  /// The board's own tree, when it is no chapter, and its positions.
  GameTree? _boardTree;
  Set<String>? _boardPositions;

  void _showThisChapter(bool on) {
    _chosen = on;
    _narrow();
  }

  void _hover(KeptFind kept, Rect anchor) {
    _preview.rest(() {
      final last = _lastMove(kept);
      if (last == null) return null;
      setState(() => _previewSide = kept.side);
      return LinePreview(fen: kept.find.fen, lastMove: last, anchor: anchor);
    });
  }

  void _leave() {
    _preview.leave();
  }

  void _open(KeptFind kept) {
    _leave();
    widget.onOpen(kept);
  }

  @override
  Widget build(BuildContext context) {
    final finds = widget.finds;
    return LinePreviewOverlay(
      preview: _preview,
      orientation: _previewSide,
      child: ListenableBuilder(
        listenable: finds,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PaneHeader(
              'Positions',
              leading: switch (widget.onBack) {
                final back? => ToolButton(
                  icon: AppIcons.back,
                  tooltip: 'Back to the list',
                  onPressed: back,
                ),
                null => null,
              },
              actions: [
                // Beside the way back the row is tight: the chip gives way
                // before the row overflows.
                if (_narrows)
                  Flexible(
                    child: ToggleChip(
                      label: 'This chapter',
                      selected: _thisChapter,
                      onSelected: _showThisChapter,
                    ),
                  ),
              ],
            ),
            _Order(finds: finds),
            _Kinds(finds: finds),
            _CountLine(
              finds: finds,
              onTrain: widget.onTrain,
              open: widget.concealed
                  ? null
                  : finds.shown
                        .where((kept) => kept.id == finds.selected)
                        .firstOrNull,
            ),
            if (finds.canRetry)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: ProblemLine(
                  'Could not save the positions.',
                  action: OutlinedButton(
                    onPressed: () => unawaited(finds.retry()),
                    child: const Text('Retry save'),
                  ),
                ),
              ),
            Expanded(
              child: widget.concealed
                  ? const ListMessage('Hidden while training')
                  : _list(context, finds),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list(BuildContext context, Finds finds) {
    final shown = finds.shown;
    if (shown.isEmpty) {
      return ListMessage(
        finds.all.isEmpty
            ? 'What a search from the Expectimax tab finds is listed here.'
            : finds.narrowed
            ? 'None in this chapter.'
            : 'None of these kinds.',
      );
    }
    // Which side a find is for is news only where the list mixes them.
    final mixed = shown.any((kept) => kept.side != shown.first.side);
    return ListView.builder(
      itemCount: shown.length,
      itemExtent: rowExtent(context, twoLineRowHeight),
      itemBuilder: (context, at) {
        final kept = shown[at];
        return _FindRow(
          key: ValueKey(kept.id),
          kept: kept,
          saysSide: mixed,
          open: finds.selected == kept.id,
          onOpen: () => _open(kept),
          onRemove: () => finds.remove(kept.id),
          onTrain: widget.onTrain == null || kept.find.kind != FindKind.trap
              ? null
              : () => widget.onTrain!(kept),
          onHover: (anchor) => _hover(kept, anchor),
          onLeave: _leave,
        );
      },
    );
  }
}

class _Order extends StatelessWidget {
  const _Order({required this.finds});

  final Finds finds;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
    child: Segments<FindOrder>(
      segments: const [
        ButtonSegment(
          value: FindOrder.worth,
          label: Text('Top'),
          tooltip: 'How often it comes up times how much it matters',
        ),
        ButtonSegment(
          value: FindOrder.reach,
          label: Text('Often'),
          tooltip: 'How often a game gets there',
        ),
        ButtonSegment(
          value: FindOrder.newest,
          label: Text('New'),
          tooltip: 'The last found first',
        ),
      ],
      selected: finds.order,
      narrow: true,
      onChanged: (picked) => finds.sortBy(picked),
    ),
  );
}

/// Which kind is shown: every kind, or one, typed or picked.
class _Kinds extends StatelessWidget {
  const _Kinds({required this.finds});

  final Finds finds;

  static const _all = 'Every kind';

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
    child: ChoiceField(
      text: switch (finds.kind) {
        null => _all,
        final kind => kindName(kind),
      },
      options: [_all, for (final kind in FindKind.values) kindName(kind)],
      hint: 'Kind',
      onChanged: (typed) {
        if (typed == _all) return finds.show(null);
        for (final kind in FindKind.values) {
          if (kindName(kind) == typed) return finds.show(kind);
        }
      },
    ),
  );
}

/// How many are listed, and at the line's end what is done to the one that is
/// [open]. As high without one, so opening the first moves no row.
class _CountLine extends StatelessWidget {
  const _CountLine({required this.finds, this.open, this.onTrain});

  final Finds finds;
  final KeptFind? open;
  final ValueChanged<KeptFind>? onTrain;

  @override
  Widget build(BuildContext context) {
    final shown = finds.shown.length;
    final all = finds.all.length;
    final count = shown == all
        ? _positions(all)
        : '$shown of ${_positions(all)}';
    final last = switch (finds.recorded) {
      FindsReading() => ' · reading the last search…',
      FindsKept(:final count) => ' · last search found $count',
      FindsUnsaved() => ' · search positions not saved',
      null => '',
    };
    final open = this.open;
    return CountLine(
      '$count$last',
      action: SizedBox(
        height: columnButtonSize,
        child: open == null ? null : _done(open),
      ),
    );
  }

  Widget _done(KeptFind open) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (onTrain case final train? when open.find.kind == FindKind.trap)
        ColumnAction(
          label: 'Train',
          tooltip: 'Train this line',
          onPressed: () => train(open),
        ),
      ColumnButton(
        icon: AppIcons.delete,
        tooltip: 'Remove this position',
        onPressed: () => finds.remove(open.id),
      ),
    ],
  );

  static String _positions(int n) => n == 1 ? '1 position' : '$n positions';
}

/// One find: what it is and the move it is about, then the numbers that
/// make it worth a look.
class _FindRow extends StatelessWidget {
  const _FindRow({
    super.key,
    required this.kept,
    required this.saysSide,
    required this.open,
    required this.onOpen,
    required this.onRemove,
    this.onTrain,
    required this.onHover,
    required this.onLeave,
  });

  final KeptFind kept;

  /// Whether the row says the side the find is for.
  final bool saysSide;

  /// Whether its line is the one on the board.
  final bool open;
  final VoidCallback onOpen;
  final VoidCallback onRemove;
  final VoidCallback? onTrain;
  final ValueChanged<Rect> onHover;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final find = kept.find;
    return PreviewRegion(
      onHover: onHover,
      onLeave: onLeave,
      child: ListRow(
        selected: open,
        onTap: onOpen,
        height: null,
        menu: [
          if (onTrain case final train?) rowAction('Train this line', train),
          rowAction('Remove', onRemove),
        ],
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: displaySan(context, keyMoveText(kept)),
                    style: monoText.copyWith(color: scheme.onSurface),
                  ),
                  TextSpan(
                    text: [
                      '  ${kindName(find.kind)}',
                      if (saysSide)
                        kept.side == Side.white ? 'as White' : 'as Black',
                    ].join(' '),
                  ),
                ],
              ),
              style: theme.textTheme.bodyMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              findNumbers(kept),
              style: theme.textTheme.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

String kindName(FindKind kind) => switch (kind) {
  FindKind.trap => 'Trap',
  FindKind.onlyMove => 'Only move',
  FindKind.theirOnlyMove => 'Their only move',
  FindKind.practical => 'Practical',
};

/// The move the find is about and the one before it, numbered — so two
/// finds of the same move in different lines read apart — a blunder marked
/// `?` and an only move `!`.
String keyMoveText(KeptFind kept) {
  final find = kept.find;
  final key = find.keyPly;
  if (key >= find.sans.length) return '';
  final mark = switch (find.kind) {
    FindKind.trap => '?',
    FindKind.onlyMove || FindKind.theirOnlyMove => '!',
    FindKind.practical => '',
  };
  final (number, black) = _moveNumber(kept.rootFen, key);
  final san = '${find.sans[key]}$mark';
  if (key == 0) return black ? '$number…$san' : '$number.$san';
  final (before, _) = _moveNumber(kept.rootFen, key - 1);
  final previous = find.sans[key - 1];
  return black ? '$before.$previous $san' : '$before…$previous $number.$san';
}

/// The numbers under a find: how often it comes up and what is at stake.
String findNumbers(KeptFind kept) {
  final find = kept.find;
  final pawns = (find.lossCp / 100).toStringAsFixed(1);
  final percent = '${(find.share * 100).round()}%';
  final stake = switch (find.kind) {
    FindKind.trap => 'played $percent, loses $pawns',
    FindKind.onlyMove => 'the rest lose $pawns',
    FindKind.theirOnlyMove => 'found $percent, the rest lose $pawns',
    FindKind.practical => 'gives up $pawns, scores more',
  };
  return '$stake · ${_reach(find.reach)}';
}

/// How often a game from where the search started gets there.
String _reach(double reach) {
  if (reach >= 0.995) return 'always';
  final onceIn = reach <= 0 ? 0 : (1 / reach).round();
  return onceIn < 1 || onceIn > 9999 ? 'rarely' : '1 in $onceIn';
}

/// The number of the move [ply] half-moves after [root], and whether it is
/// Black's.
(int, bool) _moveNumber(Fen root, int ply) {
  final offset = ply + (root.whiteToMove ? 0 : 1);
  return (root.fullMove + offset ~/ 2, offset.isOdd);
}

/// The last move to the find's position as UCI, for the floated board's
/// highlight; null when the line cannot be played from its root.
String? _lastMove(KeptFind kept) {
  var position = positionOf(kept.rootFen);
  if (position == null || kept.find.ply == 0) return null;
  String? uci;
  for (final san in kept.find.sans.take(kept.find.ply)) {
    final move = position!.parseSan(san);
    if (move == null) return null;
    uci = move.uci;
    position = position.play(move);
  }
  return uci;
}

/// Every position [tree] holds, its root's included, as four FEN fields.
Set<String> _positionsOf(GameTree tree) {
  final positions = {tree.rootFen.position};
  void walk(List<MoveNode> nodes) {
    for (final node in nodes) {
      positions.add(node.fen.position);
      walk(node.children);
    }
  }

  walk(tree.children);
  return positions;
}
