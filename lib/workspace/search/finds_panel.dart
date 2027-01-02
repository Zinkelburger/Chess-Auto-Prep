import 'dart:async';

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show Move, Side;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/generation/finds.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/tree_edit.dart' show positionOf;
import '../../storage/chapter_files.dart';
import '../../storage/finds_store.dart';
import '../../ui/app_icons.dart';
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
import '../../ui/text_scale.dart';
import '../../ui/theme.dart';
import '../../ui/toggle_chip.dart';
import '../../ui/tool_button.dart';
import '../document/document_session.dart';
import 'find_tree.dart';
import 'finds.dart';
import 'score_text.dart';

/// The Traps column: the positions the searches have pointed out, in the
/// column a mode keeps its own list in. Each is drawn on a small board with
/// the move it is about and what that costs, under the moves its line shares
/// with others ([findTree]).
///
/// Clicking a row puts its line on an analysis board at the position, so
/// the board, the move list and the engine all read it as they would any
/// line, and it can be played on, edited or saved. ↑ and ↓ walk the rows
/// the same way. `Add` puts the line into the chapter instead ([onAdd]).
///
/// With a chapter open, `This chapter` narrows the list to the finds whose
/// move is played from one of the chapter's positions: what comes up in it.
/// It starts on where the chapter has any. A board opened from there keeps the
/// chapter's list; any other board that is no chapter shows every find, with
/// no `This chapter`. The traps of one move ([Finds.focus]) are listed as they
/// are, wherever they come up.
class FindsPanel extends StatefulWidget {
  const FindsPanel({
    super.key,
    required this.finds,
    required this.onOpen,
    this.session,
    this.onAdd,
    this.onTrain,
    this.onBack,
    this.backTo,
    this.paged = false,
    this.concealed = false,
  });

  final Finds finds;

  /// The document on the board, whose chapter `This chapter` narrows to.
  final DocumentSession? session;

  /// Puts the find's line on the board at its position.
  final ValueChanged<KeptFind> onOpen;

  /// Adds the lines of these to the chapter: null where there is none.
  final ValueChanged<List<KeptFind>>? onAdd;

  /// Trains a trap's line: offered on traps the chapter could hold.
  final ValueChanged<KeptFind>? onTrain;

  /// Puts back what the Traps are in place of.
  final VoidCallback? onBack;

  /// The repertoire [onBack] goes to, while the board has a line looked at
  /// from it.
  final String? backTo;

  /// Whether the list is a page of its column, whose tab names it already.
  final bool paged;

  /// Whether a lesson has the board: the rows are moves it may be asking.
  final bool concealed;

  @override
  State<FindsPanel> createState() => _FindsPanelState();
}

/// A chapter as it was last read for the list: which positions it holds, and
/// whose line can be added to it.
typedef _ChapterRead = ({
  ChapterRef source,
  GameTree tree,
  Side side,
  Set<String> positions,
});

