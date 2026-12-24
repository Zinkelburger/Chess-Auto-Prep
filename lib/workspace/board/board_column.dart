import 'dart:math';

import 'package:flutter/material.dart';

import '../../chess/fen.dart';
import '../../storage/settings_store.dart';
import '../../ui/listening_state.dart';
import '../../ui/theme.dart';
import '../analysis/engine_analysis.dart';
import '../analysis/engine_pane.dart';
import '../document/document_session.dart';
import '../document/game_ordering.dart';
import '../reading/move_note.dart';
import 'board_claim.dart';
import 'board_view.dart';
import 'game_counter.dart';
import 'move_field.dart';
import 'move_shapes.dart';

/// The largest square board that fits above the engine's lines and the
/// row with the move field and the counter, at the top, and the move's note
/// in what they leave below, when that is enough to read a few lines in.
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
    required this.analysis,
    this.noteEditable = false,
    this.reserveNote,
    this.editing,
    this.quiet = false,
    this.engineInBoard = true,
    this.noteShown,
  });

  final DocumentSession session;
  final SettingsStore settings;
  final EngineAnalysis analysis;
  final bool noteEditable;

  /// Whether the board leaves room for the note under it. By default it
  /// does where the note is edited there; a mode whose note is written
  /// elsewhere for now (the Notes tab) keeps the room, so the board does
  /// not change size as that tab comes and goes.
  final bool? reserveNote;
  final ValueNotifier<bool>? editing;

  /// Told, after the frame, whether the note fits under the board: in a
  /// short window it does not, and the edit strip writes it instead.
  final ValueNotifier<bool>? noteShown;

  /// Whether the engine's row, the move field and an empty note stay away
  /// until they are used ([WorkspaceHooks.quietBoard]).
  final bool quiet;

  /// Whether the engine is under the board. Training has it in its Analysis
  /// pane, and the room under the board stays blank.
  final bool engineInBoard;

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

