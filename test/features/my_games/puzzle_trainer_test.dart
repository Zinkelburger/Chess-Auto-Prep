import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle_queue.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle_run.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_state.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_trainer.dart';
import 'package:chess_auto_prep/features/my_games/tactics_set.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/my_games_parts.dart';
import '../../support/scripted_store.dart';
import '../../support/tactics_fixture.dart';
import '../../support/window_fixture.dart';

/// A sitting of puzzles over the real session, requests and saver, with a
/// scripted store holding the set and a fortnight's window on the queue:
/// #1 (Black, two moves to find), #0 (White, mate in one), #3 (custom).
void main() {
  late WindowFixture w;

  /// Runs [body] in fake time with a fresh window, the set read: [set], or
  /// the usual one.
  void sitting(void Function(FakeAsync async) body, {String? set}) =>
      fakeAsync((async) {
        w = WindowFixture();
        if (set != null) {
          w.store.documents[tacticsRef] = Opened(set, scriptedRevision(set));
        }
        unawaited(
          w.settings.update(
            w.settings.value.copyWith(puzzles: const PuzzleFilter(days: 14)),
          ),
        );
        unawaited(w.tactics.load());
        async.flushMicrotasks();
        body(async);
        w.dispose();
      });

  String setText() => (w.store.documents[tacticsRef]! as Opened).text;

  /// The text of game [index] of the set as it is on disk now.
  String gameOnDisk(int index) => setText()
      .split('[Event ')
      .where((g) => g.startsWith('"Default'))
      .toList()[index];

  void begin(FakeAsync async) {
    unawaited(w.trainer.start());
    async.flushMicrotasks();
  }

  test(
    'continuing a parked session preserves its puzzle and scored results',
    () => sitting((async) {
      begin(async);
      w.trainer.play('f7f6');
      final first = w.trainer.up!.puzzle.fen;
      final results = Map.of(w.trainer.run!.outcomes);
      expect(results[first], Outcome.failed);
      w.trainer.putDown();
      unawaited(w.trainer.continueSession());
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.fen, first);
      expect(w.trainer.run!.outcomes, results);
      final up = w.trainer.up;
      unawaited(w.trainer.continueSession());
      async.flushMicrotasks();
      expect(w.trainer.up, same(up), reason: 'a visible puzzle is not reset');
    }),
  );

  test(
    'Continue returns to the revisited puzzle after document replacement',
    () => sitting((async) {
      unawaited(w.requests.open(kidMain));
      async.flushMicrotasks();
      w.requests.toPuzzles();
      async.flushMicrotasks();
      begin(async);
      final first = w.trainer.up!.puzzle.fen;
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.fen, isNot(first));
      unawaited(w.trainer.previous());
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.fen, first);
      w.requests.switchTo(Mode.repertoires);
      async.flushMicrotasks();
      expect(w.session.source, kidMain);
      w.trainer.putDown();
      w.requests.toPuzzles();
      async.flushMicrotasks();
      expect(w.trainer.up, isNull);
      unawaited(w.trainer.continueSession());
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.fen, first);
    }),
  );

  test(
    'play puts the first of the queue on the board with its answer '
    'hidden',
    () => sitting((async) {
      expect([for (final p in w.tactics.queue) p.index], [1, 0, 3]);
      begin(async);
      expect(w.session.source, tacticsRef);
      expect(w.session.game, 1);
      expect(w.trainer.up?.puzzle.index, 1);
      expect(w.session.shownTo, const NodePath.root());
      // The answer is not one arrow key away.
      w.session.cursor.forward();
      expect(w.session.cursor.value, const NodePath.root());
    }),
  );

  test(
    'a wrong move is said, left off the board and counts as the '
    'attempt',
    () => sitting((async) {
      begin(async);
      w.trainer.play('d7d5');
      expect(w.trainer.up?.feedback, isA<Incorrect>());
      expect((w.trainer.up!.feedback! as Incorrect).san, 'd5');
      expect(w.session.cursor.value, const NodePath.root());
      async.elapse(Duration.zero);
      expect(gameOnDisk(1), contains('[ReviewCount "1"]\n[SuccessCount "0"]'));
      expect(w.trainer.run?.outcomes.values, [Outcome.failed]);
    }),
  );

  test(
    'a result that could not be written is no longer said once one is',
    () => sitting((async) {
      final text = setText();
      w.store.documents[tacticsRef] = Opened(
        text,
        scriptedRevision(text),
        readOnly: 'The file is read-only.',
      );
      begin(async);
      w.trainer.play('d7d5');
      expect(w.trainer.up!.saveProblem, 'The file is read-only.');
      w.store.documents[tacticsRef] = Opened(text, scriptedRevision(text));
      unawaited(w.session.reloadFromDisk());
      async.flushMicrotasks();
      expect(w.trainer.up!.saveProblem, isNotNull);
      w.trainer.rate(3);
      expect(w.trainer.up!.saveProblem, isNull);
      async.elapse(Duration.zero);
      expect(gameOnDisk(1), contains('[StarRating "3"]'));
    }),
  );

  test(
    'a puzzle whose position is written short is gone back to, and one picked '
    'from the list after it is the one that comes up',
    () => sitting((async) {
      begin(async);
      final short = w.trainer.up!.puzzle;
      expect(short.index, 1);
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.index, 0);
      unawaited(w.trainer.previous());
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.index, 1);
      unawaited(w.trainer.show(w.tactics.at(3)!));
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.index, 3);
    }, set: tacticsSet.replaceFirst('b KQkq - 0 1"]', 'b KQkq -"]')),
  );

  test(
    'coming back while the set cannot be read leaves the sitting waiting',
    () => sitting((async) {
      begin(async);
      w.trainer.play('d7d5');
      final results = Map.of(w.trainer.run!.outcomes);
      async.elapse(Duration.zero);
      unawaited(w.requests.open(kidMain));
      async.flushMicrotasks();
      w.trainer.putDown();
      final set = w.store.documents[tacticsRef]!;
      w.store.documents[tacticsRef] = const Unreadable('busy');
      unawaited(w.tactics.load());
      async.flushMicrotasks();
      expect(w.tactics.state, isA<SetUnreadable>());

      w.trainer.comeBack();
      async.flushMicrotasks();
      expect(w.trainer.recap, isNull);
      expect(w.trainer.run?.outcomes, results);

      w.store.documents[tacticsRef] = set;
      unawaited(w.tactics.load());
      async.flushMicrotasks();
      unawaited(w.trainer.continueSession());
      async.flushMicrotasks();
      expect(w.trainer.up?.puzzle.index, 1);
    }),
  );

  test(
    'the list is back once the board has the set that could not be read',
    () => sitting((async) {
      unawaited(w.requests.open(tacticsRef, game: 1));
      async.flushMicrotasks();
      unawaited(w.requests.open(kidMain));
      async.flushMicrotasks();
      final set = w.store.documents[tacticsRef]!;
      w.store.documents[tacticsRef] = const Unreadable('busy');
      unawaited(w.tactics.load());
      async.flushMicrotasks();
      expect(w.tactics.state, isA<SetUnreadable>());

      w.store.documents[tacticsRef] = set;
      unawaited(w.requests.open(tacticsRef, game: 1));
      async.flushMicrotasks();
      expect(w.session.source, tacticsRef);
      expect(w.tactics.state, isA<SetReady>());
    }),
  );

  test(
    'a puzzle the set holds damaged is played, and said not to be saved',
    () => sitting((async) {
      begin(async);
      w.trainer.play('e7e5');
      async.elapse(replyDelay);
      w.trainer.play('b8c6');
      expect(w.trainer.up!.decided, Outcome.solved);
      expect(w.trainer.up!.saveProblem, contains('not read whole'));
      async.elapse(Duration.zero);
      expect(gameOnDisk(1), isNot(contains('ReviewCount')));
      expect(w.tactics.at(1)!.stats.standing, PuzzleStanding.unseen);
    }, set: tacticsSet.replaceFirst('2. Nf3 Nc6 *', '2. Nf3 Nc6 3. Qz9 *')),
  );

  test(
    'right moves walk the answer with the reply in between; solving '
    'shows it all and a solve after a miss stays a miss',
    () => sitting((async) {
      begin(async);
      w.trainer.play('d7d5');
      w.trainer.play('e7e5');
      final correct = w.trainer.up!.feedback! as Correct;
      expect((correct.found, correct.of), (1, 2));
      expect(w.trainer.up!.waiting, isTrue);
      // Nothing is taken while the reply is on its way.
      w.trainer.play('b8c6');
      expect(w.session.cursor.value, NodePath.of([0]));
      async.elapse(replyDelay);
      expect(w.session.cursor.value, NodePath.of([0, 0]));
      expect(w.session.shownTo, NodePath.of([0, 0]));
      w.trainer.play('b8c6');
      expect(w.trainer.up!.feedback, isA<Solved>());
      expect(w.trainer.up!.decided, Outcome.failed);
      expect(w.session.shownTo, isNull);
      async.elapse(Duration.zero);
      expect(gameOnDisk(1), contains('[ReviewCount "1"]\n[SuccessCount "0"]'));
    }),
  );

  test(
    'the pending reply is played after an earlier puzzle is deleted',
    () => sitting((async) {
      begin(async);
      final playing = w.trainer.up!.puzzle;
      expect(playing.index, 1);
      w.trainer.play('e7e5');
      expect(w.trainer.up!.waiting, isTrue);

      unawaited(w.tactics.delete(w.tactics.at(0)!));
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.index, 0);
      expect(w.trainer.up!.puzzle.fen, playing.fen);
      async.elapse(replyDelay);
      expect(w.session.cursor.value, NodePath.of([0, 0]));
      expect(w.trainer.up!.waiting, isFalse);
      w.trainer.play('b8c6');
      expect(w.trainer.up!.decided, Outcome.solved);
    }),
  );

  test('a replacement at the same FEN does not inherit a pending reply', () {
    const fen = 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1';
    const set =
        '''
[Event "Default #1"]
[SetUp "1"]
[FEN "$fen"]

1... e5 2. Nf3 *

[Event "Default #2"]
[SetUp "1"]
[FEN "$fen"]

1... c5 2. Nf3 *
''';
    sitting((async) {
      begin(async);
      w.trainer.play('e7e5');
      expect(w.trainer.up!.waiting, isTrue);
      unawaited(w.tactics.delete(w.tactics.at(0)!));
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.answer, ['c5', 'Nf3']);
      expect(w.trainer.up!.waiting, isFalse);
      async.elapse(replyDelay);
      expect(w.session.shownTo, const NodePath.root());
      expect(w.trainer.up!.found, 0);
      expect(w.trainer.run!.outcomes, isEmpty);
      expect(setText(), isNot(contains('ReviewCount')));
    }, set: set);
  });

  test(
    'a clean solve is written as a success, and auto-advance brings the '
    'next puzzle',
    () => sitting((async) {
      begin(async);
      w.trainer.play('e7e5');
      async.elapse(replyDelay);
      w.trainer.play('b8c6');
      expect(w.trainer.up!.decided, Outcome.solved);
      async.elapse(Duration.zero);
      expect(gameOnDisk(1), contains('[ReviewCount "1"]\n[SuccessCount "1"]'));
      async.elapse(advanceDelay);
      expect(w.session.game, 0);
      expect(w.trainer.up?.puzzle.index, 0);
      expect(w.session.shownTo, const NodePath.root());
    }),
  );

  test(
    'disabling auto-advance cancels the pending advance even if enabled again',
    () => sitting((async) {
      begin(async);
      w.trainer.play('e7e5');
      async.elapse(replyDelay);
      w.trainer.play('b8c6');
      async.elapse(const Duration(seconds: 1));
      w.trainer.setAutoAdvance(false);
      async.elapse(advanceDelay);
      expect(w.session.game, 1);
      expect(w.trainer.up?.feedback, isA<Solved>());
      w.trainer.setAutoAdvance(true);
      async.elapse(advanceDelay);
      expect(w.session.game, 1);
    }),
  );

  test(
    'disabling auto-advance during a reply still plays the reply',
    () => sitting((async) {
      begin(async);
      w.trainer.play('e7e5');
      w.trainer.setAutoAdvance(false);
      async.elapse(replyDelay);
      expect(w.session.cursor.value, NodePath.of([0, 0]));
      expect(w.trainer.up?.waiting, isFalse);
      w.trainer.play('b8c6');
      async.elapse(advanceDelay);
      expect(w.session.game, 1);
    }),
  );

  test(
    'show solution steps to the answer and writes nothing',
    () => sitting((async) {
      unawaited(
        w.settings.update(w.settings.value.copyWith(autoAdvance: false)),
      );
      begin(async);
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      expect(w.session.game, 0);
      w.trainer.showSolution();
      expect((w.trainer.up!.feedback! as Revealed).rest, ['Qxf7#']);
      expect(w.session.cursor.value, NodePath.of([0]));
      expect(w.session.shownTo, isNull);
      async.elapse(const Duration(seconds: 10));
      expect(gameOnDisk(0), isNot(contains('ReviewCount')));
      // Walking the answer is allowed; nothing new is played into the set.
      w.trainer.play('e1d1');
      expect(w.session.cursor.value, NodePath.of([0]));
    }),
  );

  test(
    'a puzzle whose answer was shown writes nothing when it is played again '
    'after a reset or a step back, and counts as skipped',
    () => sitting((async) {
      unawaited(
        w.settings.update(w.settings.value.copyWith(autoAdvance: false)),
      );
      begin(async);
      w.trainer.showSolution();
      w.trainer.reset();
      w.trainer.play('e7e5');
      async.elapse(replyDelay);
      w.trainer.play('b8c6');
      expect(w.trainer.up!.feedback, isA<Solved>());
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      unawaited(w.trainer.previous());
      async.flushMicrotasks();
      expect(w.trainer.up?.puzzle.index, 1);
      w.trainer.play('d7d5');
      async.elapse(Duration.zero);
      expect(gameOnDisk(1), isNot(contains('ReviewCount')));
      expect(w.trainer.run?.outcomes, isEmpty);
      w.trainer.end();
      final recap = w.trainer.recap!;
      expect((recap.solved, recap.failed, recap.skipped), (0, 0, 2));
      expect(recap.retry, hasLength(2));
    }),
  );

  test(
    'turning auto-advance off is heard at once',
    () => sitting((async) {
      var heard = 0;
      w.trainer.addListener(() => heard++);
      w.trainer.setAutoAdvance(false);
      expect(w.trainer.autoAdvance, isFalse);
      expect(heard, 1);
    }),
  );

  test(
    'putting the puzzle down keeps the run and calls the reply off; the '
    'list brings a puzzle back into it',
    () => sitting((async) {
      begin(async);
      w.trainer.play('e7e5');
      w.trainer.putDown();
      expect(w.trainer.up, isNull);
      expect(w.trainer.run, isNotNull);
      expect(w.session.shownTo, isNull);
      async.elapse(replyDelay);
      expect(
        w.session.cursor.value,
        NodePath.of([0]),
        reason: 'no reply played',
      );
      unawaited(w.trainer.show(w.tactics.at(0)!));
      async.flushMicrotasks();
      expect(w.trainer.up?.puzzle.index, 0);
      expect(w.trainer.run?.seen, hasLength(2), reason: 'the same run');
    }),
  );

  test(
    'after the puzzle is put down, walking the set in another mode shows '
    'its games as games until a puzzle is asked for',
    () => sitting((async) {
      begin(async);
      w.trainer.putDown();
      final seen = w.trainer.run!.seen.length;
      w.session.showGame(1);
      async.flushMicrotasks();
      expect(w.trainer.up, isNull);
      expect(w.session.shownTo, isNull, reason: 'nothing hidden in the viewer');
      expect(w.trainer.run!.seen, hasLength(seen));
      unawaited(w.trainer.show(w.tactics.at(0)!));
      async.flushMicrotasks();
      expect(w.trainer.up?.puzzle.index, 0);
    }),
  );

  test(
    'a game of the set that is no puzzle takes the puzzle off the board, '
    'with the reply on its way',
    () => sitting(set: '$tacticsSet\n[Event "Default #6"]\n\n*\n', (async) {
      begin(async);
      w.trainer.play('e7e5');
      w.session.showGame(5);
      expect(w.trainer.up, isNull);
      async.elapse(replyDelay);
      expect(w.session.shownTo, isNull);
      expect(w.session.cursor.value, const NodePath.root());
    }),
  );

  test(
    'reset hides the answer again and keeps the attempt',
    () => sitting((async) {
      begin(async);
      w.trainer.play('d7d5');
      w.trainer.play('e7e5');
      async.elapse(replyDelay);
      w.trainer.reset();
      expect(w.session.cursor.value, const NodePath.root());
      expect(w.session.shownTo, const NodePath.root());
      expect(w.trainer.up!.decided, Outcome.failed);
      expect(w.trainer.up!.feedback, isNull);
    }),
  );

  test(
    'after the last puzzle the run ends in a recap; retry plays the '
    'failed and skipped again',
    () => sitting((async) {
      unawaited(
        w.settings.update(w.settings.value.copyWith(autoAdvance: false)),
      );
      begin(async);
      w.trainer.play('d7d5');
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      expect(w.session.game, 3);
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      final recap = w.trainer.recap!;
      expect((recap.solved, recap.failed, recap.skipped), (0, 1, 2));
      expect(w.trainer.up, isNull);
      expect(w.session.shownTo, isNull);
      unawaited(w.trainer.retryMistakes());
      async.flushMicrotasks();
      expect(w.trainer.run?.queue.length, 3);
      expect(w.trainer.up?.puzzle.index, 1);
    }),
  );

  test(
    'a failed puzzle deleted since is not one to try again',
    () => sitting((async) {
      begin(async);
      w.trainer.play('d7d5');
      final doomed = w.trainer.up!.puzzle;
      w.trainer.end();
      expect(w.trainer.retry, [doomed.fen]);
      unawaited(w.tactics.delete(doomed));
      async.flushMicrotasks();
      expect(w.trainer.retry, isEmpty);
      unawaited(w.trainer.retryMistakes());
      async.flushMicrotasks();
      // No sitting with nothing on the board.
      expect(w.trainer.run, isNull);
      expect(w.trainer.recap, isNull);
    }),
  );

  test(
    'a rating is written into the puzzle\'s game',
    () => sitting((async) {
      begin(async);
      w.trainer.showSolution();
      w.trainer.rate(1);
      expect(w.trainer.up!.rating, 1);
      async.elapse(Duration.zero);
      expect(gameOnDisk(1), contains('[StarRating "1"]'));
      w.trainer.rate(0);
      async.elapse(Duration.zero);
      expect(gameOnDisk(1), isNot(contains('StarRating')));
    }),
  );

  test(
    'a reset keeps the rating just given',
    () => sitting((async) {
      begin(async);
      w.trainer.showSolution();
      w.trainer.rate(4);
      async.elapse(Duration.zero);
      w.trainer.reset();
      w.trainer.showSolution();
      expect(w.trainer.up!.rating, 4);
    }),
  );

  test(
    'another document takes the puzzle off the board but not the run, '
    'and next brings the set back',
    () => sitting((async) {
      begin(async);
      unawaited(w.requests.open(kidMain));
      async.flushMicrotasks();
      expect(w.session.source, kidMain);
      expect(w.trainer.up, isNull);
      expect(w.trainer.run, isNotNull);
      expect(w.session.shownTo, isNull);
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      expect(w.session.source, tacticsRef);
      expect(w.trainer.up?.puzzle.index, 0);
    }),
  );

  test(
    'with no puzzle up, a board move goes into the document',
    () => sitting((async) {
      unawaited(w.requests.open(kidMain));
      async.flushMicrotasks();
      final before = w.session.tree;
      // Black to move at the root of this chapter, and a7a6 not in it.
      w.trainer.play('a7a6');
      expect(identical(w.session.tree, before), isFalse);
    }),
  );

  test(
    'a puzzle deleted during the run is passed over, and the one on the '
    'board stays up',
    () => sitting((async) {
      begin(async);
      expect(w.trainer.up?.puzzle.index, 1);
      w.trainer.showSolution();
      final shown = w.trainer.up!;
      final doomed = w.tactics.at(0)!;
      unawaited(w.tactics.delete(doomed));
      async.flushMicrotasks();
      expect(w.tactics.puzzles.map((p) => p.fen), isNot(contains(doomed.fen)));
      expect(w.trainer.up?.puzzle.fen, w.tactics.at(0)!.fen);
      // Only its index moved: the answer stays shown.
      final kept = w.trainer.up!;
      expect(kept.puzzle.index, 0);
      expect(kept.finished, isTrue);
      expect(kept.feedback, same(shown.feedback));
      expect((kept.frontier, kept.found), (shown.frontier, shown.found));
      expect(w.session.shownTo, isNull);
      w.trainer.rate(3);
      expect(w.trainer.up!.saveProblem, isNull);
      async.elapse(Duration.zero);
      expect(gameOnDisk(0), contains('[StarRating "3"]'));
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      expect(
        w.trainer.up?.puzzle.label,
        'Black to play',
        reason: 'the custom one',
      );
      expect(w.trainer.up?.puzzle.played, isNull);
    }),
  );
  test(
    'the puzzle on the board deleted from the list gives the board to the '
    'next of the sitting, and a rating goes to that one',
    () => sitting((async) {
      begin(async);
      final doomed = w.trainer.up!.puzzle;
      expect(doomed.index, 1);
      final next = w.tactics.at(0)!;
      expect(w.trainer.run!.after(doomed.fen), next.fen);
      unawaited(w.tactics.delete(doomed));
      async.flushMicrotasks();
      expect(w.trainer.up?.puzzle.fen, next.fen);
      w.trainer.rate(1);
      expect(w.trainer.up!.saveProblem, isNull);
      async.elapse(Duration.zero);
      expect(gameOnDisk(0), contains('[FEN "${next.fen.value}"]'));
      expect(gameOnDisk(0), contains('[StarRating "1"]'));
      expect(RegExp('StarRating').allMatches(setText()), hasLength(1));
    }),
  );

  test(
    'a set that could not be read again does not end the sitting; next '
    'goes on once it reads',
    () => sitting((async) {
      begin(async);
      unawaited(w.requests.open(kidMain));
      async.flushMicrotasks();
      final text = setText();
      w.store.documents[tacticsRef] = const Unreadable('disk error');
      unawaited(w.tactics.load());
      async.flushMicrotasks();
      expect(w.tactics.state, isA<SetUnreadable>());
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      expect(w.trainer.recap, isNull);
      expect(w.trainer.run, isNotNull);
      w.store.documents[tacticsRef] = Opened(text, scriptedRevision(text));
      unawaited(w.tactics.load());
      async.flushMicrotasks();
      unawaited(w.trainer.next());
      async.flushMicrotasks();
      expect(w.session.source, tacticsRef);
      expect(w.trainer.up?.puzzle.index, 0);
    }),
  );

  test(
    'solved with auto-advance off, it stays on the puzzle and waits for '
    'nothing',
    () => sitting((async) {
      unawaited(
        w.settings.update(w.settings.value.copyWith(autoAdvance: false)),
      );
      begin(async);
      final index = w.trainer.up!.puzzle.index;
      w.trainer.play('e7e5');
      async.elapse(replyDelay);
      w.trainer.play('b8c6');
      expect(w.trainer.up!.feedback, isA<Solved>());
      expect(w.trainer.up!.waiting, isFalse);
      async.elapse(const Duration(seconds: 10));
      expect(w.trainer.up?.puzzle.index, index);
    }),
  );

  test('the time a solve took is written in seconds', () {
    fakeAsync((async) {
      var clock = tacticsToday;
      w = WindowFixture(now: () => clock);
      unawaited(
        w.settings.update(
          w.settings.value.copyWith(puzzles: const PuzzleFilter(days: 14)),
        ),
      );
      unawaited(w.tactics.load());
      async.flushMicrotasks();
      begin(async);
      clock = clock.add(const Duration(seconds: 4));
      w.trainer.play('e7e5');
      async.elapse(replyDelay);
      w.trainer.play('b8c6');
      async.elapse(const Duration(seconds: 10));
      expect(setText(), contains('[TimeToSolve "4.0"]'));
      w.dispose();
    });
  });

  test(
    'the answer is not shown while the sitting is put aside',
    () => sitting((async) {
      begin(async);
      w.trainer.suspend();
      w.trainer.showSolution();
      expect(w.trainer.up?.feedback, isNot(isA<Revealed>()));
    }),
  );

  test(
    'while the sitting is put aside nothing starts a new one or ends it',
    () => sitting((async) {
      begin(async);
      final run = w.trainer.run;
      w.trainer.putDown();
      // Every puzzle of the sitting goes: continuing would end it.
      for (var i = 0; i < 10 && w.tactics.puzzles.isNotEmpty; i++) {
        unawaited(w.tactics.delete(w.tactics.puzzles.first));
        async.elapse(const Duration(milliseconds: 100));
      }
      expect(w.tactics.puzzles, isEmpty);
      w.trainer.suspend();
      unawaited(w.trainer.start());
      async.flushMicrotasks();
      expect(w.trainer.run, same(run), reason: 'no new sitting');
      unawaited(w.trainer.continueSession());
      async.flushMicrotasks();
      expect(w.trainer.run, same(run), reason: 'not ended either');
    }),
  );

  test(
    'the answer shown while the reply is on its way can be walked',
    () => sitting((async) {
      begin(async);
      w.trainer.play('e7e5');
      expect(w.trainer.up!.waiting, isTrue);
      w.trainer.showSolution();
      expect(w.trainer.up!.waiting, isFalse);
      expect(w.session.cursor.currentMove!.san, 'Nf3');
      w.trainer.play('b8c6');
      expect(w.session.cursor.currentMove!.san, 'Nc6');
    }),
  );

  test(
    'a sitting started with another file of games open opens the set',
    () => sitting((async) {
      final games = ChapterRef.at('/collections/Games.pgn');
      const text = '[Event "One"]\n\n1. e4 *\n\n[Event "Two"]\n\n1. d4 *\n';
      w.store.documents[games] = Opened(text, scriptedRevision(text));
      unawaited(w.requests.open(games, game: 1));
      async.flushMicrotasks();
      expect(w.session.source, games);
      expect(w.session.game, 1);
      begin(async);
      expect(w.session.source, tacticsRef);
      expect(w.session.game, w.trainer.up!.puzzle.index);
    }),
  );

  test(
    'a puzzle put down while the reply is owed comes back with it owed, and '
    'the time away is not counted',
    () => fakeAsync((async) {
      var clock = tacticsToday;
      w = WindowFixture(now: () => clock);
      unawaited(w.tactics.load());
      async.flushMicrotasks();
      unawaited(
        w.trainer.start(
          first: w.tactics.puzzles.singleWhere((p) => p.index == 1),
        ),
      );
      async.flushMicrotasks();
      clock = clock.add(const Duration(seconds: 3));
      w.trainer.play('e7e5');
      w.trainer.putDown();
      clock = clock.add(const Duration(hours: 1));
      async.elapse(const Duration(hours: 1));
      expect(w.session.cursor.currentMove!.san, 'e5', reason: 'no reply');
      w.trainer.comeBack();
      async.flushMicrotasks();
      expect(w.trainer.up!.waiting, isTrue);
      expect(w.trainer.up!.found, 1);
      async.elapse(replyDelay);
      expect(w.session.cursor.currentMove!.san, 'Nf3');
      clock = clock.add(const Duration(seconds: 2));
      w.trainer.play('b8c6');
      async.elapse(const Duration(seconds: 1));
      expect(setText(), contains('[TimeToSolve "5.0"]'));
      w.dispose();
    }),
  );

  test(
    "a game's own sitting ends in its recap, and the one before goes on "
    'where it was with its results',
    () => sitting((async) {
      begin(async);
      w.trainer.play('a7a6');
      w.trainer.play('e7e5');
      async.elapse(replyDelay);
      final before = w.trainer.run!;
      final up = w.trainer.up!;
      expect(up.found, 2);

      unawaited(w.trainer.startGame('lichess_abc'));
      async.flushMicrotasks();
      expect(w.trainer.run!.queue, hasLength(1));
      expect(w.trainer.up!.puzzle.index, 0);
      // Asked for again it goes on; it is not a third sitting.
      unawaited(w.trainer.startGame('lichess_abc'));
      async.flushMicrotasks();
      w.trainer.end();
      expect(w.trainer.recap, isNotNull);
      expect(w.trainer.up, isNull);

      expect(w.trainer.run!.queue, same(before.queue));
      expect(w.trainer.run!.outcomes, before.outcomes);
      w.trainer.comeBack();
      async.flushMicrotasks();
      expect(w.trainer.up, isNull, reason: 'the recap is being read');
      w.trainer.closeRecap();
      w.trainer.comeBack();
      async.flushMicrotasks();
      expect(w.trainer.up!.puzzle.fen, up.puzzle.fen);
      expect(w.trainer.up!.found, 2);
      expect(w.trainer.up!.feedback, isA<Correct>());
      w.trainer.play('b8c6');
      async.elapse(const Duration(seconds: 1));
      expect(w.trainer.run!.outcomes.values, [Outcome.failed]);
      expect(gameOnDisk(1), contains('[ReviewCount "1"]'));
      w.trainer.end();
      expect(w.trainer.run, isNull, reason: 'nothing waits any more');
    }),
  );

  test(
    'a game with no puzzles starts nothing',
    () => sitting((async) {
      unawaited(w.trainer.startGame('lichess_nobody'));
      unawaited(w.trainer.startGame(''));
      async.flushMicrotasks();
      expect(w.trainer.run, isNull);
      expect(w.session.source, isNull);
    }),
  );
}
