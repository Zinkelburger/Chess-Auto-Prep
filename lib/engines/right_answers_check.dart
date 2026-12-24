import 'dart:async';

import '../chess/fen.dart';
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

/// Every move that answers at each of the solver's turns along [answer]
/// from [fen] ([answersAmong]), the stored one first; null when the engine
/// stopped before it could say.
///
/// Five lines settle most positions. While the last line asked for is still
/// right there may be more, so more are asked for; with [upTo] first moves
/// found the search stops widening, as the caller has seen enough.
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
      upTo: upTo,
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
  required int? upTo,
}) async {
  final position = positionOf(fen);
  if (position == null) return null;
  final legal = legalMovesOf(position).length;
  for (var width = 5; ; width *= 3) {
    final lines = await fixedDepthLines(
      engine,
      position,
      count: width,
      depth: answersDepth,
    );
    if (lines == null) return null;
    final right = answersAmong(lines, mate: mate);
    if (right.length == lines.length &&
        lines.length < legal &&
        (upTo == null || right.length <= upTo)) {
      continue;
    }
    return [
      for (final line in right) ...pvMoves(fen, [line.uci]).map((m) => m.san),
    ];
  }
}

/// One cancellable [findRightAnswers] on a private, supervised engine.
final class RightAnswersCheck {
  RightAnswersCheck(
    this._launch, {
    this.patience = const Duration(seconds: 30),
  });

  final Future<EngineStart> Function() _launch;
  final Duration patience;
  Engine? _engine;
  bool _cancelled = false;

  /// The right answers, or why there are none.
  Future<({RightAnswers? answers, String problem})> find(
    Fen fen,
    List<String> answer, {
    bool mate = false,
  }) async {
    try {
      return await _find(fen, answer, mate).timeout(patience);
    } on Object catch (error) {
      if (!_cancelled) log.w('find the answers of a puzzle', error);
      return _none('The engine could not finish the check.');
    } finally {
      await cancel();
    }
  }

  static ({RightAnswers? answers, String problem}) _none(String problem) =>
      (answers: null, problem: problem);

  Future<({RightAnswers? answers, String problem})> _find(
    Fen fen,
    List<String> answer,
    bool mate,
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
    final found = await findRightAnswers(engine, fen, answer, mate: mate);
    if (_cancelled) return _none('Check cancelled.');
    return found == null
        ? _none('The engine could not finish the check.')
        : (answers: found, problem: '');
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