class _FindsPanelState extends State<FindsPanel>
    with ListeningState<FindsPanel> {
  /// Whether only the chapter's finds are listed, while one is open, as the
  /// user chose it; until then they are where it has any, so what a search
  /// just found past the chapter's lines is never an empty list.
  bool? _chosen;

  /// What [_chosen] comes to for the chapter on the board.
  bool _thisChapter = true;

  /// The chapter and the kinds [_thisChapter] was last worked out for.
  (ChapterRef?, FindGroup)? _workedOut;

  _ChapterRead? _read;

  /// [_narrows] as last shown.
  bool _narrowed = false;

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
    super.dispose();
  }

  /// Follows the open chapter: a file's tree, never the analysis board a
  /// find was opened on, which would narrow the list to that one line.
  void _narrow() {
    final chapter = widget.session?.chapter;
    final source = widget.session?.source;
    if (source != null && chapter != null && chapter.tree != _read?.tree) {
      _read = (
        source: source,
        tree: chapter.tree,
        side: chapter.side,
        positions: _positionsOf(chapter.tree),
      );
      // What is in the chapter already is said on its row.
      if (mounted) setState(() {});
    }
    final narrows = _narrows;
    final what = (_read?.source, widget.finds.group);
    final here =
        _chosen ??
        (!narrows ||
            widget.finds.all.isEmpty ||
            // A line added to the chapter from the whole list leaves it whole.
            (_thisChapter || _workedOut != what) &&
                widget.finds.anyWithin(_read!.positions));
    _workedOut = what;
    if ((narrows != _narrowed || here != _thisChapter) && mounted) {
      setState(() {
        _narrowed = narrows;
        _thisChapter = here;
      });
    }
    widget.finds.within(narrows && here ? _read!.positions : null);
  }

  /// Whether `This chapter` applies to the board: a chapter was read, and
  /// the board is it or a line looked at from it.
  bool get _narrows {
    final session = widget.session;
    return _read != null &&
        (session?.source != null || session?.lookedAt?.from == _read!.source);
  }

  void _showThisChapter(bool on) {
    _chosen = on;
    _narrow();
  }

  /// Whether [kept] could be a line of the chapter: for its side, from where
  /// it starts. A chapter not read since the app started is asked when it is.
  bool _belongs(KeptFind kept) => switch (_read) {
    final read? when _narrows =>
      read.side == kept.side &&
          read.tree.rootFen.position == kept.rootFen.position,
    _ => true,
  };

  bool _isIn(KeptFind kept) =>
      _narrows && _read!.positions.contains(kept.find.fen.position);

  @override
  Widget build(BuildContext context) {
    final finds = widget.finds;
    return ListenableBuilder(
      listenable: finds,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.paged)
            SizedBox(
              height: widget.backTo == null ? null : paneTabHeight,
              child: PaneHeader('Traps', leading: _back()),
            ),
          if (widget.paged || _narrows || finds.focus != null) _scope(finds),
          if (finds.focus == null) _Kinds(finds: finds),
          _countLine(finds),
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
          const Divider(height: 1),
          Expanded(
            child: widget.concealed
                ? const ListMessage('Hidden while training')
                : _list(context, finds),
          ),
        ],
      ),
    );
  }

  /// Which of the finds are listed: one move's, or the chapter's. The page tab
  /// a chapter has over this stands as high as the name a line looked at has
  /// ([paneTabHeight]), so going from one to the other moves no row under the pointer.
  Widget _scope(Finds finds) => SizedBox(
    height: columnLineHeight,
    child: Row(
      children: [
        (widget.paged ? _back() : null) ?? const SizedBox(width: Space.m),
        if (finds.focus case (:final label, finds: _)?) ...[
          Expanded(
            child: Text(
              'After ${displaySan(context, label)}',
              style: Theme.of(context).textTheme.titleSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ColumnButton(
            icon: AppIcons.close,
            tooltip: 'Show the traps of every search',
            onPressed: finds.showEvery,
          ),
          const SizedBox(width: Space.xs),
        ] else if (_narrows)
          ToggleChip(
            label: 'This chapter',
            selected: _thisChapter,
            onSelected: _showThisChapter,
          ),
      ],
    ),
  );

  /// The arrow back to the list, or from a line looked at the way back to the
  /// repertoire by its name.
  Widget? _back() {
    final back = widget.onBack;
    if (back == null) return null;
    final to = widget.backTo;
    if (to == null) {
      return ToolButton(
        icon: AppIcons.back,
        tooltip: 'Back to the list',
        onPressed: back,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.s),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: findsBackWidth),
        child: Tooltip(
          message: 'Back to $to, where you left it',
          child: OutlinedButton.icon(
            style: rowButtonStyle,
            onPressed: back,
            icon: const Icon(AppIcons.back, size: IconSize.menu),
            label: Text(to, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ),
    );
  }

  /// How many are listed, and at the line's end what is done to the one that
  /// is open and to all of them. As high without either, so no row moves.
  Widget _countLine(Finds finds) {
    final shown = finds.shown;
    final reading = finds.recorded is FindsReading;
    final open = widget.concealed
        ? null
        : shown.where((kept) => kept.id == finds.selected).firstOrNull;
    final train = widget.onTrain;
    final add = widget.onAdd;
    final addable = add == null || widget.concealed
        ? const <KeptFind>[]
        : [
            for (final kept in shown)
              if (_belongs(kept) && !_isIn(kept)) kept,
          ];
    return CountLine(
      reading
          ? 'Reading the last search…'
          : '${shown.length} ${_noun(finds.group, shown.length)}',
      action: SizedBox(
        height: columnButtonSize,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            if (open != null && train != null && _trains(open))
              ColumnAction(
                label: 'Train',
                tooltip: 'Train this line',
                onPressed: () => train(open),
              ),
            if (addable.length > 1)
              ColumnAction(
                label: 'Add all',
                tooltip: 'Add these ${addable.length} lines to the chapter',
                onPressed: () => add!(addable),
              ),
          ],
        ),
      ),
    );
  }

  /// A trap is trained in the chapter, which has to be one it belongs in.
  bool _trains(KeptFind kept) =>
      kept.find.kind == FindKind.trap && _belongs(kept);

  static String _noun(FindGroup group, int count) => switch (group) {
    FindGroup.traps => count == 1 ? 'trap' : 'traps',
    FindGroup.onlyMoves => count == 1 ? 'only move' : 'only moves',
    FindGroup.practical => count == 1 ? 'practical move' : 'practical moves',
  };

  Widget _list(BuildContext context, Finds finds) {
    final rows = finds.rows;
    if (rows.isEmpty) {
      final others = finds.ofGroup.length;
      return ListMessage(
        finds.all.isEmpty
            ? 'What a search from the Expectimax tab finds is listed here.'
            : finds.narrowed && finds.focus == null
            ? 'None in this chapter.'
            : 'None found.',
        action: finds.narrowed && finds.focus == null && others > 0
            ? OutlinedButton(
                onPressed: () => _showThisChapter(false),
                child: Text('Show all $others'),
              )
            : null,
      );
    }
    // Which side a find is for is news only where the list mixes them.
    final shown = finds.shown;
    final mixed = shown.any((kept) => kept.side != shown.first.side);
    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (context, at) => switch (rows[at]) {
        final FindHeading heading => _HeadingRow(
          key: ValueKey(heading.id),
          heading: heading,
          onTap: () => finds.fold(heading),
        ),
        final FindEntry entry && FindEntry(:final kept) => _FindRow(
          key: ValueKey(kept.id),
          entry: entry,
          saysSide: mixed,
          open: finds.selected == kept.id,
          onOpen: () => widget.onOpen(kept),
          onRemove: () => finds.remove(kept.id),
          onAdd: widget.onAdd == null || !_belongs(kept)
              ? null
              : () => widget.onAdd!([kept]),
          added: _isIn(kept),
          onTrain: widget.onTrain == null || !_trains(kept)
              ? null
              : () => widget.onTrain!(kept),
        ),
      },
    );
  }
}

