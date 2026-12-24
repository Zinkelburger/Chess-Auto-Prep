import 'dart:async';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/chess/pv_text.dart';
import 'package:chess_auto_prep/chess/tactics/right_answers.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/right_answers_check.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/audit_fixture.dart';
import '../support/scripted_engine.dart';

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

  test('where all five lines are right, there may be more: that is kept, and '
      'no more are ranked', () async {
    const good = ['e2e4', 'd2d4', 'g1f3', 'c2c4', 'b1c3', 'g2g3', 'b2b3'];
    final engine = scoring({for (final uci in good) uci: 20});
    final found = await findRightAnswers(engine, Fen.initial, const ['e4']);
    expect(found, [
      ['e4', 'd4', 'Nf3', 'c4', 'Nc3', moreAnswers],
    ]);
    expect(engine.asked, hasLength(1));
  });

  test('past the turns the caller asked for, none are looked at', () async {
    const good = ['e2e4', 'd2d4', 'g1f3', 'c2c4', 'b1c3'];
    final engine = scoring({for (final uci in good) uci: 20});
    await findRightAnswers(engine, Fen.initial, const [
      'e4',
      'e5',
      'Nf3',
    ], upTo: 3);
    expect(engine.asked, hasLength(1));
  });

  test('one move is judged against the best alone', () async {
    TableEngine engine(int reply) => TableEngine({
      Fen.initial.position: [('e2e4', 30)],
      const Fen(
        'rnbqkbnr/pppppppp/8/8/8/6P1/PPPPPP1P/RNBQKBNR b KQkq - 0 1',
      ).position: [
        ('e7e5', reply),
      ],
    });
    final g3 = pvMoves(Fen.initial, const ['g2g3']).single;
    Future<bool?> right(int reply) async => (await RightAnswersCheck(
      () async => Started(engine(reply)),
    ).judge(Fen.initial, g3)).right;
    expect(await right(-10), isTrue);
    expect(await right(40), isFalse);
  });

  testWidgets('ranking that takes too long leaves the stored moves and that '
      'there may be more; an engine that never came up leaves nothing', (
    tester,
  ) async {
    final engine = ScriptedEngine();
    final slow = RightAnswersCheck(
      () async => Started(engine),
    ).find(Fen.initial, const ['e4', 'e5', 'Nf3']);
    await tester.pump(const Duration(seconds: 11));
    expect((await slow).answers, [
      ['e4', moreAnswers],
      ['Nf3', moreAnswers],
    ]);
    expect(engine.quitCalled, isTrue);
    final never = RightAnswersCheck(
      () => Completer<EngineStart>().future,
    ).find(Fen.initial, const ['e4']);
    await tester.pump(const Duration(seconds: 11));
    expect((await never).answers, isNull);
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
