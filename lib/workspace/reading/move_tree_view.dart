import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/board_shapes.dart';
import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_review.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/move_label.dart';
import '../../chess/pgn/move_text.dart';
import '../../chess/pgn/study.dart';
import '../../ui/action_context_menu.dart';
import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/listening_state.dart';
import '../../ui/move_notation.dart';
import '../../ui/selection.dart';
import '../../ui/theme.dart';
import '../board/line_preview.dart';
import '../document/chapter_commands.dart';
import '../document/document_session.dart';
import '../review/game_review_pane.dart' show markColor;
import 'comment_blocks.dart';
import 'move_blocks.dart';
import 'move_list.dart';

/// The move list, read like a book: the main line as running text, each
/// comment as a paragraph of its own under the move it is on, each
/// variation as an indented block right after the move it replaces, the
/// way Lichess lays out a study. Clicking a move puts the cursor on it.
/// A move written inside a comment floats its position under the pointer,
/// and plays into the document when it follows on from the move the
/// comment is on.
///
/// The lines are laid out once for each tree and kept while the tree is the
/// same value, and only the ones near the screen are built ([MoveList]):
/// moving the cursor rebuilds only the move it left and the move it reached,
/// not a whole book of moves per arrow key.
class MoveTreeView extends StatefulWidget {
  const MoveTreeView({
    super.key,
    required this.session,
    this.moveMenu,
    this.heading,
    this.preview,
  });

  final DocumentSession session;

  /// A read-only tree owned by an activity, such as a Solitaire record.
  /// Its caller handles board navigation; document edits stay unavailable.
  final ({GameTree tree, ValueChanged<NodePath> onRead})? preview;

  /// What heads the moves, as a book heads a game: it is the top of the
  /// text and scrolls away with it. It is kept with the lines built for a
  /// tree, so it listens for whatever it shows.
  final Widget? heading;

  /// What the mode showing the move list adds to a move's menu, under the
  /// edits every mode has. The list knows nothing about the entries: it says
  /// which move was clicked and shows what it is given.
  final MoveMenu? moveMenu;

  @override
  State<MoveTreeView> createState() => _MoveTreeViewState();
}

