import 'dart:async';

import 'package:dartchess/dartchess.dart' show Position;

import '../chess/fen.dart';
import '../chess/generation/eval.dart' show mateBaseCp;
import '../chess/generation/legal_moves.dart';
import '../chess/pgn/tree_edit.dart' show positionOf;
import '../chess/pv_text.dart';
import '../chess/tactics/right_answers.dart';
import '../diagnostics/log.dart';
import 'engine.dart';
import 'engine_supervisor.dart';
import 'fixed_depth.dart';

/// The depth the right moves of a puzzle are found at: the review's own, so
/// a puzzle checked later is judged as one checked when it was made.
const answersDepth = 15;

/// How many moves are ranked at each turn. Five settle most positions; where
/// all five are right there may be more ([moreAnswers]), and ranking them
/// all would take minutes.
const _ranked = 5;

/// The moves that answer at each of the solver's turns along [answer] from
/// [fen] ([answersAmong]), the stored one first; null when the engine
/// stopped before it could say. With more than [upTo] first moves found the
/// later turns are left, as the caller has seen enough.
Future<RightAnswers?> findRightAnswers(
  Engine engine,
  Fen fen,
  List<String> answer, {
  bool mate = false,
  int? upTo,
}) async {
  final turns = <List<String>>[];
  for (final (at, position) in turnsOf(fen, answer).indexed) {
    final right = await _rightAt(
      engine,
      position,
      // A mate missed is missed at the first move; after it the line mates
      // or wins as it does.
      mate: mate && at == 0,
    );
    if (right == null) return null;
    final stored = answer[at * 2];
    turns.add([
      stored,
      for (final san in right)
        if (san != stored) san,
    ]);
    if (at == 0 && upTo != null && turns.first.length > upTo) return turns;
  }
  return turns;
}

Future<List<String>?> _rightAt(
  Engine engine,
  Fen fen, {
  required bool mate,
}) async {
  final position = positionOf(fen);
  if (position == null) return null;
  final lines = await fixedDepthLines(
    engine,
    position,
    count: _ranked,
    depth: answersDepth,
  );
  if (lines == null) return null;
  final right = answersAmong(lines, mate: mate);
  return [
    for (final line in right) ...pvMoves(fen, [line.uci]).map((m) => m.san),
    if (right.length == lines.length &&
        lines.length < legalMovesOf(position).length)
      moreAnswers,
  ];
}

/// Whether [move] answers at [fen] as well as the best move there does
/// ([answersBeside]), from one search of each; null when the engine stopped
/// before it could say.
Future<bool?> answersToo(
  Engine engine,
  Fen fen,
  PvMove move, {
  bool mate = false,
}) async {
  final (position, after) = (positionOf(fen), positionOf(move.after));
  if (position == null || after == null) return null;
  Future<int?> worth(Position position) async => (await fixedDepthLines(
    engine,
    position,
    count: 1,
    depth: answersDepth,
  ))?.firstOrNull?.cp;
  final best = await worth(position);
  if (best == null) return null;
  final reply = after.isGameOver
      ? (after.isCheckmate ? -mateBaseCp : 0)
      : await worth(after);
  return reply == null ? null : answersBeside(best, -reply, mate: mate);
}

/// One cancellable question about a puzzle, [findRightAnswers] or
/// [answersToo], to a private, supervised engine.
final class RightAnswersCheck {
  RightAnswersCheck(
    this._launch, {
    this.patience = const Duration(seconds: 10),
  });

  final Future<EngineStart> Function() _launch;
  final Duration patience;
  Engine? _engine;
  bool _cancelled = false;

  /// The right answers, or why there are none. Where ranking the moves takes
  /// too long only the stored ones are known, and [moreAnswers].
  Future<({RightAnswers? answers, String problem})> find(
    Fen fen,
    List<String> answer, {
    bool mate = false,
  }) async {
    final (:said, :problem) = await _ask(
      (engine) => findRightAnswers(engine, fen, answer, mate: mate),
      slow: () => [
        for (final (at, _) in turnsOf(fen, answer).indexed)
          [answer[at * 2], moreAnswers],
      ],
    );
    return (answers: said, problem: problem);
  }

  /// Whether [move] at [fen] answers too, or why nobody can say.
  Future<({bool? right, String problem})> judge(
    Fen fen,
    PvMove move, {
    bool mate = false,
  }) async {
    final (:said, :problem) = await _ask(
      (engine) => answersToo(engine, fen, move, mate: mate),
    );
    return (right: said, problem: problem);
  }

  Future<({T? said, String problem})> _ask<T>(
    Future<T?> Function(Engine) question, {
    T Function()? slow,
  }) async {
    try {
      return await _answer(question).timeout(patience);
    } on TimeoutException {
      // An engine that never came up says nothing of the position.
      if (slow != null && _engine != null && !_cancelled) {
        return (said: slow(), problem: '');
      }
      return _none(_unfinished);
    } on Object catch (error) {
      if (!_cancelled) log.w('find the answers of a puzzle', error);
      return _none(_unfinished);
    } finally {
      await cancel();
    }
  }

  static const _unfinished = 'The engine could not finish the check.';

  static ({Null said, String problem}) _none(String problem) =>
      (said: null, problem: problem);

  Future<({T? said, String problem})> _answer<T>(
    Future<T?> Function(Engine) question,
  ) async {
    if (_cancelled) return _none('Check cancelled.');
    final started = await _launch();
    if (started case StartFailed(:final reason)) {
      log.w('start the engine that checks a puzzle', reason);
      return _none(reason);
    }
    final engine = (started as Started).engine;
    if (_cancelled) {
      await _quit(engine);
      return _none('Check cancelled.');
    }
    _engine = engine;
    final said = await question(engine);
    if (_cancelled) return _none('Check cancelled.');
    return said == null ? _none(_unfinished) : (said: said, problem: '');
  }

  /// Also covers a launch completing after cancellation or the deadline.
  Future<void> cancel() async {
    _cancelled = true;
    final engine = _engine;
    _engine = null;
    if (engine != null) await _quit(engine);
  }

  Future<void> _quit(Engine engine) async {
    try {
      await engine.quit();
    } on Object catch (error) {
      log.w('stop the engine that checks a puzzle', error);
    }
  }
}
