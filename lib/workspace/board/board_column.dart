import 'dart:math';

import 'package:flutter/material.dart';

import '../../storage/settings_store.dart';
import '../../ui/shown_scrollbars.dart';
import '../../ui/theme.dart';
import '../../ui/workspace_sizes.dart';
import '../analysis/engine_analysis.dart';
import '../document/document_session.dart';
import '../document/game_ordering.dart';
import 'board_claim.dart';
import 'board_room.dart';
import 'board_view.dart';
import 'game_counter.dart';
import 'move_field.dart';
import 'move_shapes.dart';

/// The largest square board that fits over the game counter's row and the
/// engine's room, at the top.
class BoardAndCounter extends StatefulWidget {
  const BoardAndCounter({
    super.key,
    required this.session,
    required this.settings,
    required this.onMove,
    required this.counter,
    this.ordering,
    required this.moves,
    required this.engine,
    required this.engineAsks,
    required this.analysis,
    this.quiet = false,
  });

  final DocumentSession session;
  final SettingsStore settings;
  final EngineAnalysis analysis;

  /// Whether the engine's row stays away until the engine is on
  /// ([WorkspaceHooks.quietBoard]). Its room does not.
  final bool quiet;

  /// The room the engine asks for; 0 where it is not under the board.
  final double engineAsks;

  /// Where a move made on the board or typed goes.
  final ValueChanged<String> onMove;

  /// Whether the game counter sits under the board.
  final bool counter;
  final GameOrdering? ordering;
  final MoveEntry moves;

  /// The engine's lines, under the counter, or its settings while the
  /// notifier it is given says so.
  final Widget Function(ValueNotifier<bool> settingsOpen) engine;

  @override
  State<BoardAndCounter> createState() => _BoardAndCounterState();
}

class _BoardAndCounterState extends State<BoardAndCounter> {
  /// Whether the engine shows its settings in place of its lines, kept for
  /// as long as the board is.
  final _engineSettings = ValueNotifier(false);

  @override
  void dispose() {
    _engineSettings.dispose();
    super.dispose();
  }

  /// The engine in its room; on a quiet board the room stays blank until
  /// the engine is on.
  Widget _engine() => ListenableBuilder(
    listenable: widget.analysis,
    builder: (context, _) => widget.quiet && !widget.analysis.enabled
        ? const SizedBox.shrink()
        : Align(
            alignment: Alignment.topCenter,
            child: _EngineBox(
              child: ShownScrollbars(
                child: SingleChildScrollView(
                  child: widget.engine(_engineSettings),
                ),
              ),
            ),
          ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, engine) => _Column(
      engineAsks: widget.engineAsks,
      board: _ColumnBoard(
        session: widget.session,
        settings: widget.settings,
        analysis: widget.analysis,
        onMove: widget.onMove,
      ),
      typed: ListenableBuilder(
        listenable: widget.session.anyChange,
        builder: (context, _) => MoveField(
          entry: widget.moves,
          fen: widget.session.cursor.boardFen,
          onMove: widget.session.cursor.commentLine.value == null
              ? widget.onMove
              : null,
        ),
      ),
      // A document that is not one game of a file has none to count.
      counter: widget.counter && widget.session.game != null
          ? GameCounter(session: widget.session, ordering: widget.ordering)
          : null,
      engine: engine,
    ),
    child: widget.engineAsks == 0 ? null : _engine(),
  );
}

/// The engine's outline, around as much of its room as it takes: drawn over
/// its last pixels, so that its rows are where they were.
class _EngineBox extends StatelessWidget {
  const _EngineBox({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outline),
      borderRadius: BorderRadius.circular(readingCardRadius),
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(readingCardRadius),
      child: child,
    ),
  );
}

/// The board at its size with the game counter, where there is one, and the
/// engine's room right under it, and over them the box of a move being typed.
/// Whose board it is makes no difference to where it stands.
class _Column extends StatelessWidget {
  const _Column({
    required this.engineAsks,
    required this.board,
    required this.typed,
    this.counter,
    this.engine,
  });

