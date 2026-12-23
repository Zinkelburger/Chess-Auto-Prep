import 'package:chess_auto_prep/chess/generation/sources.dart';
import 'package:chess_auto_prep/engines/engine_line.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/on_demand_evaluator.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_engine.dart';

void main() {
  late ScriptedEngine engine;
  late int starts;
  late OnDemandEvaluator evaluator;
  setUp(() {
    engine = ScriptedEngine();
    starts = 0;
    evaluator = OnDemandEvaluator(() async {
      starts++;
      return Started(engine);
    }, depth: 30);
  });

  test('starts no engine until it is asked, and only one', () async {
    await evaluator.quit();
    expect(starts, 0);

    final used = OnDemandEvaluator(() async {
      starts++;
      return Started(engine);
    }, depth: 30);
    for (var i = 0; i < 2; i++) {
      final asked = used.evaluate(Chess.initial);
      await pumpEventQueue();
      engine.current.end();
      await asked;
    }
    expect(starts, 1);
  });

  test('a question under way when it quits has no answer', () async {
    final asked = evaluator.evaluate(Chess.initial);
    await pumpEventQueue();
    await evaluator.quit();
    expect(await asked, isA<EvaluationUnavailable>());
    expect(engine.quitCalled, isTrue);
    expect(
      await evaluator.evaluate(Chess.initial),
      isA<EvaluationUnavailable>(),
    );
    expect(engine.searches, hasLength(1));
  });

  test('a search that has run long enough counts at the depth it reached, and '
      'the engine is there for the next question', () async {
    EngineLine line(int depth, int cp) => EngineLine(
      multiPv: 1,
      depth: depth,
      score: Centipawns(cp),
      pv: const ['e2e4'],
    );
    final hurried = OnDemandEvaluator(
      () async => Started(engine),
      depth: 30,
      enough: (after: Duration.zero, depth: 20),
    );
    final asked = hurried.evaluate(Chess.initial);
    await pumpEventQueue();
    engine.current.emit(line(19, 10));
    await pumpEventQueue();
    expect(engine.current.stopped, isFalse, reason: 'not deep enough yet');
    engine.current.emit(line(21, 30));
    await pumpEventQueue();
    expect(engine.current.stopped, isTrue);
    engine.current.end();
    final answer = await asked as Evaluated;
    expect((answer.depth, answer.eval.cp), (21, 30));

    final next = hurried.evaluate(Chess.initial);
    await pumpEventQueue();
    engine.current
      ..emit(line(30, 5))
      ..end();
    expect((await next as Evaluated).depth, 30);
    expect(engine.quitCalled, isFalse);
  });

  test('an engine still starting when it quits is ended, not left', () async {
    final asked = evaluator.evaluate(Chess.initial);
    await evaluator.quit();
    expect(await asked, isA<EvaluationUnavailable>());
    expect(engine.searches, isEmpty);
    expect(engine.quitCalled, isTrue);
  });

  test('an engine that does not start says why', () async {
    final none = OnDemandEvaluator(
      () async => const StartFailed('no Stockfish here'),
      depth: 30,
    );
    final answer = await none.evaluate(Chess.initial);
    expect((answer as EvaluationUnavailable).reason, 'no Stockfish here');
    await none.quit();
  });
}
