import 'dart:async';

import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chess/bughouse/table.dart';
import '../../chess/bughouse/table_line.dart';
import '../../ui/action_context_menu.dart';
import '../../ui/app_action.dart';
import '../../ui/app_icons.dart';
import '../../ui/app_keys.dart';
import '../../ui/list_message.dart';
import '../../ui/move_notation.dart';
import '../../ui/theme.dart';
import '../../ui/tool_button.dart';
import 'bughouse_lab.dart';

/// A board's moves read like the workspace's move list: its main line as
/// running text, each variation an indented block right after the move it
/// replaces, hand edits in muted ink where they were made. Clicking a move
/// puts the board there and the other board where it was then; the four
/// step buttons are under it, in the same box. The list takes the height its parent leaves.
class BoardMoves extends StatelessWidget {
  const BoardMoves({super.key, required this.lab, required this.board});

  final BughouseLab lab;
  final BoardNumber board;

  @override
  Widget build(BuildContext context) {
    final line = lab.line;
    final at = line.at(board);
    final ahead = line.mainChild(board, at) != null;
    final scheme = Theme.of(context).colorScheme;
    final focused = lab.focus == board && !lab.single;
    return Material(
      color: scheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: focused ? activePaneBorder : scheme.outline),
        borderRadius: BorderRadius.circular(readingCardRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _MoveText(lab: lab, board: board),
          ),
          const Divider(height: 1),
          SizedBox(
            height: navRowHeight,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _step(
                  AppIcons.first,
                  AppKey.firstMove,
                  'First move',
                  at != null,
                  () => lab.goTo(board, null),
                ),
                _step(
                  AppIcons.previous,
                  AppKey.stepBack,
                  'Back',
                  at != null,
                  () => lab.stepOn(board, -1),
                ),
                _step(
                  AppIcons.next,
                  AppKey.stepForward,
                  'Forward',
                  ahead,
                  () => lab.stepOn(board, 1),
                ),
                _step(
                  AppIcons.last,
                  AppKey.lastMove,
                  'Last move',
                  ahead,
                  () => lab.goTo(board, line.lineOf(board).last),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// With two boards the keys step the game, not this board, so the
  /// tooltip names the board and no key.
  Widget _step(
    IconData icon,
    AppKey key,
    String name,
    bool enabled,
    VoidCallback go,
  ) => ToolButton(
    icon: icon,
    tooltip: lab.single ? key.tip(name) : '$name, ${board.label.toLowerCase()}',
    onPressed: enabled ? go : null,
  );
}

/// The board's tree of lines as text, scrolled so the move it is at shows.
class _MoveText extends StatelessWidget {
  const _MoveText({required this.lab, required this.board});

  final BughouseLab lab;
  final BoardNumber board;

  @override
  Widget build(BuildContext context) {
    final line = lab.line;
    final first = line.children(board, null);
    if (first.isEmpty) return const ListMessage('No moves');
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Space.m),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _Lines(lab, board).line(first),
        ),
      ),
    );
  }
}

/// Lays a board's lines out as the workspace's move list does.
final class _Lines {
  _Lines(this.lab, this.board);

  final BughouseLab lab;
  final BoardNumber board;

  TableLine get _line => lab.line;

  /// The line that starts at `siblings[branch]` and follows main
  /// continuations to the end. The other siblings of a main move are its
  /// variations and interrupt the line as indented blocks, each a line of
  /// its own; the siblings of a variation's first move are not repeated.
  List<Widget> line(List<int> siblings, {int branch = 0}) {
    final blocks = <Widget>[];
    var tokens = <Widget>[];
    var numbered = true;
    void breakRow() {
      if (tokens.isNotEmpty) blocks.add(_Row(tokens));
      tokens = <Widget>[];
      numbered = true;
    }

    var at = (siblings: siblings, branch: branch);
    while (true) {
      final node = at.siblings[at.branch];
      switch (_line.entry(node)) {
        case final LineMove move:
          tokens.add(_token(node, _label(move, numbered), move.san));
          numbered = false;
        case HandEdit(:final changes):
          tokens.add(_token(node, '', handChangeText(changes), edit: true));
          // The move after a note shows its number again, as in print.
          numbered = true;
      }
      if (at.branch == 0 && at.siblings.length > 1) {
        breakRow();
        for (var b = 1; b < at.siblings.length; b++) {
          blocks.add(_Variation(children: line(at.siblings, branch: b)));
        }
      }
      final next = _line.children(board, node);
      if (next.isEmpty) break;
      at = (siblings: next, branch: 0);
    }
    breakRow();
    return blocks;
  }

  static String _label(LineMove move, bool startsLine) =>
      move.side == Side.white
      ? '${move.number}.'
      : startsLine
      ? '${move.number}...'
      : '';

