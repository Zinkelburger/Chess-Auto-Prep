import 'dart:async';

import 'package:chess_auto_prep/app/environment.dart';
import 'package:chess_auto_prep/chess/bughouse/hivemind.dart';
import 'package:chess_auto_prep/chess/bughouse/hivemind_options.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/engines/engine.dart';
import 'package:chess_auto_prep/engines/hivemind_engine.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_lab.dart';
import 'package:chess_auto_prep/features/bughouse/lab_engine.dart';

/// A search that reported nothing.
const emptyReport = (lines: <JointLine>[], nodes: 0, depth: 0);

/// A Hivemind the test drives. Each search answers [answer] — by default
/// [firstMoves] — at once, or when the test calls [release] while [hold]
/// is on. Every search first reports what it will answer at a quarter of
/// its nodes, as the engine reports while it searches, and [report] sends
/// more reports to the searches waiting.
final class ScriptedHivemind implements Hivemind {
  @override
  String backend = 'ONNX Runtime (CPU)';

  final asked = <HivemindQuestion>[];
  HivemindAnswer Function(HivemindQuestion question) answer = firstMoves;
  bool hold = false;
  int stops = 0;
  final _held =
      <(HivemindQuestion, Completer<HivemindAnswer>, HivemindReports?)>[];
  final _exited = Completer<EngineExit>();

  @override
  Future<HivemindAnswer> search(
    HivemindQuestion question, {
    HivemindReports? onReport,
  }) {
    asked.add(question);
    if (_exited.isCompleted) {
      return Future.value(const HivemindFailed('Hivemind stopped.'));
    }
    if (onReport != null) {
      scheduleMicrotask(() => _report(question, onReport, 4));
    }
    if (!hold) return Future.value(answer(question));
    final done = Completer<HivemindAnswer>();
    _held.add((question, done, onReport));
    return done.future;
  }

  /// Every search waiting reports its lines at its nodes divided by [part].
  void report({int part = 2}) {
    for (final (question, _, onReport) in _held) {
      if (onReport != null) _report(question, onReport, part);
    }
  }

  void _report(HivemindQuestion question, HivemindReports onReport, int part) {
    if (answer(question) case HivemindSearched(
      :final report,
    ) when report.lines.isNotEmpty) {
      onReport((
        lines: [
          for (final line in report.lines)
            (
              rank: line.rank,
              depth: line.depth,
              nodes: line.nodes ~/ part,
              cp: line.cp,
              mate: line.mate,
              pv: line.pv,
            ),
        ],
        nodes: report.nodes ~/ part,
        depth: report.depth,
      ));
    }
  }

  /// Answers every search waiting.
  void release() {
    for (final (question, done, _) in _held) {
      done.complete(answer(question));
    }
    _held.clear();
  }

  int get waiting => _held.length;

  @override
  void stop() {
    stops++;
    if (_held.isNotEmpty) release();
  }

  /// The process goes: every search waiting fails.
  void crash() {
    for (final (_, done, _) in _held) {
      done.complete(const HivemindFailed('Hivemind stopped.'));
    }
    _held.clear();
    if (!_exited.isCompleted) _exited.complete(EngineExit.ended);
  }

  @override
  Future<EngineExit> get exited => _exited.future;

  bool get gone => _exited.isCompleted;

  Future<void> Function()? quitting;

  @override
  Future<void> quit() async {
    await quitting?.call();
    crash();
  }
}

/// A search line for a test: rank [rank], [cp] from the searched team's
/// side, over [nodes], with the actions [pv].
JointLine jointLine(
  int rank,
  List<JointAction> pv, {
  int cp = -200,
  int? mate,
  int nodes = 200,
}) => (
  rank: rank,
  depth: 12,
  nodes: nodes,
  cp: mate == null ? cp : null,
  mate: mate,
  pv: pv,
);

/// An answer playing [lines]' first action, or [best] when given.
HivemindSearched searched(List<JointLine> lines, {JointBest? best}) =>
    HivemindSearched(
      best: best ?? JointPlay(lines.first.pv.first),
      report: (
        lines: lines,
        nodes: lines.fold(0, (most, l) => l.nodes > most ? l.nodes : most),
        depth: 12,
      ),
    );

/// For the team asked, the first three legal moves on each board where it
/// is on move, line i playing the i-th there (the first when a board has
/// fewer) and passing elsewhere, the first scoring cp −200 for the team and
/// each next one 30 worse, over 200 nodes. The first is the answer. No move
/// anywhere: the game is over.
HivemindAnswer firstMoves(HivemindQuestion question) {
  final position = question.position;
  List<String> movesOn(BoardNumber board) =>
      position.mover(board).team == question.team
      ? [for (final m in position.legalMoves(board).take(3)) m.uci]
      : const [];
  final one = movesOn(BoardNumber.one);
  final two = movesOn(BoardNumber.two);
  final count = [one.length, two.length].reduce((a, b) => a > b ? a : b);
  if (count == 0) {
    return const HivemindSearched(best: JointOver(), report: emptyReport);
  }
  String? pick(List<String> moves, int i) =>
      moves.isEmpty ? null : moves[i < moves.length ? i : 0];
  return searched([
    for (var i = 0; i < count; i++)
      jointLine(i + 1, [
        (one: pick(one, i), two: pick(two, i)),
      ], cp: -200 - 30 * i),
  ]);
}

/// The Bughouse mode's outside world for a window test: one scripted
/// engine, no NVIDIA build.
final class ScriptedBughouse {
  /// The engine the last start handed out; a start after it went away
  /// hands out a new one that answers the same way.
  ScriptedHivemind engine = ScriptedHivemind();
  String? startFailure;
  bool offerCpu = false;
  int starts = 0;
  final options = <HivemindOptions>[];

  BughouseOutside get outside => (
    launch: (options, preparing) async {
      starts++;
      this.options.add(options);
      final failure = startFailure;
      if (failure != null) {
        return HivemindStartFailed(failure, offerCpu: offerCpu);
      }
      if (engine.gone) {
        engine = ScriptedHivemind()..answer = engine.answer;
      }
      return HivemindStarted(engine);
    },
    gpu: null,
    nvidia: () async => null,
    builtInProblem: () async => null,
  );
}

/// A lab engine over [lab] that starts [hivemind], or a scripted engine of
/// its own, under the default settings.
LabEngine scriptedLabEngine(BughouseLab lab, {ScriptedHivemind? hivemind}) {
  var engine = hivemind ?? ScriptedHivemind();
  return LabEngine(
    lab: lab,
    options: () => HivemindOptions.defaults,
    startEngine: (preparing) async {
      if (engine.gone) engine = ScriptedHivemind()..answer = engine.answer;
      return HivemindStarted(engine);
    },
  );
}
