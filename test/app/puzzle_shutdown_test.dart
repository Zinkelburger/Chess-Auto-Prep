import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:chess_auto_prep/app/app.dart';
import 'package:chess_auto_prep/app/exit_guard.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle_queue.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_trainer.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/tactics_fixture.dart';
import '../support/window_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'shutdown waits for a confirmed deletion from a closed puzzle set',
    () async {
      final w = WindowFixture(exitWait: const Duration(minutes: 1));
      addTearDown(w.dispose);
      await w.requests.open(kidMain);
      await w.tactics.load();
      final puzzle = w.tactics.puzzles[1];
      final release = w.store.readEarly = Completer<void>();
      final deleting = w.tactics.delete(puzzle);
      await pumpEventQueue();
      expect(
        w.store.readEarly,
        isNull,
        reason: 'the deletion is reading the set',
      );
      final exit = AppExit(
        guard: w.parts.exit,
        prepare: w.parts.prepareToClose,
        stopEngines: () async {},
        closeLog: () async {},
      );
      addTearDown(exit.closing.dispose);
      final closing = exit.leave().then(
        (response) =>
            (response, (w.store.documents[tacticsRef]! as Opened).text),
      );
      await pumpEventQueue();
      release.complete();
      expect(await deleting, isNull);
      final (response, savedAtClose) = await closing;
      expect(response, AppExitResponse.exit);
      expect(savedAtClose, isNot(contains('Default #2')));
    },
  );

  for (final solved in [false, true]) {
    test(
      'shutdown suspends puzzle ${solved ? 'advance' : 'reply'} while engines stop',
      () {
        fakeAsync((async) {
          final w = WindowFixture();
          // The opponent's reply finishes this answer, so an uncancelled timer
          // would create a training write after shutdown drained the saver.
          final text = tacticsSet.replaceFirst('Nf3 Nc6', 'Nf3');
          w.store.documents[tacticsRef] = Opened(text, scriptedRevision(text));
          unawaited(
            w.settings.update(
              w.settings.value.copyWith(puzzles: const PuzzleFilter(days: 14)),
            ),
          );
          unawaited(w.tactics.load());
          async.flushMicrotasks();
          unawaited(w.trainer.start());
          async.flushMicrotasks();
          w.trainer.play('e7e5');
          if (solved) async.elapse(replyDelay);
          final up = w.trainer.up;
          final cursor = w.session.cursor.value;
          final engines = Completer<void>();
          var stopping = false;
          AppExitResponse? response;
          final exit = AppExit(
            guard: w.parts.exit,
            prepare: w.parts.prepareToClose,
            stopEngines: () {
              stopping = true;
              return engines.future;
            },
            closeLog: () async {},
          );
          unawaited(exit.leave().then((value) => response = value));
          async.elapse(Duration.zero);
          expect(stopping, isTrue);
          final saved = (w.store.documents[tacticsRef]! as Opened).text;
          async.elapse(const Duration(seconds: 10));
          expect(response, isNull);
          expect(w.trainer.up, same(up));
          expect(w.session.cursor.value, cursor);
          expect(w.session.game, 1);
          expect((w.store.documents[tacticsRef]! as Opened).text, saved);
          engines.complete();
          async.flushMicrotasks();
          expect(response, AppExitResponse.exit);
          w.dispose();
          exit.closing.dispose();
        });
      },
    );
  }

  for (final solved in [false, true]) {
    test(
      'cancelled close resumes the same pending ${solved ? 'advance' : 'reply'}',
      () {
        fakeAsync((async) {
          final w = WindowFixture();
          final text = tacticsSet.replaceFirst('Nf3 Nc6', 'Nf3');
          w.store.documents[tacticsRef] = Opened(text, scriptedRevision(text));
          unawaited(
            w.settings.update(
              w.settings.value.copyWith(puzzles: const PuzzleFilter(days: 14)),
            ),
          );
          unawaited(w.tactics.load());
          async.flushMicrotasks();
          unawaited(w.trainer.start());
          async.flushMicrotasks();
          w.trainer.play('e7e5');
          if (solved) async.elapse(replyDelay);
          final up = w.trainer.up;
          final pending = Completer<String?>();
          AppExitResponse? response;
          final exit = AppExit(
            guard: ExitGuard(
              saver: w.saver,
              question: w.question,
              wait: const Duration(minutes: 1),
              settleFeatures: () => pending.future,
            ),
            prepare: w.parts.prepareToClose,
            onCancelled: w.parts.resumeAfterClose,
            stopEngines: () async => fail('Cancellation must not stop engines'),
            closeLog: () async {},
          );
          unawaited(exit.leave().then((value) => response = value));
          async.elapse(const Duration(seconds: 10));
          expect(w.trainer.up, same(up));
          expect(response, isNull);
          pending.complete('Keep this write for retry');
          async.flushMicrotasks();
          expect(response, AppExitResponse.cancel);
          expect(w.trainer.up, same(up));
          async.elapse(solved ? advanceDelay : replyDelay);
          if (solved) {
            expect(w.session.game, 0);
            expect(w.session.cursor.value, const NodePath.root());
          } else {
            expect(w.session.game, 1);
            expect(w.session.cursor.value, NodePath.of([0, 0]));
            expect(w.trainer.up?.finished, isTrue);
          }
          w.dispose();
          exit.closing.dispose();
        });
      },
    );
  }

  test(
    'resume cannot apply an old reply to a replacement puzzle or disposed owner',
    () {
      fakeAsync((async) {
        final w = WindowFixture();
        unawaited(w.tactics.load());
        async.flushMicrotasks();
        unawaited(w.trainer.start());
        async.flushMicrotasks();
        w.trainer.play('e7e5');
        w.parts.prepareToClose();
        w.session.showGame(0);
        final replacement = w.trainer.up;
        w.parts.resumeAfterClose();
        async.elapse(replyDelay);
        expect(w.trainer.up, same(replacement));
        expect(w.session.game, 0);
        expect(w.session.cursor.value, const NodePath.root());
        w.trainer.suspend();
        final trainer = w.trainer;
        w.dispose();
        trainer.resume();
        async.elapse(advanceDelay);
      });
    },
  );
}