/// Which kinds are listed.
class _Kinds extends StatelessWidget {
  const _Kinds({required this.finds});

  final Finds finds;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Space.m),
    child: Segments<FindGroup>(
      segments: [
        for (final group in FindGroup.values)
          ButtonSegment(
            value: group,
            label: Text(group.label),
            tooltip: switch (group) {
              FindGroup.traps => 'A likely reply that loses',
              FindGroup.onlyMoves => 'One move holds and the rest lose',
              FindGroup.practical =>
                'Not the engine\'s best, but scores more against players',
            },
          ),
      ],
      selected: finds.group,
      narrow: true,
      onChanged: finds.show,
    ),
  );
}

/// How far a row stands in under each heading over it.
const _step = Space.s;

/// The moves the lines under it share, folded and opened by a click. As tall
/// as they need: which line it is stands at their end.
class _HeadingRow extends StatelessWidget {
  const _HeadingRow({super.key, required this.heading, required this.onTap});

  final FindHeading heading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final moves = displaySan(context, heading.moves);
    return Semantics(
      expanded: heading.open,
      child: ListRow(
        height: null,
        onTap: onTap,
        padding: EdgeInsets.fromLTRB(
          Space.xs + heading.depth * _step,
          Space.s,
          Space.m,
          Space.s,
        ),
        child: Row(
          children: [
            Icon(
              heading.open ? AppIcons.expanded : AppIcons.collapsed,
              size: IconSize.menu,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: Space.xs),
            Expanded(
              child: Text(
                moves,
                style: monoText.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: Space.s),
            Text(
              '${heading.count}',
              style: monoText.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// One find: its position, the move it is about, what that costs and what the
/// engine says after it, and the way into the chapter.
class _FindRow extends StatelessWidget {
  const _FindRow({
    super.key,
    required this.entry,
    required this.saysSide,
    required this.open,
    required this.onOpen,
    required this.onRemove,
    required this.added,
    this.onAdd,
    this.onTrain,
  });

  final FindEntry entry;

  /// Whether the row says the side the find is for.
  final bool saysSide;

  /// Whether its line is the one on the board.
  final bool open;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  /// Whether the chapter holds the position already.
  final bool added;
  final VoidCallback? onAdd;
  final VoidCallback? onTrain;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.labelSmall;
    final kept = entry.kept;
    final find = kept.find;
    final board = findBoardSize * textScaleOf(context);
    return ListRow(
      selected: open,
      onTap: onOpen,
      height: null,
      padding: EdgeInsets.fromLTRB(
        Space.xs + entry.depth * _step,
        Space.s,
        Space.s,
        Space.s,
      ),
      menu: [
        if (onTrain case final train?) rowAction('Train this line', train),
        rowAction(
          'Copy FEN',
          () =>
              unawaited(Clipboard.setData(ClipboardData(text: find.fen.value))),
        ),
        rowAction('Remove', onRemove),
      ],
      child: Row(
        children: [
          // A position kept wrong leaves its board out, not the list.
          SizedBox.square(
            dimension: board,
            child: positionOf(find.fen) == null
                ? null
                : StaticChessboard(
                    size: board,
                    orientation: kept.side,
                    fen: find.fen.value,
                    lastMove: switch (_lastMove(kept)) {
                      final uci? => Move.parse(uci),
                      null => null,
                    },
                    settings: BoardTheme.of(context).previewSettings,
                  ),
          ),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: displaySan(context, wholeLine(kept)),
                  child: Text(
                    displaySan(context, keyMoveText(kept, from: entry.from)),
                    style: monoText,
                  ),
                ),
                Text(findStake(find), style: small),
                Row(
                  children: [
                    Expanded(
                      child: Tooltip(
                        message:
                            'The engine\'s evaluation of the position, from '
                            'White\'s side. Reached ${findReach(find.reach)}.',
                        child: Text(
                          [
                            engineText(
                              kept.side == Side.white
                                  ? find.evalCp
                                  : -find.evalCp,
                            ),
                            if (saysSide)
                              kept.side == Side.white ? 'White' : 'Black',
                          ].join(' · '),
                          style: monoText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    _add(small),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _add(TextStyle? style) {
    if (added) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.s,
          vertical: Space.xs,
        ),
        child: Text('Added', style: style),
      );
    }
    return switch (onAdd) {
      final add? => Tooltip(
        message: 'Add this line to the chapter',
        child: OutlinedButton(
          style: rowButtonStyle,
          onPressed: add,
          child: const Text('Add'),
        ),
      ),
      null => const SizedBox.shrink(),
    };
  }
}

String kindName(FindKind kind) => switch (kind) {
  FindKind.trap => 'Trap',
  FindKind.onlyMove => 'Only move',
  FindKind.theirOnlyMove => 'Their only move',
  FindKind.practical => 'Practical',
};

/// The most moves a row says of its line.
const _rowMoves = 5;

/// The move the find is about, a blunder marked `?` and an only move `!`, with
/// the moves to it that the headings over its row leave out: all but their
/// first [from]. Where nothing stands over it, the two before it.
String keyMoveText(KeptFind kept, {int from = 0}) {
  final Find(:sans, :keyPly, :kind) = kept.find;
  if (keyPly >= sans.length) return '';
  final mark = switch (kind) {
    FindKind.trap => '?',
    FindKind.onlyMove || FindKind.theirOnlyMove => '!',
    FindKind.practical => '',
  };
  final least = keyPly + 1 - (from == 0 ? 3 : _rowMoves);
  final first = from > least ? from : least;
  final words = lineWords(
    kept.rootFen,
    sans,
    first < 0 ? 0 : first,
    keyPly + 1,
  );
  return '$words$mark';
}

/// The whole line of [kept], numbered, with what follows its position.
String wholeLine(KeptFind kept) =>
    lineWords(kept.rootFen, kept.find.sans, 0, kept.find.sans.length);

/// What is at stake at a find.
///
/// Example: `Played 38%, loses 1.0`.
String findStake(Find find) {
  final pawns = (find.lossCp / 100).toStringAsFixed(1);
  final percent = '${(find.share * 100).round()}%';
  return switch (find.kind) {
    FindKind.trap => 'Played $percent, loses $pawns',
    FindKind.onlyMove => 'The rest lose $pawns',
    FindKind.theirOnlyMove => 'Found $percent, the rest lose $pawns',
    FindKind.practical => 'Gives up $pawns, scores more',
  };
}

/// How often a game from where the search started gets to a find.
String findReach(double reach) {
  if (reach >= 0.995) return 'in every game';
  final onceIn = reach <= 0 ? 0 : (1 / reach).round();
  return onceIn < 1 || onceIn > 9999 ? 'rarely' : 'in 1 game of $onceIn';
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