class _BoardAndCounterState extends State<BoardAndCounter>
    with ListeningState<BoardAndCounter> {
  double _engineRoom = 0;

  /// Whether the engine's room is blank: a quiet board with the engine off.
  bool _engineAway = false;

  /// Whether the engine shows its settings in place of its lines, kept for
  /// as long as the board is.
  final _engineSettings = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _engineRoom = _room();
    _engineAway = _away();
  }

  @override
  void dispose() {
    stopListening();
    _engineSettings.dispose();
    super.dispose();
  }

  /// The engine's room, the same whether it is on, off, paused, showing
  /// its settings or kept out of a hidden answer. Only the number of lines
  /// asked for changes it. The board's size follows it alone, but for a
  /// small quiet board, which has the room while the engine is off.
  double _room() => enginePaneHeight(widget.analysis);

  bool _away() => widget.quiet && !widget.analysis.enabled;

  @override
  void didUpdateWidget(BoardAndCounter oldWidget) {
    super.didUpdateWidget(oldWidget);
    _engineRoom = _room();
    _engineAway = _away();
  }

  @override
  Listenable listenableOf(BoardAndCounter widget) => widget.analysis;

  @override
  void changed() {
    final room = _room();
    final away = _away();
    if (!mounted || room == _engineRoom && away == _engineAway) return;
    setState(() {
      _engineRoom = room;
      _engineAway = away;
    });
  }

  /// The engine in its room; on a quiet board the room stays blank until
  /// the engine is on.
  Widget _engine() => ListenableBuilder(
    listenable: widget.analysis,
    builder: (context, _) =>
        !widget.engineInBoard || widget.quiet && !widget.analysis.enabled
        ? const SizedBox.shrink()
        : SingleChildScrollView(child: widget.engine(_engineSettings)),
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final beside = _boardSide(
          constraints,
          engineRoom: _engineRoom,
          note:
              widget.reserveNote ??
              (widget.editing != null || widget.noteEditable),
        );
        final side = _engineAway ? _comfortable(beside, constraints) : beside;
        // What a board grown into it leaves of the engine's room.
        final engineRoom = min(
          _engineRoom,
          max(0.0, constraints.maxHeight - side - _underBoard),
        );
        final below =
            constraints.maxHeight - side - _underBoard - engineRoom - Space.s;
        _tellNoteShown(below >= moveNoteMinHeight);
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            // A low pane squeezes the board, not what is read under it.
            width: max(side, min(constraints.maxWidth, underBoardMinWidth)),
            child: Column(
              children: [
                SizedBox(
                  width: side,
                  child: _ColumnBoard(
                    session: widget.session,
                    settings: widget.settings,
                    analysis: widget.analysis,
                    onMove: widget.onMove,
                  ),
                ),
                // Room for the field's name on its border.
                const SizedBox(height: Space.m),
                // The move field right under the board it plays on; the
                // engine's room after it keeps its height on or off, so
                // nothing here moves when the engine is switched.
                _navigation(),
                MoveFeedback(entry: widget.moves),
                SizedBox(height: engineRoom, child: _engine()),
                if (below >= moveNoteMinHeight) _note(side, below),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Tells [BoardAndCounter.noteShown] once this layout is over, never
  /// during it.
  void _tellNoteShown(bool shown) {
    final told = widget.noteShown;
    if (told == null || told.value == shown) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.noteShown == told) told.value = shown;
    });
  }

  /// The move's note in the room left under the row, [side] wide.
  Widget _note(double side, double below) => Padding(
    padding: const EdgeInsets.only(top: Space.s),
    child: SizedBox(
      width: side,
      height: below,
      child: MoveNote(
        session: widget.session,
        editable: widget.noteEditable,
        editing: widget.editing,
        quiet: widget.quiet,
      ),
    ),
  );

  Widget _navigation() => SizedBox(
    height: navRowHeight,
    child: Row(
      children: [
        ListenableBuilder(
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
        Expanded(
          child: widget.counter
              ? GameCounter(session: widget.session, ordering: widget.ordering)
              : const SizedBox.shrink(),
        ),
      ],
    ),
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

/// What is always under a board: the gap, the move field and what it says.
const _underBoard = navRowHeight + moveFeedbackHeight + Space.m;

/// How wide a column [height] tall has to be for the largest board that fits
/// in it over its rows and the engine's room.
double boardColumnWidth(double height, EngineAnalysis analysis) {
  final most = max(0.0, height - _underBoard);
  return max(most - enginePaneHeight(analysis), min(most, boardComfortSide));
}

/// [side], or up to [boardComfortSide] where the column has the room once
/// the engine's is counted in.
double _comfortable(double side, BoxConstraints constraints) => max(
  side,
  min(
    boardComfortSide,
    min(constraints.maxWidth, max(0.0, constraints.maxHeight - _underBoard)),
  ),
);

/// How wide the board is over its rows, the engine's room and, where a
/// [note] is written under it, the note's.
double _boardSide(
  BoxConstraints constraints, {
  required double engineRoom,
  required bool note,
}) {
  final most = max(0.0, constraints.maxHeight - _underBoard - engineRoom);
  final noteRoom = note ? moveNoteMinHeight + Space.s : 0.0;
  final side = min(constraints.maxWidth, max(0.0, most - noteRoom));
  // In a short window the board comes before the note's box: a board too
  // small to play on takes the note's room, and the note is written in the
  // Notes tab or the edit strip.
  return side < boardCrampedSide ? min(constraints.maxWidth, most) : side;
}

/// The board while another owner holds it: its position and the move
/// field alone.
class ClaimedBoard extends StatelessWidget {
  const ClaimedBoard({
    super.key,
    required this.claim,
    required this.settings,
    required this.moves,
    this.sizedFor,
  });

  final BoardClaim claim;
  final SettingsStore settings;
  final MoveEntry moves;

  /// The engine whose room, and the note's, are kept free under the board,
  /// so it is as large as the document's board it takes the place of. Null
  /// gives the board the room there is.
  final EngineAnalysis? sizedFor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final sizedFor = this.sizedFor;
        final side = _boardSide(
          constraints,
          engineRoom: sizedFor == null ? 0 : enginePaneHeight(sizedFor),
          note: sizedFor != null,
        );
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: side,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListenableBuilder(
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
                const SizedBox(height: Space.m),
                SizedBox(
                  height: navRowHeight,
                  child: _Typed(
                    moves: moves,
                    fen: claim.fen,
                    onMove: claim.onMove,
                  ),
                ),
                MoveFeedback(entry: moves),
              ],
            ),
          ),
        );
      },
    );
  }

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
