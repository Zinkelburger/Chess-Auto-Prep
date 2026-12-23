import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/repetition.dart';
import 'package:chess_auto_prep/chess/tournament/config.dart';
import 'package:chess_auto_prep/chess/tournament/result.dart';
import 'package:chess_auto_prep/engines/engine.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/playing_engine.dart';
import 'package:chess_auto_prep/features/tournaments/history_list.dart';
import 'package:chess_auto_prep/features/tournaments/tournament_run.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/storage/tournaments.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:flutter/material.dart' show MaterialApp, Scaffold;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../storage/store_fixture.dart';
import '../../support/engine_jobs_fixture.dart';
import 'game_runner_test.dart' show ScriptEngine, config;

final class FallibleTournaments implements TournamentStore, TournamentPresence {
  FallibleTournaments(this.base);
  final TournamentStore base;
  bool fail = false;

  /// The tournaments this process stopped playing.
  final gone = <String>[];
  @override
  void left(String id) {
    gone.add(id);
    (base as TournamentPresence).left(id);
  }

  /// Fails only the saves it matches, after [fail].
  bool Function(Tournament after)? failWhen;

  /// The status of every save that succeeded, in order.
  final saved = <String>[];
  Completer<void>? creating;
  @override
  Future<TournamentResult<Tournament>> create(Tournament initial) async {
    await creating?.future;
    return base.create(initial);
  }

  @override
  Future<TournamentResult<Tournament>> save(
    Tournament before,
    Tournament after,
    String pgn, {
    required String? expectedPgn,
  }) async {
    if (fail || (failWhen?.call(after) ?? false)) {
      return const TournamentFailed('Disk unavailable');
    }
    final result = await base.save(
      before,
      after,
      pgn,
      expectedPgn: expectedPgn,
    );
    if (result is TournamentSaved) saved.add(after.status);
    return result;
  }

  @override
  Future<TournamentResult<List<Tournament>>> list() => base.list();
  @override
  Future<TournamentResult<void>> remove(Tournament tournament) =>
      base.remove(tournament);
  @override
  Future<TournamentResult<List<TournamentEngine>>> engines() => base.engines();
  @override
  Future<TournamentResult<void>> saveEngines(
    List<TournamentEngine> before,
    List<TournamentEngine> after,
  ) => base.saveEngines(before, after);
  @override
  DocumentRef games(String id) => base.games(id);
}

/// Plays 1.e4 e5 from either seat, each move only once [gate] completes.
final class GatedEngine implements PlayingEngine {
  GatedEngine(this.gate);
  final Future<void> gate;
  final _exit = Completer<EngineExit>();
  @override
  String get name => 'Gated';
  @override
  Future<EngineExit> get exited => _exit.future;
  @override
  Future<void> quit() async {
    if (!_exit.isCompleted) _exit.complete(EngineExit.ended);
  }

  @override
  Search analyse(
    Fen fen, {
    required int multiPv,
    int? depth,
    PlayedFrom? played,
    int? threads,
  }) => throw UnimplementedError();
  @override
  PlayingSearch play(Fen root, List<String> history, MoveBudget budget) {
    final move = history.isEmpty ? 'e2e4' : 'e7e5';
    final search = ScriptEngine([move]).play(root, history, budget);
    return PlayingSearch(search.analysis, gate.then((_) => search.bestMove));
  }
}

