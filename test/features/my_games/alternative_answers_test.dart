// What counts as solving a puzzle: any move as good as the stored one,
// looked up once by a small engine and kept in the puzzle.
import 'dart:async';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/tree_edit.dart' show positionOf;
import 'package:chess_auto_prep/chess/tactics/analyzed_games.dart';
import 'package:chess_auto_prep/chess/tactics/mined_set.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle_run.dart';
import 'package:chess_auto_prep/engines/engine_line.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_state.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_trainer.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_engine.dart';
import '../../support/scripted_store.dart';
import '../../support/tactics_fixture.dart';
import '../../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  late ScriptedEngine engine;
  final launches = <(int, int)>[];
  Completer<EngineStart>? pendingStart;

  /// A sitting on puzzle [index] of the set as it was kept before the app
  /// noted right answers, or of [set].
  void sitting(
    void Function(FakeAsync async) body, {
    int index = 3,
    String? set,
  }) => fakeAsync((async) {
    engine = ScriptedEngine();
    launches.clear();
    pendingStart = null;
    w = WindowFixture(
      launchEngine: ({required cores, required memoryMb}) async {
        launches.add((cores, memoryMb));
        return pendingStart?.future ?? Started(engine = ScriptedEngine());
      },
    );
    final text = set ?? uncheckedTacticsSet;
    w.store.documents[tacticsRef] = Opened(text, scriptedRevision(text));
    unawaited(w.settings.update(w.settings.value.copyWith(autoAdvance: false)));
    unawaited(w.tactics.load());
    async.flushMicrotasks();
    // The custom Black puzzle asks for d5 against d4; we try e5.
    unawaited(
      w.trainer.start(
        first: w.tactics.puzzles.firstWhere((p) => p.index == index),
      ),
    );
    async.flushMicrotasks();
    body(async);
    w.dispose();
    async.flushMicrotasks();
  });

  /// Ends the search under way with [scores] by move, best first, and every
  /// other legal move losing a rook.
  void finish(FakeAsync async, Map<String, int> scores, {int depth = 15}) {
    final search = engine.current;
    final lines = [
      ...scores.entries.map((e) => (e.key, e.value)),
      for (final move in legalMovesOf(positionOf(Fen(search.fen.value))!))
        if (!scores.containsKey(move.uci)) (move.uci, -500),
    ];
    for (final (at, (uci, cp)) in lines.take(search.multiPv).indexed) {
      search.emit(
        EngineLine(
          multiPv: at + 1,
          depth: depth,
          score: Centipawns(cp),
          pv: [uci],
        ),
      );
    }
    search.end();
    async.flushMicrotasks();
  }

  String setText() => (w.store.documents[tacticsRef]! as Opened).text;

  test(
    'a move as good as the stored one solves the puzzle, once the answers '
    'are found; the board waits for them',
    () => sitting((async) {
      w.trainer.play('e7e5');
      expect(w.trainer.up!.feedback, isA<CheckingAnswer>());
      expect(w.trainer.up!.waiting, isTrue);
      expect(w.trainer.board.value!.lastMove, 'e7e5');
      expect(w.trainer.board.value!.onMove, isNull);
      w.trainer.play('d7d5');
      async.flushMicrotasks();
      expect(launches, [(1, 64)]);
      expect(engine.current.depth, 15);
      finish(async, {'d7d5': -20, 'e7e5': -45});
      expect(
        w.trainer.up!.feedback,
        isA<AlternativeSolved>()
            .having((f) => f.san, 'played', 'e5')
            .having((f) => f.best, 'best', 'd5'),
      );
      expect(w.trainer.up!.decided, Outcome.solved);
      expect(w.trainer.board.value!.lastMove, 'e7e5');
      expect(engine.quitCalled, isTrue);
      expect(w.session.tree!.children.single.uci, 'd7d5');
      expect(w.session.cursor.value, const NodePath.root());
      expect(w.tactics.at(3)!.stats.successes, 1);
      w.trainer.inspectAlternative();
      expect(w.trainer.board.value, isNull);
      expect(w.session.cursor.boardLastMove, 'e7e5');
      expect(w.session.tree!.children.single.uci, 'd7d5');
    }),
  );

  test(
    'a move that loses what the stored one keeps is wrong',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      finish(async, {'d7d5': -20, 'e7e5': -50});
      expect(w.trainer.up!.feedback, isA<Incorrect>());
      expect(w.trainer.up!.decided, Outcome.failed);
      expect(w.trainer.board.value, isNull);
      expect(w.trainer.up!.waiting, isFalse);
      expect(w.session.cursor.value, const NodePath.root());
    }),
  );

  test(
    'the answers are looked for while the solver thinks and kept with the '
    'puzzle, so no engine is asked about it again',
    () => sitting((async) {
      expect(launches, isEmpty, reason: 'not while stepping through');
      async.elapse(checkDelay);
      expect(launches, hasLength(1));
      finish(async, {'d7d5': -20, 'e7e5': -30, 'g8f6': -25});
      expect(w.trainer.up!.feedback, isNull);
      expect(w.trainer.up!.puzzle.stats.reviews, 0);
      async.elapse(const Duration(seconds: 1));
      expect(setText(), contains('[Answers "d5/e5/Nf6"]'));
      w.trainer.play('g7g5');
      expect(w.trainer.up!.feedback, isA<Incorrect>());
      w.trainer.play('g8f6');
      expect(w.trainer.up!.feedback, isA<AlternativeSolved>());
      expect(w.trainer.up!.decided, Outcome.failed, reason: 'g5 came first');
      expect(launches, hasLength(1));
    }),
  );

  test(
    'a puzzle that knows its answers asks no engine at all',
    () => sitting(
      (async) {
        async.elapse(const Duration(seconds: 1));
        w.trainer.play('g8f6');
        expect(w.trainer.up!.feedback, isA<AlternativeSolved>());
        expect(w.trainer.up!.decided, Outcome.solved);
        expect(launches, isEmpty);
      },
      set: tacticsSet.replaceFirst(
        '[SetUp "1"]\n[Answers "d5"]\n\n1... d5',
        '[SetUp "1"]\n[Answers "d5/Nf6"]\n\n1... d5',
      ),
    ),
  );

  test(
    'the move the game went wrong with is never right, and asks nobody',
    () => sitting(index: 1, (async) {
      w.trainer.play('f7f6');
      expect(w.trainer.up!.feedback, isA<Incorrect>());
      expect(launches, isEmpty);
    }),
  );

  test(
    'any checkmate solves the puzzle, whatever the stored line',
    () => sitting(
      (async) {
        w.trainer.play('a1a8');
        expect(w.trainer.up!.feedback, isA<AlternativeSolved>());
        expect(w.trainer.up!.decided, Outcome.solved);
        expect(launches, isEmpty);
      },
      index: 0,
      set: '''
[Event "Default #1"]
[Result "*"]
[FEN "6k1/5ppp/8/8/8/8/1Q3PPP/R5K1 w - - 0 1"]
[SetUp "1"]

1. Qb8# *
''',
    ),
  );

  test(
    'a shallow search says nothing and does not grade the attempt',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      finish(async, {'d7d5': 0}, depth: 13);
      expect(w.trainer.up!.feedback, isA<AnswerNotChecked>());
      expect(w.trainer.up!.decided, isNull);
      expect(w.trainer.up!.waiting, isFalse);
      expect(w.trainer.board.value, isNull);
      expect(engine.quitCalled, isTrue);
      // Trying again looks again.
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      expect(launches, hasLength(2));
      finish(async, {'d7d5': 0, 'e7e5': 0});
      expect(w.trainer.up!.decided, Outcome.solved);
    }),
  );

  test(
    'a reset takes the move back and keeps the search going',
    () => sitting((async) {
      pendingStart = Completer<EngineStart>();
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      w.trainer.reset();
      expect(w.trainer.up!.feedback, isNull);
      expect(w.trainer.up!.waiting, isFalse);
      pendingStart!.complete(Started(engine));
      async.flushMicrotasks();
      finish(async, {'d7d5': 0, 'e7e5': 0});
      expect(w.trainer.run!.outcomes, isEmpty);
      w.trainer.play('e7e5');
      expect(w.trainer.up!.decided, Outcome.solved);
    }),
  );

  test(
    'a review adding to the set keeps the check of the same puzzle',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      w.session.apply(
        (set) => withMined(
          set,
          const [],
          analyzed: {...analyzedIn(set.preamble), 'lichess_g1'},
        ),
      );
      async.flushMicrotasks();
      expect(w.trainer.up!.feedback, isA<CheckingAnswer>());
      finish(async, {'d7d5': 0, 'e7e5': 0});
      expect(w.trainer.up!.feedback, isA<AlternativeSolved>());
    }),
  );

  test(
    'another puzzle drops the search and quits its engine, also one still '
    'starting',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      final first = engine;
      unawaited(
        w.trainer.show(w.tactics.puzzles.firstWhere((p) => p.index == 0)),
      );
      async.flushMicrotasks();
      expect(first.quitCalled, isTrue);
      expect(w.trainer.up!.puzzle.index, 0);
      expect(w.trainer.up!.feedback, isNull);
      expect(w.trainer.run!.outcomes, isEmpty);
      expect(w.trainer.board.value, isNull);
      pendingStart = Completer<EngineStart>();
      async.elapse(checkDelay);
      unawaited(
        w.trainer.show(w.tactics.puzzles.firstWhere((p) => p.index == 1)),
      );
      async.flushMicrotasks();
      final late = ScriptedEngine();
      pendingStart!.complete(Started(late));
      async.flushMicrotasks();
      expect(late.quitCalled, isTrue);
      expect(late.searches, isEmpty);
    }),
  );

  test(
    'closing calls the search off without grading; going on looks again',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      final first = engine;
      w.trainer.suspend();
      async.flushMicrotasks();
      expect(first.quitCalled, isTrue);
      expect(w.trainer.up!.waiting, isFalse);
      w.trainer.resume();
      async.elapse(checkDelay);
      expect(launches, hasLength(2));
      w.trainer.play('d7d5');
      expect(w.trainer.up!.decided, Outcome.solved);
    }),
  );

  test(
    'where ranking the moves takes too long the one played is judged against '
    'the best alone, and that nobody ranked them is kept',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.elapse(const Duration(seconds: 11));
      expect(w.trainer.up!.feedback, isA<CheckingAnswer>());
      expect(launches, hasLength(2));
      expect(engine.current.multiPv, 1);
      finish(async, {'d7d5': -20});
      finish(async, {'c2c3': 30});
      expect(w.trainer.up!.feedback, isA<AlternativeSolved>());
      async.elapse(const Duration(seconds: 1));
      expect(setText(), contains('[Answers "d5/e5/*"]'));
      unawaited(
        w.trainer.show(w.tactics.puzzles.firstWhere((p) => p.index == 0)),
      );
      async.flushMicrotasks();
      unawaited(
        w.trainer.show(w.tactics.puzzles.firstWhere((p) => p.index == 3)),
      );
      final before = launches.length;
      async.elapse(const Duration(seconds: 20));
      expect(launches, hasLength(before), reason: 'not ranked again');
      w.trainer.play('e7e5');
      expect(w.trainer.up!.feedback, isA<AlternativeSolved>());
    }),
  );

  test(
    'a stalled engine lets go of the board and is quit',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 21));
      expect(engine.quitCalled, isTrue);
      expect(w.trainer.up!.feedback, isA<AnswerNotChecked>());
      expect(w.trainer.up!.waiting, isFalse);
      expect(w.trainer.run!.outcomes, isEmpty);
    }),
  );

  test(
    'an engine that cannot start leaves the attempt ungraded',
    () => sitting((async) {
      pendingStart = Completer<EngineStart>()
        ..complete(const StartFailed('unavailable'));
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      expect(w.trainer.up!.feedback, isA<AnswerNotChecked>());
      expect(w.trainer.up!.waiting, isFalse);
      expect(w.trainer.run!.outcomes, isEmpty);
    }),
  );

  test(
    'showing the solution takes the move back without counting a solve',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      w.trainer.showSolution();
      expect(w.trainer.up!.feedback, isA<Revealed>());
      expect(w.trainer.board.value, isNull);
      finish(async, {'d7d5': 0, 'e7e5': 0});
      expect(w.trainer.up!.feedback, isA<Revealed>());
      expect(w.trainer.run!.outcomes, isEmpty);
    }),
  );

  test(
    'enabling board analysis also inspects the accepted move',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      finish(async, {'d7d5': 0, 'e7e5': 0});
      unawaited(w.analysis.enable());
      async.flushMicrotasks();
      expect(w.trainer.board.value, isNull);
      expect(w.session.cursor.boardLastMove, 'e7e5');
      expect(w.analysis.position, w.session.cursor.boardFen);
      expect(engine.current.fen, w.session.cursor.boardFen);
    }),
  );

  test(
    'new analysis tab keeps the accepted position and original solution',
    () => sitting((async) {
      w.trainer.play('e7e5');
      async.flushMicrotasks();
      finish(async, {'d7d5': 0, 'e7e5': 0});
      final expected = w.trainer.board.value!.fen;
      w.trainer.inspectAlternative();
      unawaited(w.requests.analysis.newAnalysisBoard());
      async.flushMicrotasks();
      expect(w.session.source, isNull);
      expect(w.session.cursor.fen, expected);
      expect(w.session.tree!.children.map((n) => n.uci), ['d7d5', 'e7e5']);
      expect(w.tactics.at(3)!.answer, ['d5']);
      expect(w.tactics.at(3)!.stats.reviews, 1);
    }),
  );

  test(
    'an illegal move never starts an engine or grades the puzzle',
    () => sitting((async) {
      w.trainer.play('e7e3');
      async.flushMicrotasks();
      expect(launches, isEmpty);
      expect(w.trainer.run!.outcomes, isEmpty);
    }),
  );
}
