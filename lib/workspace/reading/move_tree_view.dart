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
import '../board/preview_target.dart';
import '../document/chapter_commands.dart';
import '../document/document_session.dart';
import '../review/game_review_pane.dart' show markColor;
import 'comment_blocks.dart';
import 'line_folds.dart';
import 'move_blocks.dart';
import 'move_list.dart';
import 'move_mark.dart';
import 'touched_moves.dart';

/// The move list, read like a book: the main line as running text, each
/// comment on it as a paragraph of its own under its move, each variation as
/// an indented block right after the move it replaces, with its short notes
/// among its moves. Clicking a move puts the cursor on it, and resting on
/// one floats its position beside the pane. A move written inside a comment
/// does the same, and goes on the board without being written into the file.
///
/// A variation folds away by its rule and is then only named beside the move
/// it replaces, until that name is clicked or the cursor goes into it
/// ([LineFolds]).
///
/// The lines are laid out once for each tree and what is folded in it, and
/// only the ones near the screen are built ([MoveList]):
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
  /// text and scrolls away with it. It listens for whatever it shows: a move
  /// of the cursor builds neither it nor the lines again.
  final Widget? heading;

  /// What the mode showing the move list adds to a move's menu, under the
  /// edits every mode has. The list knows nothing about the entries: it says
  /// which move was clicked and shows what it is given.
  final MoveMenu? moveMenu;

  @override
  State<MoveTreeView> createState() => _MoveTreeViewState();
}

class _MoveTreeViewState extends State<MoveTreeView>
    with ListeningState<MoveTreeView>, CommentPreviews<MoveTreeView> {
  @override
  DocumentSession get session => widget.session;

  @override
  Listenable listenableOf(MoveTreeView widget) => widget.session.anyChange;

  final _selection = Selection<NodePath>();
  final _found = ScrolledMove();
  final _touched = TouchedMoves();

  /// The list last built, and the tree, orientation and folds its lines
  /// show. Under another heading the lines are kept and only the list is new.
  ({
    GameTree tree,
    Side side,
    int folds,
    MoveBlocks blocks,
    _LineBuilder builder,
    Widget? heading,
    Widget list,
  })?
  _built;

  LineFolds get _folds => widget.session.cursor.folds;

  @override
  void initState() {
    super.initState();
    _selection.follow(widget.session.cursor);
  }

  @override
  void didUpdateWidget(MoveTreeView old) {
    super.didUpdateWidget(old);
    // Once the frame is built: taking the board down hides its overlay,
    // which may not happen during a build.
    if (!identical(old.preview?.tree, widget.preview?.tree)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => leaveMove());
    }
    if (old.session == widget.session) return;
    _selection.follow(widget.session.cursor);
    _built = null;
  }

  @override
  void dispose() {
    _selection.dispose();
    _touched.dispose();
    super.dispose();
  }

  /// Takes the moves out. Nothing is said about it: the moves are gone from
  /// the tree on screen, and Ctrl+Z puts them back.
  void _deleteFrom(NodePath path) => deleteFrom(widget.session, path);

  CommentBlocks _comment(
    String comment,
    Fen at,
    NodePath from, {
    required bool aside,
  }) => CommentBlocks(
    comment: comment,
    at: at,
    orientation: widget.session.orientation,
    onHover: hoverMove,
    onLeave: leaveMove,
    from: from,
    shown: session.cursor.commentLine,
    aside: aside,
    onRead: (moves, at) => readFrom(from, moves, at),
  );

  Widget _readComment(
    String comment,
    Fen at,
    NodePath from, {
    required bool aside,
  }) => Padding(
    padding: const EdgeInsets.only(left: Space.xs),
    child: widget.preview == null
        ? _comment(comment, at, from, aside: aside)
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Text(
              displaySan(context, displayComment(comment)),
              style: readingGlossText,
            ),
          ),
  );

  List<InlineSpan> _noteInText(
    String comment,
    Fen at,
    NodePath from, {
    required bool aside,
  }) => widget.preview == null
      ? _comment(comment, at, from, aside: aside).inText(context)
      : [
          TextSpan(
            text: displaySan(context, displayComment(comment)),
            style: readingGlossText,
          ),
        ];

  void _fold(NodePath line) {
    leaveMove();
    _folds.turn(line);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.session, _folds]),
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
        final folds = _folds.revision;
        final built = switch (_built) {
          final last?
              when identical(last.tree, tree) &&
                  last.side == side &&
                  last.folds == folds =>
            last,
          _ => null,
        };
        final heading = widget.heading;
        if (built != null && built.heading == heading) return built.list;
        final (blocks, builder) = built == null
            ? _lines(tree)
            : (built.blocks, built.builder);
        final list = _list(blocks, builder, side);
        _built = (
          tree: tree,
          side: side,
          folds: folds,
          blocks: blocks,
          builder: builder,
          heading: heading,
          list: list,
        );
        return list;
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
      _touched,
      moveMenu: (path) => const [],
      onDeleteFrom: _deleteFrom,
      onFold: _fold,
      comment: _readComment,
      noteInText: _noteInText,
      onHover: floatBoard,
      onLeave: leaveMove,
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
        children: [
          ?widget.heading,
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: builder.found(tree, shownTo, _found),
          ),
        ],
      ),
    );
  }

  (MoveBlocks, _LineBuilder) _lines(GameTree tree) {
    _selection.reset();
    // The record of a sitting is short, and its owner moves about in it.
    final folds = widget.preview == null ? _folds : null;
    final blocks = MoveBlocks(tree, folded: folds?.isFolded);
    final builder = _LineBuilder(
      widget.session,
      _selection,
      _touched,
      boldMain: blocks.length > 1,
      moveMenu: (path) => widget.moveMenu?.call(path) ?? const [],
      onDeleteFrom: _deleteFrom,
      onFold: _fold,
      comment: _readComment,
      noteInText: _noteInText,
      onHover: floatBoard,
      onLeave: leaveMove,
      preview: widget.preview,
    );
    return (blocks, builder);
  }

  Widget _list(MoveBlocks blocks, _LineBuilder builder, Side side) =>
      LinePreviewOverlay(
        preview: preview,
        orientation: side,
        child: MoveList(
          // Another game starts at the top: the scroll offset belongs to the
          // game it was scrolled in, and an edit keeps it.
          key: ValueKey((widget.session.source, widget.session.game)),
          blocks: blocks,
          cursor: widget.session.cursor,
          heading: widget.heading,
          build: builder.block,
          onFold: widget.preview == null ? _fold : null,
        ),
      );
}

