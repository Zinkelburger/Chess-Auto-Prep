import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/right_answers_check.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/audit_fixture.dart';

void main() {
  /// Every legal first move at −300 but those of [scores].
  TableEngine scoring(Map<String, int> scores) => TableEngine({
    Fen.initial.position: [
      ...scores.entries.map((e) => (e.key, e.value)),
      for (final move in legalMovesOf(positionOf(Fen.initial)!))
        if (!scores.containsKey(move.uci)) (move.uci, -300),
    ],
  });

  test('the stored move leads, then those as good', () async {
    final engine = scoring({'e2e4': 30, 'd2d4': 28, 'g1f3': 25});
    final found = await findRightAnswers(engine, Fen.initial, const ['d4']);
    expect(found, [
      ['d4', 'e4', 'Nf3'],
    ]);
    expect(engine.asked, hasLength(1), reason: 'five lines settled it');
  });

  test('while the last line asked for is still right, more are asked for, '
      'up to where the caller has seen enough', () async {
    const good = ['e2e4', 'd2d4', 'g1f3', 'c2c4', 'b1c3', 'g2g3', 'b2b3'];
    final engine = scoring({for (final uci in good) uci: 20});
    final all = await findRightAnswers(engine, Fen.initial, const ['e4']);
    expect(all!.single, hasLength(7));
    expect(engine.asked, hasLength(2));
    final some = await findRightAnswers(engine, Fen.initial, const [
      'e4',
    ], upTo: 3);
    expect(some!.single, hasLength(5));
    expect(engine.asked, hasLength(3));
  });

  test('an engine that dies part way found nothing', () async {
    final engine = scoring({'e2e4': 30})..dieAfter = 0;
    expect(await findRightAnswers(engine, Fen.initial, const ['e4']), isNull);
  });

  test('a check lets its engine go, and says why it could not start or was '
      'called off', () async {
    final engine = scoring({'e2e4': 30});
    final done = await RightAnswersCheck(
      () async => Started(engine),
    ).find(Fen.initial, const ['e4']);
    expect(done.answers, [
      ['e4'],
    ]);
    expect(engine.quitCalled, isTrue);

    final failed = await RightAnswersCheck(
      () async => const StartFailed('Stockfish is not installed'),
    ).find(Fen.initial, const ['e4']);
    expect(failed, (answers: null, problem: 'Stockfish is not installed'));

    var launches = 0;
    final cancelled = RightAnswersCheck(() async {
      launches++;
      return Started(engine);
    });
    await cancelled.cancel();
    expect(
      (await cancelled.find(Fen.initial, const ['e4'])).problem,
      'Check cancelled.',
    );
    expect(launches, 0);
  });
}
