import 'package:flutter/material.dart';

import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/move_label.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/list_row.dart' show rowExtent;
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import '../board/line_preview.dart';
import '../board/move_hover.dart';
import '../board/preview_target.dart';
import '../document/document_session.dart';
import 'move_list.dart' show readingInsetIn;

/// Where the file goes on in more than one way from the board, the moves it
/// goes on with, on one line under the moves: the main one bold and first,
/// then each variation's. Clicking one goes there; resting on one draws it on
/// the board ([MoveHover]).
///
/// A file with no variation has no line at all. In one that has any, and in
/// one being edited, the line keeps its place, blank between the forks, so
/// nothing over it moves as the cursor does or as the first variation is
/// played.
class ForkLine extends StatefulWidget {
  const ForkLine({
    super.key,
    required this.session,
    this.keepsRoom = false,
    this.folds = true,
  });

  final DocumentSession session;

  /// Whether the line is there before the file has a variation.
  final bool keepsRoom;

  /// Whether the moves over the line are the session's, for its end to have
  /// the button that folds their side lines.
  final bool folds;

  @override
  State<ForkLine> createState() => _ForkLineState();
}

class _ForkLineState extends State<ForkLine> with ListeningState<ForkLine> {
  late final _hover = MoveHover(
    pointed: () => widget.session.cursor.pointed,
    board: () => widget.session.cursor.boardFen,
  );

  /// The tree last looked through for a variation, and whether it has one.
  GameTree? _tree;
  bool _forks = false;

  @override
  Listenable listenableOf(ForkLine widget) => widget.session.anyChange;

  /// The moves on the line go with the position they were from, and with
  /// them the pointer's exit.
  @override
  void changed() {
    _hover.leave();
    setState(() {});
  }

  @override
  void dispose() {
    stopListening();
    _hover.dispose();
    super.dispose();
  }

  bool _hasForks(GameTree tree) {
    if (!identical(tree, _tree)) {
      _tree = tree;
      _forks = tree.hasVariations;
    }
    return _forks;
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final tree = session.tree;
    if (tree == null || !_hasForks(tree) && !widget.keepsRoom) {
      return const SizedBox.shrink();
    }
    final at = session.cursor.value;
    // Off the file's position, or while the cursor may not move, there is
    // nowhere to go from here.
    final off = session.cursor.commentLine.value != null || session.cursorStays;
    final moves = off
        ? const <MoveNode>[]
        : at.isRoot
        ? tree.children
        : tree.nodeAt(at)?.children ?? const <MoveNode>[];
    return SizedBox(
      height: rowExtent(context, engineRowHeight),
      child: Row(
        children: [
          Expanded(
            child: moves.length < 2
                ? const SizedBox.shrink()
                : _moves(context, at, moves),
          ),
          if (_forks && widget.folds) _foldAll(),
          const SizedBox(width: Space.s),
        ],
      ),
    );
  }

  /// The game's main line alone, and everything again.
  Widget _foldAll() {
    final folds = widget.session.cursor.folds;
    return ListenableBuilder(
      listenable: folds,
      builder: (context, _) => ToolButton(
        icon: folds.allFolded ? AppIcons.unfoldAll : AppIcons.foldAll,
        size: IconSize.menu,
        tooltip: folds.allFolded
            ? 'Open all side lines'
            : 'Fold all side lines',
        onPressed: () => folds.turnAll(folded: !folds.allFolded),
      ),
    );
  }

  Widget _moves(BuildContext context, NodePath at, List<MoveNode> moves) =>
      LinePreviewOverlay(
        preview: _hover.preview,
        orientation: widget.session.orientation,
        child: LayoutBuilder(
          builder: (context, room) => Padding(
            padding: EdgeInsets.only(left: readingInsetIn(room.maxWidth)),
            child: Row(
              children: [
                Tooltip(
                  message: AppKey.enterVariation.tip('Take the second move'),
                  child: Text(
                    moveNumberLabel(moves.first, startsLine: true),
                    style: monoText.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: Space.xs),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      spacing: Space.xs,
                      children: [
                        for (final (branch, move) in moves.indexed)
                          LineMoveToken(
                            label: '',
                            san: move.san,
                            height: rowExtent(context, engineRowHeight),
                            strong: branch == 0,
                            onHover: (anchor) => _hover.rest(
                              anchor,
                              from: widget.session.cursor.fen,
                              line: [(uci: move.uci, after: move.fen)],
                            ),
                            onLeave: _hover.leave,
                            onTap: () =>
                                widget.session.cursor.goTo(at.child(branch)),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