class _MoveTreeViewState extends State<MoveTreeView>
    with CommentPreviews<MoveTreeView> {
  @override
  DocumentSession get session => widget.session;

  final _selection = Selection<NodePath>();
  final _found = ScrolledMove();

  /// The lines last built, and the tree and orientation they show.
  ({GameTree tree, Side side, Widget lines})? _built;

  @override
  void initState() {
    super.initState();
    _selection.follow(widget.session.cursor);
  }

  @override
  void didUpdateWidget(MoveTreeView old) {
    super.didUpdateWidget(old);
    if (old.session == widget.session) return;
    _selection.follow(widget.session.cursor);
    _built = null;
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  /// Takes the moves out. Nothing is said about it: the moves are gone from
  /// the tree on screen, and Ctrl+Z puts them back.
  void _deleteFrom(NodePath path) => deleteFrom(widget.session, path);

  Widget _comment(String comment, Fen at, NodePath from) => CommentBlocks(
    comment: comment,
    at: at,
    orientation: widget.session.orientation,
    onHover: hoverMove,
    onLeave: leaveMove,
    from: from,
    shown: session.cursor.commentLine,
    onRead: (moves, at) => readFrom(from, moves, at),
  );

  Widget _readComment(String comment, Fen at, NodePath from) =>
      widget.preview == null
      ? _comment(comment, at, from)
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.xs),
          child: Text(
            displaySan(context, displayComment(comment)),
            style: readingGlossText,
          ),
        );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final tree = widget.preview?.tree ?? widget.session.tree;
        final shownTo = widget.preview == null ? widget.session.shownTo : null;
        if (tree == null || tree.isEmpty || shownTo?.isRoot == true) {
          _built = null;
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.heading case final heading?)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: readingCardInset,
                    ),
                    child: heading,
                  ),
                // Where the first move will be, as every empty list says so.
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    readingCardInset,
                    Space.s,
                    readingCardInset,
                    0,
                  ),
                  child: Text(
                    widget.preview == null
                        ? 'No moves'
                        : 'Make your first move',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          );
        }
        if (shownTo != null) {
          _built = null;
          return _foundSoFar(tree, shownTo);
        }
        final side = widget.session.orientation;
        final built = _built;
        if (built != null &&
            identical(built.tree, tree) &&
            built.side == side) {
          return built.lines;
        }
        final lines = _lines(tree, side);
        _built = (tree: tree, side: side, lines: lines);
        return lines;
      },
    );
  }

  /// The moves found so far of a line the user is asked to find: one row
  /// of moves and nothing else, so no note or variation gives the rest away.
  Widget _foundSoFar(GameTree tree, NodePath shownTo) {
    _selection.reset();
    final builder = _LineBuilder(
      widget.session,
      _selection,
      (path) => const [],
      _deleteFrom,
      _readComment,
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        readingCardInset,
        Space.s,
        readingCardInset,
        Space.l,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [?widget.heading, _Row(builder.found(tree, shownTo, _found))],
      ),
    );
  }

  Widget _lines(GameTree tree, Side side) {
    _selection.reset();
    final builder = _LineBuilder(
      widget.session,
      _selection,
      boldMain: tree.hasVariations,
      (path) => widget.moveMenu?.call(path) ?? const [],
      _deleteFrom,
      _readComment,
      preview: widget.preview,
    );
    return LinePreviewOverlay(
      preview: preview,
      orientation: side,
      child: MoveList(
        // Another game starts at the top: the scroll offset belongs to the
        // game it was scrolled in, and an edit keeps it.
        key: ValueKey((widget.session.source, widget.session.game)),
        blocks: MoveBlocks(tree),
        cursor: widget.session.cursor,
        heading: widget.heading,
        build: builder.block,
      ),
    );
  }
}

/// What a mode adds to the menu on the move at `path`.
typedef MoveMenu = List<AppAction> Function(NodePath path);

/// A comment laid out from the position [at], belonging to the move at
/// [from] — the one a line of analysis in it is played from.
typedef _CommentWidget = Widget Function(String comment, Fen at, NodePath from);

final class _LineBuilder {
  _LineBuilder(
    this.session,
    this.selection,
    this.moveMenu,
    this.onDeleteFrom,
    this.comment, {
    this.preview,
    this.boldMain = false,
  });

  /// Whether there are variations for the main line to stand out from. A
  /// game without any is one line, and bold throughout would say nothing.
  final bool boldMain;

  final DocumentSession session;
  final ({GameTree tree, ValueChanged<NodePath> onRead})? preview;
  final Selection<NodePath> selection;

  /// Asked when a move's menu opens, not when the lines are built, so the
  /// entries are the mode's as they are then.
  final MoveMenu moveMenu;

  /// Asked for the moves under a move to be taken out, so the screen can say
  /// what went and offer it back.
  final ValueChanged<NodePath> onDeleteFrom;

  final _CommentWidget comment;

  /// A comment, or a row of moves whose first shows its number, as in print.
  Widget block(MoveBlock block, ShownMove shown) => switch (block) {
    CommentBlock(comment: final words, :final on) => comment(
      words,
      (preview?.tree ?? session.tree)?.fenAt(on) ?? Fen.initial,
      on,
    ),
    MoveRow(:final moves, :final main) => _Row([
      for (final (index, node) in moves.indexed)
        _token(
          node,
          block.pathOf(index),
          numbered: index == 0,
          main: boldMain && main,
          shown: shown,
        ),
    ]),
  };