void main() {
  late StoreFixture files;
  late TournamentRun run;
  late FallibleTournaments store;
  late PendingWrites pending;
  final launched = <ScriptEngine>[];
  late EngineJobs jobs;
  setUp(() async {
    files = await StoreFixture.create();
    pending = PendingWrites();
    launched.clear();
    jobs = await engineJobsFixture();
    store = FallibleTournaments(
      FileTournaments(
        root: Directory(p.join(files.documents.path, 'engine_tournaments')),
        support: files.support,
        documents: files.store,
      ),
    );
    run = TournamentRun(
      store: store,
      pending: pending,
      jobs: jobs,
      launch: (_, _) async {
        final engine = ScriptEngine([launched.length.isEven ? 'e2e4' : 'e7e5']);
        launched.add(engine);
        return Started(engine);
      },
    );
  });
  tearDown(() async {
    run.dispose();
    await files.dispose();
  });
  testWidgets('malformed tournament records leave healthy history visible', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (final (id, overrides) in [
        ('healthy', {'name': 'Club match'}),
        ('damaged-name', {'name': 7}),
        ('damaged-count', {'gamesPerPairing': 'two'}),
        (
          'damaged-engine',
          {
            'engines': [
              {...TournamentEngine.bundled('A').json, 'name': 7},
              TournamentEngine.bundled('B').json,
            ],
          },
        ),
      ]) {
        final directory = File(store.games(id).path).parent;
        await directory.create(recursive: true);
        await File(p.join(directory.path, 'tournament.json')).writeAsString(
          jsonEncode({
            'version': 1,
            'id': id,
            'createdAt': '2026-11-01T12:00:00Z',
            'status': 'pending',
            'config': {...config().json, ...overrides},
            'games': [],
          }),
        );
      }
      await run.refresh();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TournamentHistory(run: run)),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Club match'), findsOneWidget);
    expect(run.history.map((entry) => entry.id), ['healthy']);
    expect(
      run.historyWarnings,
      unorderedEquals([
        contains('damaged-name'),
        contains('damaged-count'),
        contains('damaged-engine'),
      ]),
    );
  });

  test('does not start while another heavy engine job runs', () async {
    final audit = Object();
    jobs.take(audit, 'auditing', kind: EngineJobKind.audit);
    await run.start(config(rules: {'maxMoves': 1}));
    expect(run.running, isFalse);
    expect(run.problem, contains('is running.'));
    expect(launched, isEmpty);
    expect(run.history, isEmpty);
    jobs.release(audit);
    await run.start(config(rules: {'maxMoves': 1}));
    expect(run.selected!.status, 'completed');
    expect(jobs.heldByOther(Object()), isFalse);
  });

  test(
    'run commits complete results and all engines exit before idle',
    () async {
      await run.start(config(rules: {'maxMoves': 1}));
      expect(run.selected!.status, 'completed');
      expect(run.selected!.games.length, 2);
      expect(run.running, isFalse);
      expect(run.canRetry, isFalse);
      expect(jobs.heldByOther(Object()), isFalse);
      expect(launched.every((e) => e.quitCalled), isTrue);
      expect(await pending.settle(), isNull);
      expect(
        await File(store.games(run.selected!.id).path).readAsString(),
        contains('1. e4 e5'),
      );
    },
  );
  test(
    'failed checkpoint stops new games, remains owned, and retry is exact',
    () async {
      store.fail = true;
      await run.start(config(rules: {'maxMoves': 1}));
      expect(run.canRetry, isTrue);
      expect(launched.length, 2);
      expect(await pending.settle(), contains('Disk unavailable'));
      final id = run.selected!.id;
      store.fail = false;
      await run.retrySave();
      expect(run.selected!.id, id);
      expect(run.selected!.status, 'stopped');
      expect(run.selected!.games.length, 1);
      expect(await pending.settle(), isNull);
      expect(run.canRetry, isFalse);
      final saved = await store.list() as TournamentSaved<List<Tournament>>;
      expect(saved.value.single.games.length, 1);
    },
  );
  test('a failed checkpoint starts no new game but lets the game in flight '
      'end with its result', () async {
    // A-B, A-C and B-C two at a time: A-B ends at once while every move of
    // C waits, so A-C is in flight when the checkpoint after A-B fails.
    final cMoves = Completer<void>();
    final names = <String>[];
    final run = TournamentRun(
      store: store,
      pending: pending,
      jobs: jobs,
      launch: (engine, _) async {
        names.add(engine.name);
        return Started(
          GatedEngine(engine.name == 'C' ? cMoves.future : Future.value()),
        );
      },
    );
    addTearDown(run.dispose);
    store.fail = true;
    final work = run.start(
      config(
        rules: {'maxMoves': 1},
        extra: {
          'engines': [
            for (final name in ['A', 'B', 'C'])
              TournamentEngine.bundled(name).json,
          ],
          'gamesPerPairing': 1,
          'concurrency': 2,
        },
      ),
    );
    while (run.problem == null) {
      await pumpEventQueue();
    }
    expect(run.problem, contains('Disk unavailable'));
    expect(run.running, isTrue);

    cMoves.complete();
    await work;

    expect(names, unorderedEquals(['A', 'B', 'A', 'C']));
    store.fail = false;
    await run.retrySave();
    expect(run.selected!.status, 'stopped');
    expect(run.selected!.games.map((game) => game.result), [
      '1/2-1/2',
      '1/2-1/2',
    ]);
    expect(await pending.settle(), isNull);
  });
  test('a run says running only while it plays', () async {
    final gate = Completer<void>();
    final run = TournamentRun(
      store: store,
      pending: pending,
      jobs: jobs,
      launch: (_, _) async => Started(GatedEngine(gate.future)),
    );
    addTearDown(run.dispose);
    final said = <String>{};
    run.addListener(() => said.add(run.statusOf(run.selected!)));
    final playing = run.start(config(rules: {'maxMoves': 1}));
    while (!run.running) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await run.refresh();
    expect(run.statusOf(run.history.single), 'running');
    expect(store.gone, isEmpty);
    // The checkpoint after the first game fails: nothing plays any more.
    store.fail = true;
    gate.complete();
    await playing;
    expect(run.canRetry, isTrue);
    expect(run.statusOf(run.selected!), 'unfinished');
    expect(store.gone, [run.selected!.id]);
    store.fail = false;
    await run.retrySave();
    expect(run.statusOf(run.selected!), 'stopped');
    expect(said, {'running', 'unfinished', 'stopped'});
  });

  test("another process's run is looked at again until it ends", () async {
    final other = FileTournaments(
      root: Directory(p.join(files.documents.path, 'engine_tournaments')),
      support: files.support,
      documents: files.store,
    );
    final theirs = Tournament({
      'version': 1,
      'id': 'theirs',
      'createdAt': '2026-11-01T12:00:00Z',
      'status': 'pending',
      'config': config().json,
      'games': <Object>[],
    });
    await other.create(theirs);
    final run = TournamentRun(
      store: store,
      pending: pending,
      jobs: jobs,
      launch: (_, _) async => throw StateError('nothing starts here'),
      recheck: const Duration(milliseconds: 20),
    );
    addTearDown(run.dispose);
    await run.refresh();
    expect(run.statusOf(run.history.single), 'running');
    final ended = Completer<void>();
    run.addListener(() {
      if (run.statusOf(run.history.single) == 'unfinished' &&
          !ended.isCompleted) {
        ended.complete();
      }
    });
    // Killed: the lock goes and no file changes.
    other.left('theirs');
    await ended.future.timeout(const Duration(seconds: 10));
  });

  test('retrying a failed final save records the run as completed', () async {
    store.failWhen = (after) => after.status == 'completed';
    await run.start(config(rules: {'maxMoves': 1}));
    expect(run.canRetry, isTrue);
    store
      ..failWhen = null
      ..saved.clear();
    await run.retrySave();
    expect(run.selected!.status, 'completed');
    expect(run.canRetry, isFalse);
    expect(await pending.settle(), isNull);
    expect(store.saved, ['completed']);
    final listed = await store.list() as TournamentSaved<List<Tournament>>;
    expect(listed.value.single.status, 'completed');
    expect(listed.value.single.games.length, 2);
  });
  test('retrying a failed last checkpoint completes the run', () async {
    store.failWhen = (after) =>
        after.status == 'running' && after.games.length == 2;
    await run.start(config(rules: {'maxMoves': 1}));
    expect(run.canRetry, isTrue);
    store.failWhen = null;
    await run.retrySave();
    expect(run.selected!.status, 'completed');
    expect(run.selected!.games.length, 2);
    expect(run.canRetry, isFalse);
    expect(await pending.settle(), isNull);
    final listed = await store.list() as TournamentSaved<List<Tournament>>;
    expect(listed.value.single.status, 'completed');
  });
  test('close while initial save is pending starts no engine', () async {
    store.creating = Completer<void>();
    final work = run.start(config());
    await pumpEventQueue();
    run.stop();
    store.creating!.complete();
    await work;
    expect(launched, isEmpty);
    expect(run.selected!.status, 'stopped');
    expect(await pending.settle(), isNull);
  });
}
