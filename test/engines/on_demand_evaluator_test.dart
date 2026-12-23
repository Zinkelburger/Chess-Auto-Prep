import 'package:chess_auto_prep/chess/generation/sources.dart';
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