/// What a mode adds to the menu on the move at `path`.
typedef MoveMenu = List<AppAction> Function(NodePath path);

/// A comment laid out from the position [at], belonging to the move at
/// [from] — the one a line of analysis in it is played from; [aside] in a
/// variation.
typedef _Comment<T> =
    T Function(String comment, Fen at, NodePath from, {required bool aside});

final class _LineBuilder {
  _LineBuilder(
    this.session,
    this.selection,
    this.touched, {
    required this.moveMenu,
    required this.onDeleteFrom,
    required this.onFold,
    required this.comment,
    required this.noteInText,
    required this.onHover,
    required this.onLeave,
    this.preview,
    this.boldMain = false,
  });

  /// Whether there is anything for the main line to stand out from. A game
  /// without a comment or a variation is one line, and bold throughout would
  /// say nothing.
  final bool boldMain;

  final DocumentSession session;
  final ({GameTree tree, ValueChanged<NodePath> onRead})? preview;
  final Selection<NodePath> selection;

  /// What the entry pointed at in an open menu acts on.
  final TouchedMoves touched;

  /// Asked when a move's menu opens, not when the lines are built, so the
  /// entries are the mode's as they are then.
  final MoveMenu moveMenu;

  /// Asked for a move and those under it to be taken out.
  final ValueChanged<NodePath> onDeleteFrom;

  /// Folds the variation with this first move away, or opens it.
  final ValueChanged<NodePath> onFold;

  /// A comment on its own, and one among the moves of a row.
  final _Comment<Widget> comment;
  final _Comment<List<InlineSpan>> noteInText;

  /// Floats the position after a move, and takes the board down.
  final void Function(Fen fen, String lastMove, Rect at) onHover;
  final VoidCallback onLeave;