  final double engineAsks;
  final Widget board;
  final Widget typed;
  final Widget? counter;
  final Widget? engine;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final side = min(room.maxWidth, boardSideIn(room.maxHeight, engineAsks));
      final above = counter == null ? underBoardGap : underBoardHeight;
      // A board the width holds back leaves the engine all it asks for.
      final engineRoom = engineRoomIn(
        room.maxHeight - side - above,
        engineAsks,
      );
      return Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          // A low pane squeezes the board, not what is read under it.
          width: max(side, min(room.maxWidth, underBoardMinWidth)),
          child: Stack(
            children: [
              Column(
                children: [
                  SizedBox(width: side, child: board),
                  const SizedBox(height: underBoardGap),
                  if (counter case final counter?)
                    SizedBox(
                      height: navRowHeight,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: counter,
                      ),
                    ),
                  if (engine case final engine?)
                    SizedBox(height: engineRoom, child: engine),
                ],
              ),
              Positioned.fill(
                child: CustomSingleChildLayout(
                  delegate: _UnderBoard(side + underBoardGap),
                  child: typed,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Puts the box of a typed move [top] down, right under the board and over
/// the whole row there, so nothing moves for it and no half of a word shows
/// beside it; higher where it would not fit.
class _UnderBoard extends SingleChildLayoutDelegate {
  const _UnderBoard(this.top);

  final double top;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.copyWith(minHeight: 0);

  @override
  Offset getPositionForChild(Size size, Size child) =>
      Offset(0, max(0, min(top, size.height - child.height)));

  @override
  bool shouldRelayout(_UnderBoard old) => old.top != top;
}

/// The board of the column, showing the session at its cursor.
class _ColumnBoard extends StatelessWidget {
  const _ColumnBoard({
    required this.session,
    required this.settings,
    required this.analysis,
    required this.onMove,
  });

  final DocumentSession session;
  final SettingsStore settings;
  final EngineAnalysis analysis;
  final ValueChanged<String> onMove;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      session.anyChange,
      settings,
      analysis.threat,
    ]),
    // A comment's line on the board is read, not played on.
    builder: (context, _) {
      final keeps = drawsIntoComment(session);
      return BoardView(
        fen: session.cursor.boardFen,
        orientation: session.orientation,
        lastMove: session.cursor.boardLastMove,
        onMove: onMove,
        movable: session.cursor.commentLine.value == null,
        coordinates: settings.value.boardCoordinates,
        shapes: shapesOnBoard(session),
        threat: threatOnBoard(session, analysis.threat.value),
        pointed: session.shownTo == null ? session.cursor.pointed : null,
        onDraw: keeps ? (shape) => drawIntoComment(session, shape) : null,
      );
    },
  );
}

/// The board while another owner holds it: its position alone, the size of the document's board it stands in for.
class ClaimedBoard extends StatelessWidget {
  const ClaimedBoard({
    super.key,
    required this.claim,
    required this.settings,
    required this.moves,
    required this.engineAsks,
  });

  final BoardClaim claim;
  final SettingsStore settings;
  final MoveEntry moves;

  /// The room the engine has under the document's board, kept blank here.
  final double engineAsks;

  @override
  Widget build(BuildContext context) => _Column(
    engineAsks: engineAsks,
    board: ListenableBuilder(
      listenable: settings,
      builder: (context, _) => BoardView(
        fen: claim.fen,
        orientation: claim.orientation,
        lastMove: claim.lastMove,
        onMove: claim.onMove ?? _still,
        movable: claim.onMove != null,
        shapes: claim.shapes,
        badge: claim.badge,
        slide: claim.slide,
        pointed: claim.pointed,
        coordinates: settings.value.boardCoordinates,
      ),
    ),
    typed: MoveField(entry: moves, fen: claim.fen, onMove: claim.onMove),
  );

  static void _still(String uci) {}
}
