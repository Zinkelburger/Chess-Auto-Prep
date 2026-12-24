import 'dart:math';

import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../storage/settings_store.dart';
import '../../ui/listening_state.dart';
import '../../ui/shown_scrollbars.dart';
import '../../ui/text_scale.dart';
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

/// The largest square board that fits over the row with the move field and
/// the counter and the engine's room, at the top.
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

  /// Whether the engine's row and the move field stay away until they are
  /// used ([WorkspaceHooks.quietBoard]). Their room does not.
  final bool quiet;

  /// The room the engine asks for; 0 where it is not under the board.
  final double engineAsks;

  /// Where a move made on the board or typed into the field goes.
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
        : ShownScrollbars(
            child: SingleChildScrollView(child: widget.engine(_engineSettings)),
          ),
  );

  @override
  Widget build(BuildContext context) => _Column(
    engineAsks: widget.engineAsks,
    board: _ColumnBoard(
      session: widget.session,
      settings: widget.settings,
      analysis: widget.analysis,
      onMove: widget.onMove,
    ),
    row: _Navigation(
      moves: widget.moves,
      field: ListenableBuilder(
        listenable: widget.session.anyChange,
        builder: (context, _) => _Typed(
          moves: widget.moves,
          fen: widget.session.cursor.boardFen,
          onMove: widget.session.cursor.commentLine.value == null
              ? widget.onMove
              : null,
          whenUsed: widget.quiet,
        ),
      ),
      counter: widget.counter
          ? GameCounter(session: widget.session, ordering: widget.ordering)
          : null,
    ),
    engine: widget.engineAsks == 0 ? null : _engine(),
  );
}

/// The board at its size with [row] and the engine's room under it. Whose
/// board it is makes no difference to where anything stands.
class _Column extends StatelessWidget {
  const _Column({
    required this.engineAsks,
    required this.board,
    required this.row,
    this.engine,
  });

  final double engineAsks;
  final Widget board;
  final Widget row;
  final Widget? engine;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final side = min(room.maxWidth, boardSideIn(room.maxHeight, engineAsks));
      // A board the width holds back leaves the engine all it asks for.
      final engineRoom = min(
        engineAsks,
        max(0.0, room.maxHeight - side - underBoardHeight),
      );
      return Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          // A low pane squeezes the board, not what is read under it.
          width: max(side, min(room.maxWidth, underBoardMinWidth)),
          child: Column(
            children: [
              SizedBox(width: side, child: board),
              // Room for the field's name on its border.
              const SizedBox(height: Space.m),
              SizedBox(height: navRowHeight, child: row),
              if (engine case final engine?)
                SizedBox(height: engineRoom, child: engine),
            ],
          ),
        ),
      );
    },
  );
}

/// The row under the board: the move field right under the board it plays
/// on, why a typed move was refused, and the game counter at the board's
/// far edge. A board too narrow for both has the refusal in the counter's
/// place for as long as there is one.
class _Navigation extends StatelessWidget {
  const _Navigation({required this.moves, required this.field, this.counter});

  final MoveEntry moves;
  final Widget field;
  final Widget? counter;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final counterRoom = min(
        gameCounterWidth * max(1, textScaleOf(context)),
        max(0.0, room.maxWidth - moveFieldWidth - Space.s),
      );
      final both =
          room.maxWidth - moveFieldWidth - 2 * Space.s - counterRoom >=
          moveFeedbackMinWidth;
      return ValueListenableBuilder(
        valueListenable: moves.problem,
        builder: (context, problem, _) => Row(
          children: [
            field,
            const SizedBox(width: Space.s),
            Expanded(child: MoveFeedback(problem: problem)),
            if (counter case final counter? when both || problem == null)
              SizedBox(width: counterRoom, child: counter),
          ],
        ),
      );
    },
  );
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
        onDraw: keeps ? (shape) => drawIntoComment(session, shape) : null,
      );
    },
  );
}

/// The board while another owner holds it: its position and the move
/// field alone, the size of the document's board it stands in for.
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
        coordinates: settings.value.boardCoordinates,
      ),
    ),
    row: _Navigation(
      moves: moves,
      field: _Typed(moves: moves, fen: claim.fen, onMove: claim.onMove),
    ),
  );

  static void _still(String uci) {}
}

/// The move field at its width, in the row under the board.
class _Typed extends StatelessWidget {
  const _Typed({
    required this.moves,
    required this.fen,
    required this.onMove,
    this.whenUsed = false,
  });

  final MoveEntry moves;
  final Fen fen;
  final ValueChanged<String>? onMove;

  /// Whether the field is seen only while it has the keys or words in it.
  final bool whenUsed;

  @override
  Widget build(BuildContext context) {
    final field = SizedBox(
      width: moveFieldWidth,
      child: Center(
        child: MoveField(entry: moves, fen: fen, onMove: onMove),
      ),
    );
    return whenUsed ? _WhenUsed(moves: moves, child: field) : field;
  }
}

/// The move field seen only while it has the keys or words in it. It keeps
/// its place and stays in the tree either way, so a lesson's letters find it
/// and nothing beside it moves when it comes.
class _WhenUsed extends StatefulWidget {
  const _WhenUsed({required this.moves, required this.child});

  final MoveEntry moves;
  final Widget child;

  @override
  State<_WhenUsed> createState() => _WhenUsedState();
}

class _WhenUsedState extends State<_WhenUsed> with ListeningState<_WhenUsed> {
  bool _used = false;

  @override
  void initState() {
    super.initState();
    _used = _usedNow;
  }

  bool get _usedNow =>
      widget.moves.focus.hasFocus || widget.moves.words.text.isNotEmpty;

  @override
  Listenable listenableOf(_WhenUsed widget) =>
      Listenable.merge([widget.moves.focus, widget.moves.words]);

  @override
  void dispose() {
    stopListening();
    super.dispose();
  }

  @override
  void changed() {
    if (!mounted || _usedNow == _used) return;
    setState(() => _used = _usedNow);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !_used,
    child: Opacity(opacity: _used ? 1 : 0, child: widget.child),
  );
}