  Fen _at(NodePath path) =>
      (preview?.tree ?? session.tree)?.fenAt(path) ?? Fen.initial;

  /// A comment, or a row of moves.
  Widget block(MoveBlock block, ShownMove shown) => switch (block) {
    CommentBlock(comment: final words, :final on) => comment(
      words,
      _at(on),
      on,
      aside: !block.line.isRoot,
    ),
    MoveRow() => _row(block, shown),
  };

  /// Moves that wrap as text does, the first and any after an aside with its
  /// number, as in print. A row with notes in it is text, its moves set in
  /// the lines the words make.
  Widget _row(MoveRow row, ShownMove shown) {
    final inText = row.asides.values.any(
      (asides) => asides.any((aside) => aside is NoteAside),
    );
    final parts = <List<InlineSpan>>[];
    final tokens = <Widget>[];
    void add(Widget token) =>
        inText ? parts.add([spanOf(token)]) : tokens.add(token);
    void aside(Aside aside) => switch (aside) {
      FoldAside(:final line, :final move) => add(_foldedLine(line, move)),
      NoteAside(comment: final words, :final on) => parts.add(
        noteInText(words, _at(on), on, aside: true),
      ),
    };
    row.asides[-1]?.forEach(aside);
    for (final (index, node) in row.moves.indexed) {
      add(
        _token(
          node,
          row.pathOf(index),
          numbered: index == 0 || row.asides.containsKey(index - 1),
          main: row.main,
          strong: boldMain && row.main,
          inText: inText,
          shown: shown,
        ),
      );
      row.asides[index]?.forEach(aside);
    }
    return inText
        ? _text(parts)
        : Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: tokens);
  }

  /// [parts] with a space between them, at the edge the rows of moves and the
  /// notes of their own start at.
  Widget _text(List<List<InlineSpan>> parts) => Padding(
    padding: EdgeInsets.only(left: moveInTextPadding.left),
    child: Text.rich(
      TextSpan(
        style: sideLineText.copyWith(color: readingNumberColor),
        children: [
          for (final (index, part) in parts.indexed) ...[
            if (index > 0) const TextSpan(text: ' '),
            ...part,
          ],
        ],
      ),
    ),
  );

  Widget _foldedLine(NodePath line, MoveNode move) => _FoldedLine(
    line: line,
    move: move,
    cursor: session.cursor,
    touched: touched,
    onHover: (at) => onHover(move.fen, move.uci, at),
    onLeave: onLeave,
    onOpen: () => onFold(line),
  );

  /// The moves from the start to [limit] as tokens that only move the
  /// cursor: nothing can be done to a move of a line still being found.
  List<Widget> found(GameTree tree, NodePath limit, ShownMove shown) => [
    for (final (depth, node) in tree.lineTo(limit).indexed)
      _MoveToken(
        path: NodePath.of(limit.indexes.take(depth + 1)),
        shown: shown,
        label: moveNumberLabel(node, startsLine: depth == 0),
        san: node.san,
        selected: selection.of(NodePath.of(limit.indexes.take(depth + 1))),
        touched: touched,
        quizStarts: false,
        quizEnds: false,
        onHover: (at) => onHover(node.fen, node.uci, at),
        onLeave: onLeave,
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
    required bool strong,
    required bool inText,
    required ShownMove shown,
  }) {
    return _MoveToken(
      path: path,
      shown: shown,
      inText: inText,
      onHover: (at) => onHover(node.fen, node.uci, at),
      onLeave: onLeave,
      label: moveNumberLabel(node, startsLine: numbered),
      san: node.san,
      nags: node.nags,
      main: main,
      strong: strong,
      selected: selection.of(path),
      touched: touched,
      quizStarts: hasToken(node.comment, quizStartMarker),
      quizEnds: hasToken(node.comment, quizEndMarker),
      onTap: () {
        shown.clicked = path;
        preview == null ? session.cursor.goTo(path) : preview!.onRead(path);
      },
      actions: () => _menu(node, path),
    );
  }

  /// What can be done to the move at [path], and the moves each would act on.
  List<_MoveAction> _menu(MoveNode node, NodePath path) {
    final tree = session.tree;
    if (preview != null || tree == null) return const [];
    final still = _stillAt(path);
    final folds = session.cursor.folds;
    // Off, not missing, where the file is only followed.
    VoidCallback? edit(VoidCallback run) =>
        session.takesHandEdits ? still(run) : null;
    // The variations the move is in, by their first moves, outermost first.
    final lines = linesTo(path);
    final line = lines.lastOrNull;
    _MoveAction entry(
      String label,
      IconData? icon,
      VoidCallback? run, [
      MoveSpan? acts,
    ]) => (AppAction(label, run, icon: icon), acts);
    return [
      entry(
        'Promote variation',
        AppIcons.promote,
        line == null ? null : edit(() => promoteVariation(session, line)),
        line == null ? null : MoveSpan.from(line),
      ),
      entry(
        'Make main line',
        AppIcons.mainLine,
        line == null ? null : edit(() => makeMainLine(session, path)),
        // It takes the lines this one branches from up with it.
        line == null ? null : MoveSpan.from(lines.first),
      ),
      entry(
        'Delete from here',
        AppIcons.delete,
        edit(() => onDeleteFrom(path)),
        MoveSpan.from(path),
      ),
      if (shapesIn(node.comment).isNotEmpty)
        entry(
          'Remove shapes',
          AppIcons.remove,
          edit(() => removeShapes(session, path)),
        ),
      if (line != null)
        entry('Fold this line', AppIcons.foldAll, still(() => onFold(line))),
      if (tree.hasVariations)
        folds.allFolded
            ? entry(
                openSideLines,
                AppIcons.unfoldAll,
                () => folds.turnAll(folded: false),
              )
            : entry(
                foldSideLines,
                AppIcons.foldAll,
                () => folds.turnAll(folded: true),
              ),
      entry(
        'Copy line PGN',
        AppIcons.copy,
        () => _copy(writeLineTo(tree, path)),
        MoveSpan.upTo(path),
      ),
      entry('Copy FEN', AppIcons.copy, () => _copy(node.fen.value)),
      for (final action in moveMenu(path))
        entry(action.label, action.icon, still(action.run)),
    ];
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

/// An entry of a move's menu, with the moves it acts on where that is more
/// than the one clicked.
typedef _MoveAction = (AppAction, MoveSpan?);

/// The move at the cursor keeps its own tint among the ones a menu is about
/// to act on.
Color? _tint({required bool selected, required bool? touched}) => selected
    ? cursorTint
    : touched ?? false
    ? selectedTint
    : null;

void _copy(String text) =>
    unawaited(Clipboard.setData(ClipboardData(text: text)));

/// A folded variation: the first move of it, muted, after the move it
/// replaces. A click opens it; it has the cursor's tint when the reader
/// folded the line the cursor is in.
class _FoldedLine extends StatelessWidget {
  const _FoldedLine({
    required this.line,
    required this.move,
    required this.cursor,
    required this.touched,
    required this.onHover,
    required this.onLeave,
    required this.onOpen,
  });

  final NodePath line;
  final MoveNode move;
  final ValueListenable<NodePath> cursor;
  final TouchedMoves touched;
  final ValueChanged<Rect> onHover;
  final VoidCallback onLeave;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final san = displaySan(context, move.san);
    return Semantics(
      button: true,
      label: 'Open the line $san',
      child: PreviewRegion(
        onHover: onHover,
        onLeave: onLeave,
        moved: true,
        child: InkWell(
          onTap: onOpen,
          borderRadius: moveTokenRadius,
          hoverColor: hoverTint,
          child: ListenableBuilder(
            listenable: Listenable.merge([cursor, touched]),
            builder: (context, child) => DecoratedBox(
              decoration: BoxDecoration(
                color: _tint(
                  selected: cursor.value.startsWith(line),
                  touched: touched.value?.holds(line),
                ),
                borderRadius: moveTokenRadius,
              ),
              child: child,
            ),
            child: Padding(
              padding: const EdgeInsets.only(right: Space.xs),
              child: ExcludeSemantics(
                child: MoveMark(move: line, child: _name(san, muted)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _name(String san, Color muted) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      Icon(AppIcons.collapsed, size: variationIndent, color: muted),
      Text(
        '$san${move.nags.map(nagGlyph).nonNulls.join()}',
        style: sideLineText.copyWith(color: muted),
      ),
    ],
  );
}

/// One clickable move, with what can be done to it on the right button.
/// When it becomes the selected one it says so to the list, which scrolls it
/// into view. The menu's entries are made when it opens: a list of a thousand moves has no use for
/// a thousand menus nobody opened.
class _MoveToken extends StatefulWidget {
  const _MoveToken({
    required this.path,
    required this.label,
    required this.san,
    this.nags = const [],
    this.main = true,
    this.strong = false,
    this.inText = false,
    required this.selected,
    required this.touched,
    required this.quizStarts,
    required this.quizEnds,
    required this.onHover,
    required this.onLeave,
    required this.onTap,
    required this.actions,
    required this.shown,
  });

  /// Told when this is the selected move.
  final ShownMove shown;

  final NodePath path;
  final String label;
  final String san;

  /// The move's glyphs; the review's ?!, ? and ?? read in their colours.
  final List<int> nags;

  /// On the main line, whose moves are set larger than a variation's, as in
  /// print, and bolder where there is anything for them to stand out from.
  final bool main;
  final bool strong;

  /// Set in a line of prose, among the notes of a side line.
  final bool inText;
  final ValueListenable<bool> selected;
  final TouchedMoves touched;

  /// A quiz starts at this move, or ends after it. Shown as a small flag, so
  /// a marker that is only a token in the file is still something the reader
  /// can see.
  final bool quizStarts;
  final bool quizEnds;

  final ValueChanged<Rect> onHover;
  final VoidCallback onLeave;
  final VoidCallback onTap;

  /// What the right button offers for this move, asked when it opens.
  final List<_MoveAction> Function() actions;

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
    widget.onLeave();
    final actions = widget.actions();
    final token = context.findRenderObject();
    if (actions.isEmpty || token is! RenderBox) return;
    unawaited(
      showActionContextMenu(
        context,
        position ?? token.localToGlobal(Offset(0, token.size.height)),
        [for (final (action, _) in actions) action],
        onPointed: (pointed) => widget.touched.value = [
          for (final (action, moves) in actions)
            if (identical(action, pointed)) moves,
        ].firstOrNull,
      ),
    );
  }

  /// The move's number and SAN, with a flag on either side when a quiz
  /// starts at it or ends after it.
  Widget _label(ColorScheme scheme) {
    final style = widget.main
        ? readingMoveText.copyWith(color: scheme.onSurface)
        : sideLineText.copyWith(color: sideLineInk);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.quizStarts)
          Icon(
            AppIcons.run,
            size: IconSize.menu,
            color: scheme.onSurfaceVariant,
          ),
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
                  style: widget.strong ? mainLineWeight : null,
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
            style: style,
            // A sign drawn from another face (`∓`) lifts no move off its line.
            strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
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
  }

  /// The right button, and a long press for a pointer that has no right
  /// button, open what can be done to this move.
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: AppKey.moveActions.bind(_openMenu),
      child: Semantics(
        selected: _selected,
        child: PreviewRegion(
          // The move on the board is on the board.
          onHover: (at) => _selected ? null : widget.onHover(at),
          onLeave: widget.onLeave,
          moved: true,
          child: InkWell(
            onTap: widget.onTap,
            onSecondaryTapUp: (details) => _openMenu(details.globalPosition),
            onLongPress: _openMenu,
            borderRadius: moveTokenRadius,
            child: ValueListenableBuilder(
              valueListenable: widget.touched,
              builder: (context, touched, child) => Container(
                padding: widget.inText ? moveInTextPadding : moveTokenPadding,
                decoration: BoxDecoration(
                  color: _tint(
                    selected: _selected,
                    touched: touched?.holds(widget.path),
                  ),
                  borderRadius: moveTokenRadius,
                ),
                child: child,
              ),
              child: MoveMark(move: widget.path, child: _label(scheme)),
            ),
          ),
        ),
      ),
    );
  }
}