  /// The moves from the start to [limit] as tokens that only move the
  /// cursor: nothing can be done to a move of a line still being found.
  List<Widget> found(GameTree tree, NodePath limit, ShownMove shown) => [
    for (final (depth, node) in tree.lineTo(limit).indexed)
      _MoveToken(
        shown: shown,
        label: moveNumberLabel(node, startsLine: depth == 0),
        san: node.san,
        selected: selection.of(NodePath.of(limit.indexes.take(depth + 1))),
        quizStarts: false,
        quizEnds: false,
        onTap: () =>
            session.cursor.goTo(NodePath.of(limit.indexes.take(depth + 1))),
        actions: () => const [],
      ),
  ];

  /// [main]: the move is on the main line, not in a variation.
  Widget _token(
    MoveNode node,
    NodePath path, {
    required bool numbered,
    required bool main,
    required ShownMove shown,
  }) {
    return _MoveToken(
      shown: shown,
      label: moveNumberLabel(node, startsLine: numbered),
      san: node.san,
      nags: node.nags,
      main: main,
      selected: selection.of(path),
      quizStarts: hasToken(node.comment, quizStartMarker),
      quizEnds: hasToken(node.comment, quizEndMarker),
      onTap: () =>
          preview == null ? session.cursor.goTo(path) : preview!.onRead(path),
      actions: () {
        final tree = session.tree;
        if (preview != null || tree == null) return const [];
        final still = _stillAt(path);
        // Off, not missing, where the file is only followed.
        VoidCallback? edit(VoidCallback run) =>
            session.takesHandEdits ? still(run) : null;
        return [
          AppAction(
            'Promote variation',
            edit(() => promoteVariation(session, path)),
            icon: AppIcons.promote,
          ),
          AppAction(
            'Make main line',
            edit(() => makeMainLine(session, path)),
            icon: AppIcons.mainLine,
          ),
          AppAction(
            'Delete from here',
            edit(() => onDeleteFrom(path)),
            icon: AppIcons.delete,
          ),
          if (shapesIn(node.comment).isNotEmpty)
            AppAction(
              'Remove shapes',
              edit(() => removeShapes(session, path)),
              icon: AppIcons.remove,
            ),
          AppAction(
            'Copy line PGN',
            () => _copy(writeLineTo(tree, path)),
            icon: AppIcons.copy,
          ),
          AppAction(
            'Copy FEN',
            () => _copy(node.fen.value),
            icon: AppIcons.copy,
          ),
          for (final action in moveMenu(path))
            AppAction(action.label, still(action.run), icon: action.icon),
        ];
      },
    );
  }

  /// The menu stays open while the board changes under it: another file
  /// opens, a line is promoted. What it does to the move happens only while
  /// [path] names the same moves of the same document as when it opened;
  /// a note or a glyph added meanwhile does not matter.
  VoidCallback? Function(VoidCallback?) _stillAt(NodePath path) {
    Object place() {
      final tree = session.tree;
      final line = tree?.lineTo(path) ?? const <MoveNode>[];
      return (
        session.source,
        session.game,
        session.isScratch ? session.analysisPage : null,
        tree?.rootFen,
        [for (final move in line) move.uci].join(' '),
      );
    }

    final opened = place();
    return (run) => run == null
        ? null
        : () {
            if (place() == opened) run();
          };
  }
}

void _copy(String text) =>
    unawaited(Clipboard.setData(ClipboardData(text: text)));

/// A row of moves that wrap as text does.
class _Row extends StatelessWidget {
  const _Row(this.tokens);

  final List<Widget> tokens;

  @override
  Widget build(BuildContext context) =>
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: tokens);
}

/// One clickable move, with what can be done to it on the right button.
/// When it becomes the selected one it says so to the list, which scrolls it
/// into view. The menu's entries are made when it opens: a list of a thousand moves has no use for
/// a thousand menus nobody opened.
class _MoveToken extends StatefulWidget {
  const _MoveToken({
    required this.label,
    required this.san,
    this.nags = const [],
    this.main = false,
    required this.selected,
    required this.quizStarts,
    required this.quizEnds,
    required this.onTap,
    required this.actions,
    required this.shown,
  });

