import 'package:dartchess/dartchess.dart' show Setup;
import 'package:flutter/material.dart';

import '../../chess/bughouse/table.dart';
import '../../chess/fen.dart';
import '../../ui/engine_switch.dart';
import '../../ui/game_stepper.dart';
import '../../ui/problem_line.dart';
import '../../ui/progress_line.dart';
import '../../ui/segments.dart';
import '../../ui/theme.dart';
import '../../workspace/board/board_editor.dart';
import 'board_moves.dart';
import 'bughouse_lab.dart';
import 'lab_engine.dart';
import 'lab_lines.dart';
import 'piece_values.dart';

/// The column beside the boards: how many boards, the engine switch with
/// its score, then the moves: with one board its best moves, what one more
/// piece in hand is worth there, and its move list; with two, both boards'
/// move lists side by side in the boards' order, each under its board's
/// name and that board's table of piece values, each board's best moves
/// staying under that board. A game read from a BPGN has a row over the
/// moves saying which it is. Every row keeps its height whether the engine
/// is on or off; the tables of piece values are there only while it is on,
/// at their full height from the start.
class LabPanel extends StatelessWidget {
  const LabPanel({super.key, required this.lab, required this.engine});

  final BughouseLab lab;
  final LabEngine engine;

  @override
  Widget build(BuildContext context) {
    // The engine reports a few times a second; only its bar and lines
    // follow it, not the move lists under them.
    return ListenableBuilder(
      listenable: lab,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BoardsSwitch(lab: lab),
          const SizedBox(height: Space.s),
          ListenableBuilder(
            listenable: engine,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _EngineBar(engine: engine, single: lab.single),
                if (lab.single) ...[
                  BoardLineRows(
                    lab: lab,
                    lines: engine.lines,
                    board: BoardNumber.one,
                  ),
                  if (engine.on)
                    _Values(engine: engine, board: BoardNumber.one),
                ],
              ],
            ),
          ),
          _ProblemLine(lab: lab),
          if (lab.game != null || lab.gameCount > 1) _GameRow(lab: lab),
          Expanded(
            child: lab.single
                ? BoardMoves(lab: lab, board: BoardNumber.one)
                : _BothMoves(lab: lab, engine: engine),
          ),
        ],
      ),
    );
  }
}

class _BoardsSwitch extends StatelessWidget {
  const _BoardsSwitch({required this.lab});

  final BughouseLab lab;

  /// The switch at the left and `Edit board` at the right, which goes
  /// under it when the panel is too narrow for both.
  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    spacing: Space.s,
    runSpacing: Space.s,
    children: [
      Segments<LabBoards>(
        segments: const [
          ButtonSegment(
            value: LabBoards.one,
            label: Text('1 board'),
            tooltip: 'Analyse board 1 alone; its partner board stays as it is',
          ),
          ButtonSegment(
            value: LabBoards.two,
            label: Text('2 boards'),
            tooltip: 'Analyse both boards of the game',
          ),
        ],
        selected: lab.boards,
        onChanged: (picked) => lab.showBoards(picked),
      ),
      Tooltip(
        message: lab.single
            ? 'Place, move or remove pieces on the board'
            : 'Place, move or remove pieces on ${lab.focus.label.toLowerCase()}',
        child: OutlinedButton(
          onPressed: () => _edit(context),
          child: const Text('Edit position…'),
        ),
      ),
    ],
  );

  /// The board in the board editor, its hands left as they are.
  Future<void> _edit(BuildContext context) async {
    final board = lab.single ? BoardNumber.one : lab.focus;
    final fen = await showBoardEditor(
      context,
      initial: Fen(_withoutHands(lab.position.board(board).fen)),
      title: lab.single
          ? 'Edit the board'
          : 'Edit ${board.label.toLowerCase()}',
      orientation: lab.bottom(board),
    );
    if (fen == null || !context.mounted) return;
    lab.editBoard(board, Setup.parseFen(fen.value));
  }
}

/// Which game is on the boards, over its moves: `‹ [n] of N ›` when its
/// file holds several, then what its tags say of it and how it ended, all
/// of it on hover.
class _GameRow extends StatelessWidget {
  const _GameRow({required this.lab});

  final BughouseLab lab;

