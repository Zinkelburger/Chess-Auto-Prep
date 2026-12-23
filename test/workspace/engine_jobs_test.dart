import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/move_policy.dart';
import 'package:chess_auto_prep/net/remote_queue.dart';
import 'package:chess_auto_prep/storage/audit_store.dart';
import 'package:chess_auto_prep/storage/eval_cache.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/book/gap_hunt.dart';
import 'package:chess_auto_prep/workspace/book/replies.dart';
import 'package:chess_auto_prep/workspace/review/chapter_audit.dart';
import 'package:chess_auto_prep/workspace/review/game_review.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/audit_fixture.dart';
import '../support/scripted_engine.dart';
import '../support/scripted_files.dart';
import '../support/session_fixture.dart';

/// The heavy engine jobs share one machine: a game review and a chapter
/// audit never run at once, and the board engines go on beside either on
/// the few threads it leaves them.
void main() {
  late SessionFixture chapter;
  late SessionFixture game;
  late EngineAnalysis board;
  late EngineAnalysis analysisTab;
  late EngineJobs jobs;
  late SettingsStore settings;
  late AuditStore store;
  late EvalCache cache;
  late ScriptedEngine reviewEngine;
  late int reviewLaunches;
  late ChapterAudit audit;
  late GameReview review;

  setUp(() async {
    chapter = await openSession(auditChapter);
    game = await openSession(
      '[Event "Game"]\n[Result "*"]\n\n1. e4 e5 *',
      name: 'Game',
    );
    board = EngineAnalysis(
      chapter.session,
      () async => Started(ScriptedEngine()),
    );
    analysisTab = EngineAnalysis(
      game.session,
      () async => Started(ScriptedEngine()),
    );
    jobs = EngineJobs(board, analysisTab: analysisTab);
    settings = SettingsStore();
    store = AuditStore.inMemory();
    cache = EvalCache.inMemory();
    reviewEngine = ScriptedEngine();
    reviewLaunches = 0;
    audit = ChapterAudit(
      session: chapter.session,
      jobs: jobs,
      launch: () async => Started(TableEngine(auditTable())),
      evalCache: () => cache,
      store: () => store,
      model: ReplyModel(
        models: const OpponentModels.same(AuditShares()),
        settings: settings,
      ),
      settings: settings,
      answers: RepertoireAnswers(
        files: ScriptedFiles(),
        documents: chapter.store,
      ),
      lookups: RemoteQueue.none(),
    );
    review = GameReview(
      session: game.session,
      jobs: jobs,
      launch: () async {
        reviewLaunches++;
        return Started(reviewEngine);
      },
    );
  });

  tearDown(() {
    review.dispose();
    audit.dispose();
    jobs.dispose();
    analysisTab.dispose();
    board.dispose();
    settings.dispose();
    store.close();
    cache.close();
    game.dispose();
    chapter.dispose();
  });

  test('owners hear when the machine changes hands or jobs, not when its '
      'holder only gives another reason', () {
    final own = EngineJobs(board);
    addTearDown(own.dispose);
    var heard = 0;
    own.addListener(() => heard++);
    final job = Object();
    expect(own.take(job, 'searching', kind: EngineJobKind.search), isTrue);
    expect(heard, 1);
    expect(
      own.take(job, 'still searching', kind: EngineJobKind.search),
      isTrue,
    );
    expect(heard, 1);
    own.take(job, 'making lines', kind: EngineJobKind.makingLines);
    expect(heard, 2);
    expect(own.activeKind, EngineJobKind.makingLines);
    expect(own.take(Object(), 'another', kind: EngineJobKind.audit), isFalse);
    expect(heard, 2);
    own.release(job);
    expect(heard, 3);
  });

  test('a job that takes or gives back the machine after the window went '
      'does so quietly', () {
    final gone = EngineJobs(board)..dispose();
    final job = Object();
    expect(gone.take(job, 'late', kind: EngineJobKind.review), isTrue);
    gone.release(job);
    expect(gone.heldByOther(Object()), isFalse);
  });

  test('the board engines go on beside a long job, wait for a tournament, '
      'and say which', () async {
    var cores = 3;
    final own = EngineJobs(
      board,
      analysisTab: analysisTab,
      boardCores: () => cores,
    );
    addTearDown(own.dispose);
    await board.enable();
    final job = Object();
    String? said() => switch (board.state) {
      EngineRunning(:final notice) => notice,
      EnginePaused(:final reason) => reason,
      _ => fail('the engine is off'),
    };
    for (final (kind, expected) in [
      (EngineJobKind.search, 'Slower while working'),
      (EngineJobKind.makingLines, 'Slower while working'),
      (EngineJobKind.audit, 'Slower while working'),
      (EngineJobKind.review, 'Slower while working'),
      (EngineJobKind.solitaire, 'Paused while working'),
      (EngineJobKind.tournament, 'Paused while working'),
    ]) {
      own.take(job, 'working', kind: kind);
      expect(said(), expected, reason: kind.label);
      expect(analysisTab.sharing, kind.sharesBoard);
      own.release(job);
      expect(said(), isNull);
    }
    // One job after another without letting go.
    own.take(job, 'working', kind: EngineJobKind.search);
    own.take(job, 'playing', kind: EngineJobKind.tournament);
    expect(said(), 'Paused while playing');
    expect(board.sharing, isFalse);
    own.release(job);
    // A machine with nothing to spare gives the job all of it.
    cores = 0;
    own.take(job, 'working', kind: EngineJobKind.search);
    expect(said(), 'Paused while working');
    own.release(job);
    expect(said(), isNull);
  });

  test('a game review does not start while an audit holds the machine; the '
      'board engines go on beside the audit', () async {
    final auditing = audit.start();
    expect(board.sharing, isTrue);
    expect(analysisTab.sharing, isTrue, reason: 'the Analysis tab too');

    await review.start();
    expect(review.running, isFalse);
    expect(review.problem, isNotNull);
    expect(reviewLaunches, 0, reason: 'no second Stockfish beside the audit');

    expect(await auditing, isNull);
    expect(jobs.heldByOther(review), isFalse);
    expect(board.sharing, isFalse);
    expect(analysisTab.sharing, isFalse);
  });

  test('an audit does not start while a game review holds the machine, and '
      'can once the review ends', () async {
    final reviewing = review.start();
    await pumpEventQueue();
    expect(review.running, isTrue);
    expect(reviewLaunches, 1);
    expect(audit.canStart, isFalse);
    expect(await audit.start(), contains('is running.'));
    expect(audit.running, isFalse);

    review.stop();
    reviewEngine.current.end();
    await reviewing;
    expect(review.running, isFalse);
    expect(jobs.heldByOther(audit), isFalse, reason: 'released in finally');
    expect(audit.canStart, isTrue);
  });
}