  /// Told when this is the selected move.
  final ShownMove shown;

  final String label;
  final String san;

  /// The move's glyphs; the review's ?!, ? and ?? read in their colours.
  final List<int> nags;

  /// On the main line, whose moves are set bolder than a variation's, as in
  /// print. The face is monospaced, so a promoted move keeps its width.
  final bool main;
  final ValueListenable<bool> selected;

  /// A quiz starts at this move, or ends after it. Shown as a small flag, so
  /// a marker that is only a token in the file is still something the reader
  /// can see.
  final bool quizStarts;
  final bool quizEnds;

  final VoidCallback onTap;

  /// What the right button offers for this move, asked when it opens.
  final List<AppAction> Function() actions;

  @override
  State<_MoveToken> createState() => _MoveTokenState();
}

class _MoveTokenState extends State<_MoveToken>
    with ListeningState<_MoveToken> {
  bool _selected = false;

  @override
  Listenable listenableOf(_MoveToken widget) => widget.selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.selected.value;
    if (_selected) widget.shown.on(context);
  }

  @override
  void changed() {
    final now = widget.selected.value;
    now ? widget.shown.on(context) : widget.shown.off(context);
    setState(() => _selected = now);
  }

  @override
  void dispose() {
    widget.shown.off(context);
    super.dispose();
  }

  /// Opens the move's menu at [position], or just under the move when it
  /// was asked for from the keyboard or by a long press.
  void _openMenu([Offset? position]) {
    final actions = widget.actions();
    final token = context.findRenderObject();
    if (actions.isEmpty || token is! RenderBox) return;
    unawaited(
      showActionContextMenu(
        context,
        position ?? token.localToGlobal(Offset(0, token.size.height)),
        actions,
      ),
    );
  }

  /// The move's number and SAN, with a flag on either side when a quiz
  /// starts at it or ends after it.
  Widget _label(ColorScheme scheme) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (widget.quizStarts)
        Icon(AppIcons.run, size: IconSize.menu, color: scheme.onSurfaceVariant),
      // A pane dragged narrower than one move cuts the move rather than
      // spilling past its edge.
      Flexible(
        child: Text.rich(
          softWrap: false,
          overflow: TextOverflow.clip,
          TextSpan(
            children: [
              if (widget.label.isNotEmpty)
                TextSpan(
                  text: '${widget.label} ',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              TextSpan(
                text: displaySan(context, widget.san),
                style: widget.main ? mainLineWeight : null,
              ),
              for (final nag in widget.nags)
                if (nagGlyph(nag) case final glyph?)
                  TextSpan(
                    text: glyph,
                    style: switch (ReviewMark.ofNag(nag)) {
                      final mark? => TextStyle(
                        color: markColor(mark),
                        fontWeight: FontWeight.w700,
                      ),
                      null => null,
                    },
                  ),
            ],
          ),
          style: readingMoveText.copyWith(color: scheme.onSurface),
        ),
      ),
      if (widget.quizEnds)
        Icon(
          AppIcons.stop,
          size: IconSize.menu,
          color: scheme.onSurfaceVariant,
        ),
    ],
  );

  /// The right button, and a long press for a pointer that has no right
  /// button, open what can be done to this move.
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: AppKey.moveActions.bind(_openMenu),
      child: Semantics(
        selected: _selected,
        child: InkWell(
          onTap: widget.onTap,
          onSecondaryTapUp: (details) => _openMenu(details.globalPosition),
          onLongPress: _openMenu,
          borderRadius: moveTokenRadius,
          child: Container(
            padding: moveTokenPadding,
            decoration: BoxDecoration(
              color: _selected ? cursorTint : null,
              borderRadius: moveTokenRadius,
            ),
            child: _label(scheme),
          ),
        ),
      ),
    );
  }
}