  Widget _token(int node, String label, String text, {bool edit = false}) =>
      _MoveToken(
        label: label,
        text: text,
        edit: edit,
        // A move names who played it only when a game read from a file
        // says so; a bare seat letter tells nothing the list does not.
        tip: switch (_line.entry(node)) {
          LineMove(:final side) => lab.game?.name(Seat.of(board, side)),
          HandEdit() => 'Hands edited',
        },
        selected: _line.at(board) == node,
        onTap: () => lab.goTo(board, node),
        menu: () => moveMenu(lab, node),
      );
}

/// A row of moves that wrap as text does.
class _Row extends StatelessWidget {
  const _Row(this.tokens);

  final List<Widget> tokens;

  @override
  Widget build(BuildContext context) =>
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: tokens);
}

class _Variation extends StatelessWidget {
  const _Variation({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: Space.xs),
    padding: const EdgeInsets.only(left: variationIndent),
    decoration: BoxDecoration(
      border: Border(
        left: BorderSide(color: Theme.of(context).colorScheme.outline),
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );
}

/// What a move or hand edit in a board's list offers on the right button,
/// as the workspace's move list does: its variation promoted or made the
/// main line, the line up to it as PGN (crazyhouse with one board, BPGN
/// with two), the board's FEN after it and, with two boards, the dual FEN, and
/// last taking it out with what follows.
List<AppAction> moveMenu(BughouseLab lab, int node) {
  final line = lab.line;
  final main = line.isMain(node);
  final after = lab.positionAfter(node);
  final board = line.nodes[node].board;
  return [
    AppAction(
      'Promote variation',
      main ? null : () => lab.promote(node),
      icon: AppIcons.promote,
    ),
    AppAction(
      'Make main line',
      main ? null : () => lab.makeMainLine(node),
      icon: AppIcons.mainLine,
    ),
    AppAction(
      'Copy line',
      () => _copy(lab.linePgnThrough(node)),
      icon: AppIcons.copy,
    ),
    AppAction(
      'Copy FEN',
      after == null ? null : () => _copy(lichessFen(after.board(board).fen)),
      icon: AppIcons.copy,
    ),
    if (!lab.single)
      AppAction(
        'Copy dual FEN',
        after == null ? null : () => _copy(after.lichessDualFen),
        icon: AppIcons.copy,
      ),
    AppAction(
      'Delete from here',
      () => lab.deleteFrom(node),
      icon: AppIcons.delete,
    ),
  ];
}

void _copy(String text) =>
    unawaited(Clipboard.setData(ClipboardData(text: text)));

/// One clickable move or hand edit, with what can be done to it on the
/// right button. When it becomes the selected one it scrolls into view.
class _MoveToken extends StatefulWidget {
  const _MoveToken({
    required this.label,
    required this.text,
    required this.edit,
    required this.tip,
    required this.selected,
    required this.onTap,
    required this.menu,
  });

  final String label;
  final String text;

  /// A hand edit, in muted ink.
  final bool edit;

  /// What hovering says; null for nothing.
  final String? tip;
  final bool selected;
  final VoidCallback onTap;
  final List<AppAction> Function() menu;

  @override
  State<_MoveToken> createState() => _MoveTokenState();
}

class _MoveTokenState extends State<_MoveToken> {
  @override
  void initState() {
    super.initState();
    if (widget.selected) _reveal();
  }

  @override
  void didUpdateWidget(_MoveToken old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) _reveal();
  }

  /// After the frame, because the token has no position until it is laid
  /// out.
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 100),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final token = Semantics(
      selected: widget.selected,
      child: InkWell(
        onTap: widget.onTap,
        onSecondaryTapUp: (details) => unawaited(
          showActionContextMenu(context, details.globalPosition, widget.menu()),
        ),
        borderRadius: moveTokenRadius,
        child: Container(
          padding: moveTokenPadding,
          decoration: BoxDecoration(
            color: widget.selected ? cursorTint : null,
            borderRadius: moveTokenRadius,
          ),
          child: Text.rich(
            TextSpan(
              children: [
                if (widget.label.isNotEmpty)
                  TextSpan(
                    text: '${widget.label} ',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                TextSpan(
                  text: widget.edit
                      ? widget.text
                      : displaySan(context, widget.text),
                ),
              ],
            ),
            softWrap: false,
            overflow: TextOverflow.clip,
            style: readingMoveText.copyWith(
              color: widget.edit ? scheme.onSurfaceVariant : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
    return switch (widget.tip) {
      final tip? => Tooltip(
        message: tip,
        waitDuration: previewDelay,
        child: token,
      ),
      null => token,
    };
  }
}