  @override
  Widget build(BuildContext context) {
    final heading = lab.game?.heading ?? '';
    return SizedBox(
      height: labGameRowHeight,
      child: Row(
        children: [
          if (lab.gameCount > 1) ...[
            SizedBox(
              width: labGameStepperWidth,
              child: GameStepper(
                at: lab.gameAt,
                total: lab.gameCount,
                onShow: lab.showGame,
                alignment: MainAxisAlignment.start,
              ),
            ),
            const SizedBox(width: Space.s),
          ],
          Expanded(
            child: Tooltip(
              message: heading,
              child: Text(
                heading,
                style: Theme.of(context).textTheme.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// [board]'s table of what one more piece in hand is worth, as the engine
/// has it for the table shown, or empty when the side to move there is
/// checkmated: the partner board's search still prints a table for it, of
/// zeros, since every probe of it ends at the mate.
class _Values extends StatelessWidget {
  const _Values({required this.engine, required this.board});

  final LabEngine engine;
  final BoardNumber board;

  @override
  Widget build(BuildContext context) {
    final (:values, :awaiting) = engine.valuesOn(board);
    final position = engine.lab.position;
    return PieceValuesTable(
      board: board,
      values: values,
      awaiting: awaiting,
      mated: position.board(board).isCheckmate ? position.turn(board) : null,
    );
  }
}

/// Both boards' move lists side by side, each under its board's name and,
/// while the engine is on, its table of piece values, in the order the
/// boards stand.
class _BothMoves extends StatelessWidget {
  const _BothMoves({required this.lab, required this.engine});

  final BughouseLab lab;
  final LabEngine engine;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final board in BoardNumber.values) ...[
          if (board == BoardNumber.two) const SizedBox(width: Space.l),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: labBoardLabelHeight,
                  child: Text(
                    board.label,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                ListenableBuilder(
                  listenable: engine,
                  builder: (context, _) => engine.on
                      ? _Values(engine: engine, board: board)
                      : const SizedBox.shrink(),
                ),
                Expanded(
                  child: BoardMoves(lab: lab, board: board),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// A crazyhouse FEN as plain chess: no hands, no promoted marks.
String _withoutHands(String fen) =>
    fen.replaceFirst(RegExp(r'\[[^\]]*\]'), '').replaceAll('~', '');

/// The switch, the score, the engine's name with the size of the search
/// shown, and a thin bar while it runs that fills as its time goes.
class _EngineBar extends StatelessWidget {
  const _EngineBar({required this.engine, required this.single});

  final LabEngine engine;
  final bool single;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lines = engine.lines;
    final (String status, Color colour) = switch (lines) {
      LinesStopped(:final reason) => (reason, scheme.error),
      LinesOn(nodes: final nodes?) => (
        'HypeBeast · ${_thousands(nodes)} ${nodes == 1 ? 'node' : 'nodes'}',
        scheme.onSurfaceVariant,
      ),
      _ => ('HypeBeast', scheme.onSurfaceVariant),
    };
    final score = lines is LinesOn && lines.nodes != null
        ? lines.score.text
        : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: engineBarHeight,
          child: Row(
            children: [
              Tooltip(
                message: engine.on ? 'Turn engine off' : 'Turn engine on',
                child: EngineSwitch(
                  value: engine.on,
                  onChanged: (_) => engine.toggle(),
                ),
              ),
              const SizedBox(width: Space.s),
              Tooltip(
                message: scoreHint(single: single),
                child: SizedBox(
                  width: labPearlWidth,
                  child: Text(score, style: labPearlText),
                ),
              ),
              Expanded(
                child: Text(
                  status,
                  style: TextStyle(color: colour),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        ProgressLine(
          active: lines is LinesOn && lines.thinking,
          value: lines is LinesOn ? lines.progress : null,
        ),
      ],
    );
  }
}

String _thousands(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

/// Why the last move, step or paste was refused, in a line that keeps its
/// height when there is nothing to say.
class _ProblemLine extends StatelessWidget {
  const _ProblemLine({required this.lab});

  final BughouseLab lab;

  @override
  Widget build(BuildContext context) => ProblemLine(switch (lab.problem) {
    final problem? => _refused(problem),
    null => null,
  });

  static String _refused(TableRefusal refusal) => switch (refusal) {
    DropRefused() => 'That drop is not legal.',
    NotOnMove(:final side, :final board) =>
      'It is not ${side.name}’s turn on ${board.label.toLowerCase()}.',
    MoveRefused(:final uci) => '$uci is not legal here.',
    LineMisfits() => 'That line no longer fits the position.',
    PositionRefused(:final reason) => reason,
    MovesRefused(token: null, file: null) => 'No bughouse moves to paste.',
    MovesRefused(token: null, :final file?) => 'No bughouse moves in $file.',
    MovesRefused(:final token?, file: null) =>
      'Not pasted: $token does not play.',
    MovesRefused(:final token?, :final file?) =>
      'Not opened: $token in $file does not play.',
    FileUnread(:final file) => '$file could not be read.',
    StepRefused(:final move) =>
      'Can’t step there: ${move.san} on ${move.board.label.toLowerCase()} '
          'would have no piece to drop.',
    DeleteRefused(:final move) =>
      'Can’t delete: ${move.san} on ${move.board.label.toLowerCase()} '
          'would have no piece to drop.',
  };
}
