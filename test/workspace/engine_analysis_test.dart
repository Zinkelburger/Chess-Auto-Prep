import 'dart:async';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pv_text.dart';
import 'package:chess_auto_prep/chess/threat.dart';
import 'package:chess_auto_prep/engines/engine.dart';
import 'package:chess_auto_prep/engines/engine_line.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/scripted_engine.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

void main() {
  late DocumentSession session;
  late ScriptedEngine engine;
  late EngineAnalysis analysis;
  var notifications = 0;
  const tick = Duration(milliseconds: 200);
  // Two jobs that take the engines, as the Search tab and the trainer do.
  final search = Object();
  final sitting = Object();

  setUp(() async {
    session = (await openSession(blackChapter)).session;
    notifications = 0;
  });

  /// Starts the engine inside [async]'s clock. The engine is made here too:
  /// a future completed from another zone would not run its callbacks on
  /// the fake microtask queue.
  void running(FakeAsync async, {EngineStart? start}) {
    engine = ScriptedEngine();
    analysis = EngineAnalysis(session, () async => start ?? Started(engine))
      ..addListener(() => notifications++);
    unawaited(analysis.enable());
    async.flushMicrotasks();
  }

  test('follows the cursor and publishes lines every 200 ms', () {
    fakeAsync((async) {
      running(async);
      expect(analysis.state, isA<EngineRunning>());
      expect(engine.current.fen, session.cursor.fen);
      engine.current.emit(line(score: const Centipawns(30)));
      engine.current.emit(line(multiPv: 2, score: const Centipawns(10)));
      async.flushMicrotasks();
      expect(analysis.snapshot, isNull, reason: 'not before the tick');
      final before = notifications;
      async.elapse(tick);
      expect(notifications, before + 1);
      final lines = analysis.snapshot!.lines;
      expect(lines.map((l) => l.multiPv), [1, 2]);
      // Black to move: the engine's +0.30 is -0.30 for White.
      expect(lines.first.score, const Centipawns(-30));
      engine.current.emit(line(depth: 12));
      async.flushMicrotasks();
      expect(analysis.snapshot!.best!.depth, 10, reason: 'still the old tick');
      async.elapse(tick);
      expect(analysis.snapshot!.best!.depth, 12);
      expect(analysis.snapshot!.lines, hasLength(2), reason: 'slot 2 kept');
    });
  });

  test('a cursor move starts a new search; old lines never land', () {
    fakeAsync((async) {
      running(async);
      final old = engine.current;
      session.cursor.forward();
      expect(old.stopped, isTrue);
      expect(engine.searches, hasLength(2));
      expect(engine.current.fen, session.cursor.fen);
      old.emit(line(score: const Centipawns(99))); // still finishing
      engine.current.emit(line(score: const Centipawns(1)));
      async.elapse(tick);
      old.end();
      async.flushMicrotasks();
      expect(analysis.snapshot!.fen, session.cursor.fen);
      expect(analysis.snapshot!.best!.score, const Centipawns(1));
    });
  });

  test('the engine hears the moves that led here, the comment line\'s too, '
      'so it sees a repetition', () async {
    session = (await openSession(
      '[Event "Shuffle"]\n[Result "*"]\n\n'
      '1. e4 e5 2. Nf3 Nf6 3. Ng1 {then 3... Ng8 4. Nf3} *',
    )).session;
    fakeAsync((async) {
      session.cursor.toStart();
      running(async);
      expect(engine.current.played, isNull);
      session.cursor.toEnd();
      final played = engine.current.played!;
      expect(played.root.value, contains(' w KQkq - 0 2'));
      expect(played.moves, ['g1f3', 'g8f6', 'f3g1']);

      session.cursor.showCommentLine(
        session.cursor.value,
        pvMoves(session.cursor.fen, ['f6g8', 'g1f3']),
        0,
      );
      expect(engine.current.fen, session.cursor.boardFen);
      expect(engine.current.played!.moves, ['g1f3', 'g8f6', 'f3g1', 'f6g8']);
    });
  });

  test('the same position by a road with other positions on it is searched '
      'again', () async {
    session = (await openSession(
      '[Event "Two roads"]\n[Result "*"]\n\n'
      '1. Nf3 (1. Nc3 Nc6 2. Nb1 Nb8 *) Nf6 2. Ng1 Ng8 *',
    )).session;
    fakeAsync((async) {
      session.cursor.toEnd();
      running(async);
      final main = engine.current;
      expect(main.played!.moves, ['g1f3', 'g8f6', 'f3g1', 'f6g8']);
      session.cursor.goTo(
        const NodePath.root().child(1).mainChild.mainChild.mainChild,
      );
      expect(engine.current.fen, main.fen);
      expect(engine.current.played!.moves, ['b1c3', 'b8c6', 'c3b1', 'c6b8']);
    });
  });

  test('whoever hears of a move first finds no lines of the position '
      'before', () {
    fakeAsync((async) {
      running(async);
      engine.current.emit(line());
      async.elapse(tick);
      expect(analysis.snapshot, isNotNull);
      final at = session.cursor.fen;
      final seen = <AnalysisSnapshot?>[];
      void look() => seen.add(analysis.snapshot);
      analysis.threat.addListener(look);
      addTearDown(() => analysis.threat.removeListener(look));
      analysis.showThreat(true);
      engine.searches[engine.searches.length - 2]
        ..emit(line(depth: threatDepth, pv: const ['d2d4']))
        ..end();
      engine.current.emit(line());
      async.elapse(tick);
      expect(analysis.threat.value!.fen, at);
      expect(analysis.snapshot!.fen, at);
      seen.clear();
      session.cursor.forward();
      expect(seen, [null], reason: 'the threat went, and the lines with it');
    });
  });

  test('a line past those asked for is not shown, nor a move that cannot '
      'be played here', () {
    fakeAsync((async) {
      running(async);
      final legal = pvMoves(session.cursor.fen, const ['g8f6', 'g1f3']).isEmpty
          ? const ['g1f3', 'g8f6']
          : const ['g8f6', 'g1f3'];
      engine.current
        ..emit(line(pv: [...legal, 'a1a1', 'e2']))
        ..emit(line(multiPv: 2, pv: const ['zz']))
        ..emit(line(multiPv: 0, pv: legal))
        ..emit(line(multiPv: 9, pv: legal));
      async.elapse(tick);
      final shown = analysis.snapshot!.lines;
      expect([for (final line in shown) line.multiPv], [1, 2]);
      expect(shown.first.pv, legal);
      expect(shown.last.pv, isEmpty);
    });
  });

  test('the end of a search publishes at once', () {
    fakeAsync((async) {
      running(async);
      engine.current.emit(line(score: const MateIn(0)));
      engine.current.end();
      async.flushMicrotasks();
      // Black to move and mated, so from White's side White gave the mate.
      expect(analysis.snapshot!.best!.score, const MateIn(0).negated);
    });
  });

  test('the start position is searched before a chapter is open', () {
    fakeAsync((async) {
      final ref = chapterRef('KID', 'Main');
      final store = ScriptedDocumentStore()
        ..documents[ref] = Opened(blackChapter, scriptedRevision(blackChapter));
      session = DocumentSession(
        store,
        DocumentSaver(store, delay: Duration.zero),
      );
      running(async);
      // The board shows the start position, so the engine is on it: a
      // switch that says on over blank rows reads as a broken engine.
      expect(engine.searches, hasLength(1));
      expect(engine.current.fen, Fen.initial);
      engine.current.emit(line(score: const Centipawns(20)));
      async.elapse(tick);
      expect(analysis.snapshot!.best!.score, const Centipawns(20));
      final start = engine.current;
      unawaited(session.open(ref));
      async.flushMicrotasks();
      expect(start.stopped, isTrue);
      expect(engine.searches, hasLength(2));
      expect(engine.current.fen, session.cursor.fen);
    });
  });

  test('paused, the engine stops looking and says why; resumed, it '
      'searches the position the board is on now', () {
    fakeAsync((async) {
      running(async);
      engine.current.emit(line());
      async.elapse(tick);
      analysis.pause(search, 'Paused while filling gaps');
      async.flushMicrotasks();
      expect(engine.current.stopped, isTrue);
      expect(analysis.snapshot, isNull);
      expect(
        analysis.state,
        isA<EnginePaused>().having(
          (s) => s.reason,
          'reason',
          'Paused while filling gaps',
        ),
      );
      expect(analysis.enabled, isTrue, reason: 'the switch stays on');
      final searches = engine.searches.length;
      session.cursor.forward();
      async.flushMicrotasks();
      expect(engine.searches, hasLength(searches), reason: 'not following');
      analysis.resume(search);
      async.flushMicrotasks();
      expect(engine.searches, hasLength(searches + 1));
      expect(engine.current.fen, session.cursor.fen);
      expect(analysis.state, isA<EngineRunning>());
    });
  });

  test('paused by two jobs, the engine waits for both: whichever ends '
      'first leaves the other pause, and its reason, in place', () {
    fakeAsync((async) {
      running(async);
      analysis
        ..pause(sitting, 'Hidden while training')
        ..pause(search, 'Paused while searching');
      async.flushMicrotasks();
      final searches = engine.searches.length;
      analysis.resume(search);
      async.flushMicrotasks();
      expect(
        analysis.state,
        isA<EnginePaused>().having(
          (s) => s.reason,
          'reason',
          'Hidden while training',
        ),
        reason: 'a search ending mid-sitting would give the answers away',
      );
      expect(engine.searches, hasLength(searches), reason: 'not following');
      analysis
        ..pause(search, 'Paused while searching')
        ..resume(sitting);
      async.flushMicrotasks();
      expect(analysis.pausedFor, 'Paused while searching');
      expect(engine.searches, hasLength(searches));
      analysis.resume(sitting);
      expect(analysis.paused, isTrue, reason: 'a second resume is not held');
      analysis.resume(search);
      async.flushMicrotasks();
      expect(analysis.paused, isFalse);
      expect(engine.searches, hasLength(searches + 1));
      expect(engine.current.fen, session.cursor.fen);
    });
  });

  test('disable quits the engine and clears the pane', () {
    fakeAsync((async) {
      running(async);
      engine.current.emit(line());
      async.elapse(tick);
      unawaited(analysis.disable());
      async.flushMicrotasks();
      expect(engine.quitCalled, isTrue);
      expect(analysis.state, isA<EngineOff>());
      expect(analysis.snapshot, isNull);
      expect(analysis.enabled, isFalse);
    });
  });

  test('turning off while starting quits the engine when it arrives', () {
    fakeAsync((async) {
      engine = ScriptedEngine();
      analysis = EngineAnalysis(
        session,
        () => Future.delayed(const Duration(seconds: 1), () => Started(engine)),
      );
      unawaited(analysis.enable());
      expect(analysis.state, isA<EngineStarting>());
      unawaited(analysis.disable());
      async.elapse(const Duration(seconds: 1));
      expect(analysis.state, isA<EngineOff>());
      expect(engine.quitCalled, isTrue);
      expect(engine.searches, isEmpty);
    });
  });

  test('a launch failure is shown and can be retried', () {
    fakeAsync((async) {
      running(async, start: const StartFailed('No Stockfish in this build'));
      expect(
        (analysis.state as EngineFailed).reason,
        'No Stockfish in this build',
      );
      expect(analysis.enabled, isFalse);
    });
  });

  test('an engine that dies is reported, not silently gone', () {
    fakeAsync((async) {
      running(async);
      engine.crash();
      async.flushMicrotasks();
      expect(
        (analysis.state as EngineFailed).reason,
        'Scripted 1 stopped unexpectedly',
      );
      session.cursor.forward();
      expect(
        engine.searches,
        hasLength(1),
        reason: 'no search on a dead engine',
      );
    });
  });

  test('a dead engine takes its score with it', () {
    fakeAsync((async) {
      running(async);
      engine.current.emit(line(score: const Centipawns(30)));
      async.elapse(tick);
      expect(analysis.snapshot, isNotNull);
      engine.crash();
      async.flushMicrotasks();
      expect(analysis.snapshot, isNull, reason: 'nothing is searching it');
      session.cursor.forward();
      async.elapse(tick);
      expect(analysis.snapshot, isNull, reason: 'and the cursor has moved on');
    });
  });

  test('an engine that stopped answering is replaced by another', () {
    fakeAsync((async) {
      final engines = <ScriptedEngine>[];
      analysis = EngineAnalysis(session, () async {
        engines.add(ScriptedEngine());
        return Started(engines.last);
      });
      unawaited(analysis.enable());
      async.flushMicrotasks();
      expect(engines, hasLength(1));

      engines.first.wedge();
      async.flushMicrotasks();

      expect(engines, hasLength(2), reason: 'a fresh engine takes over');
      expect(analysis.state, isA<EngineRunning>());
      expect(
        engines.last.current.fen,
        session.cursor.fen,
        reason: 'and searches',
      );
      engines.last.current.emit(line(score: const Centipawns(30)));
      async.elapse(tick);
      expect(analysis.snapshot!.best!.score, const Centipawns(-30));
    });
  });

  test('an engine that will not come back says what happened', () {
    fakeAsync((async) {
      var starts = 0;
      final first = ScriptedEngine();
      analysis = EngineAnalysis(session, () async {
        starts++;
        return starts == 1
            ? Started(first)
            : const StartFailed('No Stockfish in this build');
      });
      unawaited(analysis.enable());
      async.flushMicrotasks();

      first.wedge();
      async.flushMicrotasks();

      final reason = (analysis.state as EngineFailed).reason;
      expect(reason, contains('Scripted 1 did not answer and was restarted'));
      expect(reason, contains('No Stockfish in this build'));
      expect(analysis.enabled, isFalse);
    });
  });

  test('an engine that wedges twice is not restarted for ever', () {
    fakeAsync((async) {
      final engines = <ScriptedEngine>[];
      analysis = EngineAnalysis(session, () async {
        engines.add(ScriptedEngine());
        return Started(engines.last);
      });
      unawaited(analysis.enable());
      async.flushMicrotasks();

      engines.first.wedge();
      async.flushMicrotasks();
      engines.last.wedge();
      async.flushMicrotasks();

      expect(engines, hasLength(2));
      expect(
        (analysis.state as EngineFailed).reason,
        'Scripted 1 is not answering',
      );
    });
  });

  test('a mate on the board reaches the pane', () {
    fakeAsync((async) {
      running(async);
      // What a real engine says about a position that is already over: a
      // score, no moves, and then it is done.
      engine.current.emit(parseInfoLine('info depth 0 score mate 0')!);
      engine.current.end();
      async.flushMicrotasks();
      final best = analysis.snapshot!.best!;
      expect(best.pv, isEmpty);
      // Black to move and mated, so from White's side it is White's mate.
      expect(best.score, const MateIn(0).negated);
      expect(best.score.text, '#');
    });
  });

  test('dispose stops following and quits', () {
    fakeAsync((async) {
      running(async);
      analysis.dispose();
      expect(engine.quitCalled, isTrue);
      session.cursor.forward();
      expect(engine.searches, hasLength(1));
    });
  });

  group('the threat', () {
    /// Turns the threat on and answers the look for it: the one search to
    /// [threatDepth] asked for on the position with the turn passed.
    ScriptedSearch showThreat(FakeAsync async) {
      analysis.showThreat(true);
      async.flushMicrotasks();
      final passed = threatFen(session.cursor.fen);
      return engine.searches.lastWhere(
        (search) => search.depth == threatDepth && search.fen == passed,
      );
    }

    test('is searched first, to its depth, with the turn passed; its best '
        'move lands when the search ends', () {
      fakeAsync((async) {
        running(async);
        final look = showThreat(async);
        expect(look.fen, threatFen(session.cursor.fen));
        expect(look.depth, threatDepth);
        expect(look.multiPv, 1);
        expect(engine.current.fen, session.cursor.fen);
        expect(engine.current.depth, isNull, reason: 'the lines stay open');
        look.emit(line(pv: const ['d2d4']));
        look.emit(line(depth: 12, pv: const ['g1f3', 'g8f6']));
        async.flushMicrotasks();
        expect(analysis.threat.value, isNull, reason: 'not before the end');
        look.end();
        async.flushMicrotasks();
        expect(analysis.threat.value, (fen: session.cursor.fen, uci: 'g1f3'));
      });
    });

    test(
      'a cursor move stops the look, and its shallow answer never lands',
      () {
        fakeAsync((async) {
          running(async);
          final look = showThreat(async);
          session.cursor.forward();
          expect(look.stopped, isTrue);
          look.emit(line(pv: const ['d2d4']));
          look.end();
          async.flushMicrotasks();
          expect(analysis.threat.value, isNull);
          expect(engine.current.fen, session.cursor.fen);
        });
      },
    );

    test('turned off, the arrow goes and the lines keep searching', () {
      fakeAsync((async) {
        running(async);
        final look = showThreat(async);
        look.emit(line(depth: threatDepth, pv: const ['d2d4']));
        look.end();
        async.flushMicrotasks();
        expect(analysis.threat.value, isNotNull);
        final lines = engine.current;
        final searches = engine.searches.length;
        analysis.showThreat(false);
        expect(analysis.threat.value, isNull);
        expect(lines.stopped, isFalse);
        expect(engine.searches, hasLength(searches));
      });
    });

    test('a search that ends short of its depth shows no arrow', () {
      fakeAsync((async) {
        running(async);
        final look = showThreat(async);
        look.emit(line(depth: threatDepth - 4, pv: const ['d2d4']));
        look.end(); // the engine exited, or stopped early
        async.flushMicrotasks();
        expect(analysis.threat.value, isNull);
      });
    });

    test('a mate found before its depth is shown', () {
      fakeAsync((async) {
        running(async);
        final look = showThreat(async);
        look.emit(
          line(depth: 3, score: const MateIn(2), pv: const ['d1h5', 'g7g6']),
        );
        look.end();
        async.flushMicrotasks();
        expect(analysis.threat.value, (fen: session.cursor.fen, uci: 'd1h5'));
      });
    });

    test('a failed search shows no arrow and throws nothing', () {
      fakeAsync((async) {
        running(async);
        final look = showThreat(async);
        look.emit(line(depth: threatDepth, pv: const ['d2d4']));
        look.fail(
          const EngineFailure('the finite search exceeded its deadline'),
        );
        async.flushMicrotasks();
        expect(analysis.threat.value, isNull);
      });
    });

    test('an engine that goes takes its arrow with it', () {
      fakeAsync((async) {
        running(async);
        final look = showThreat(async);
        look.emit(line(depth: threatDepth, pv: const ['d2d4']));
        look.end();
        async.flushMicrotasks();
        expect(analysis.threat.value, isNotNull);
        engine.crash();
        async.flushMicrotasks();
        expect(analysis.state, isA<EngineFailed>());
        expect(analysis.threat.value, isNull);
      });
    });

    test('is not looked for while it is not shown', () {
      fakeAsync((async) {
        running(async);
        session.cursor.forward();
        expect(engine.searches.every((search) => search.depth == null), isTrue);
      });
    });
  });
}
