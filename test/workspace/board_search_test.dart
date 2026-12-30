import 'dart:async';
import 'dart:convert';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/sources.dart';
import 'package:chess_auto_prep/chess/generation/tree_wire_v4_reader.dart';
import 'package:chess_auto_prep/chess/pgn/analysis_board.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart' show NodePath;
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/finds_store.dart';
import 'package:chess_auto_prep/storage/generation_trees.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/search/board_search.dart';
import 'package:chess_auto_prep/workspace/search/finds.dart';
import 'package:chess_auto_prep/workspace/search/search_states.dart';
import 'package:dartchess/dartchess.dart' show Position, Side;
import 'package:flutter_test/flutter_test.dart';

import '../chess/generation/scripted_sources.dart';
import '../support/scripted_engine.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';

/// White king and pawn against a bare king: few moves, so a run is small.
const kingAndPawn = '4k3/8/8/8/8/8/4P3/4K3 w - - 0 1';

const chapter =
    '''
// Color: White

[Event "Main"]
[Result "*"]
[FEN "$kingAndPawn"]
[SetUp "1"]

1. e4 Kd8 *
''';

/// An engine the test can hold: every question waits until [release].
final class GatedEvaluator implements PositionEvaluator {
  final asked = <String>[];
  final _gate = Completer<void>();

  void release() => _gate.complete();

  @override
  Future<EvaluationResult> evaluate(Position position) async {
    asked.add(position.fen);
    await _gate.future;
    return const Evaluated(Eval(0));
  }
}

void main() {
  late SessionFixture fixture;
  late ScriptedEngine engine;
  late EngineAnalysis analysis;
  late EngineJobs jobs;
  late int releases;

  const request = SearchRequest(elo: 2200, depthPlies: 3);

  setUp(() async {
    fixture = await openSession(chapter);
    engine = ScriptedEngine();
    analysis = EngineAnalysis(fixture.session, () async => Started(engine));
    jobs = EngineJobs(analysis);
    await analysis.enable();
    releases = 0;
  });

  tearDown(() {
    analysis.dispose();
    fixture.dispose();
  });

  BoardSearch searchWith(
    PositionEvaluator evaluator, {
    OpponentPolicy policy = const ScriptedPolicy({'e8d8': 1}),
    TreeKeeper? keepTree,
    TreeLoader? loadTree,
    Finds? finds,
    PgnDocumentStore? documents,
    PendingWrites? pending,
    bool dispose = true,
    SearchToolsFactory? tools,
    Future<void> Function()? release,
  }) {
    final search = BoardSearch(
      session: fixture.session,
      jobs: jobs,
      documents: documents ?? fixture.store,
      tools:
          tools ??
          (_) async => SearchToolsReady(
            evaluator: evaluator,
            policy: policy,
            release: release ?? () async => releases++,
          ),
      keepTree: keepTree,
      loadTree: loadTree,
      pendingWrites: pending,
      finds: finds,
      clock: () => DateTime(2026, 9, 22, 12),
    );
    if (dispose) addTearDown(search.dispose);
    return search;
  }

  ChapterRef draft([String name = 'Main (draft)']) => chapterRef('KID', name);

  String textOf(ChapterRef ref) => switch (fixture.store.documents[ref]) {
    Opened(:final text) => text,
    _ => fail('$ref was not written'),
  };

  /// The search on White's e4 scored a pawn better than anything else, so
  /// the best line starts with the chapter's own move.
  Map<String, int> e4Best() => {
    afterUci(positionOf(kingAndPawn), 'e2e4').fen: -100,
  };

  test('throwing tool startup reports failure and resumes analysis', () async {
    final search = searchWith(
      ScriptedEvaluator(),
      tools: (_) async => throw StateError('startup failed'),
    );
    expect(await search.start(request), isNull);
    expect(search.state, isA<SearchFailed>());
    expect(search.canStart, isTrue);
    expect(analysis.sharing, isFalse);
  });

  test(
    'unexpected search decoding failure releases once and resumes analysis',
    () async {
      final search = searchWith(
        ScriptedEvaluator(),
        policy: ScriptedPolicy(_BrokenWeights()),
      );
      expect(await search.start(request), isNull);
      expect(search.state, isA<SearchFailed>());
      expect(releases, 1);
      expect(analysis.sharing, isFalse);
    },
  );

  test(
    'throwing release cannot report completion or strand running state',
    () async {
      final search = searchWith(
        ScriptedEvaluator(),
        release: () async {
          releases++;
          throw StateError('release failed');
        },
      );
      expect(await search.start(request), isNull);
      expect(search.state, isA<SearchFailed>());
      expect(releases, 1);
      expect(analysis.sharing, isFalse);
      expect(search.canStart, isTrue);
    },
  );

  test(
    'cancel waits for already-started release and consumes its failure',
    () async {
      final evaluator = GatedEvaluator();
      final entered = Completer<void>();
      final release = Completer<void>();
      final search = searchWith(
        evaluator,
        release: () async {
          releases++;
          evaluator.release();
          entered.complete();
          await release.future;
          throw StateError('release failed');
        },
      );
      final running = search.start(request);
      while (evaluator.asked.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      search.cancel();
      await entered.future;
      await pumpEventQueue();
      expect(analysis.sharing, isTrue);
      expect(search.canStart, isFalse);
      release.complete();
      await running;
      expect(search.state, isA<SearchFailed>());
      expect(releases, 1);
      expect(analysis.sharing, isFalse);
    },
  );

  test(
    'disposal consumes a late throwing release without abandoning it',
    () async {
      final evaluator = GatedEvaluator();
      final entered = Completer<void>();
      final release = Completer<void>();
      final search = searchWith(
        evaluator,
        dispose: false,
        release: () async {
          releases++;
          evaluator.release();
          entered.complete();
          await release.future;
          throw StateError('release failed');
        },
      );
      final running = search.start(request);
      while (evaluator.asked.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      search.dispose();
      await entered.future;
      await pumpEventQueue();
      expect(analysis.sharing, isTrue);
      release.complete();
      await running;
      expect(releases, 1);
      expect(analysis.sharing, isFalse);
    },
  );

  test('a run keeps its tree for the Search tab and writes nothing', () async {
    final trees = <String>[];
    final search = searchWith(
      ScriptedEvaluator(scores: e4Best()),
      keepTree: (ref, tree, {required runId}) async => trees.add(tree),
    );
    expect(search.canStart, isTrue);
    expect(await search.start(request), isNull);
    final done = search.state as SearchDone;
    expect(done.complete, isTrue);
    expect(done.depth, 3);
    expect(done.nodes, greaterThan(1));
    final found = search.found!;
    expect(found.side, Side.white);
    final root = found.tree as OurNode;
    expect(root.chosen.move.san, 'e4');
    expect(fixture.store.documents.keys, [fixture.ref], reason: 'no draft');
    expect(fixture.onDisk, chapter, reason: 'the chapter is not written');
    expect(releases, 1);
    expect((jsonDecode(trees.single) as Map)['format'], 'opening_tree');
    expect(
      ((jsonDecode(trees.single) as Map)['config'] as Map)['eval_depth'],
      14,
    );
    expect(search.canMakeLines, isTrue);
  });

  test(
    'a search from the opposite side saves both trees beside the chapter',
    () async {
      final saved = <(ChapterRef, Side)>[];
      final search = searchWith(
        ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e2e4': 1, 'e8d8': 1}),
        keepTree: (ref, tree, {required runId}) async {
          final decoded = decodeTreeV4(tree) as TreeDecoded;
          saved.add((ref, decoded.config.side));
        },
      );
      fixture.session.flip();
      const bothSides = SearchRequest(
        elo: 2200,
        depthPlies: 1,
        bothSides: true,
      );
      expect(await search.resume(bothSides, orAfresh: true), isNull);
      expect((search.state as SearchDone).complete, isTrue);
      expect(search.found!.side, Side.black);
      expect(search.canMakeLines, isFalse);
      expect(
        saved,
        unorderedEquals([(fixture.ref, Side.black), (fixture.ref, Side.white)]),
      );
    },
  );

  test('a failed tree save retains exact bytes and id for retry', () async {
    final pending = PendingWrites();
    final attempts = <(String, String)>[];
    var fail = true;
    final search = searchWith(
      ScriptedEvaluator(scores: e4Best()),
      pending: pending,
      keepTree: (_, text, {required runId}) async {
        attempts.add((runId, text));
        if (fail) throw StateError('disk full');
      },
    );
    await search.start(request);
    expect(search.state, isA<SearchDone>());
    expect(search.canRetryTree, isTrue);
    expect(await pending.settle(), isNotNull);
    fail = false;
    await search.retryTree();
    expect(attempts, hasLength(2));
    expect(attempts[0], attempts[1]);
    expect(search.canRetryTree, isFalse);
    expect(await pending.settle(), isNull);
  });

  test('accepted draft finishes after owner disposal', () async {
    final pending = PendingWrites();
    final search = searchWith(
      ScriptedEvaluator(scores: e4Best()),
      pending: pending,
      dispose: false,
    );
    await search.start(request);
    fixture.store.hold = true;
    final writing = search.makeLines();
    while (fixture.store.waiting == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    search.dispose();
    fixture.store.hold = false;
    fixture.store.releaseAll();
    await writing;
    expect(textOf(draft()), contains('[Event "Main (draft)"]'));
    expect(await pending.settle(), isNull);
  });

  test('the tree is read at the position on the board: by the moves from '
      'the document root, and nowhere off the search', () async {
    final search = searchWith(ScriptedEvaluator(scores: e4Best()));
    await search.start(request);
    final found = search.found!;
    const root = Fen(kingAndPawn);
    expect(found.at(root, const []), isA<OurNode>());
    expect(found.at(root, const ['e4']), isA<OpponentNode>());
    expect(found.at(root, const ['e4', 'Kd8']), isA<OurNode>());
    expect(found.at(root, const ['e4', 'Kf8']), isNull, reason: 'not played');
    expect(found.at(Fen.initial, const []), isNull, reason: 'another root');
  });

  test('the tree so far is shown while the search runs', () async {
    final search = searchWith(ScriptedEvaluator(scores: e4Best()));
    final shown = <SearchNode>[];
    search.addListener(() {
      if (search.running && search.found != null) shown.add(search.found!.tree);
    });
    await search.start(request);
    expect(shown, isNotEmpty);
    expect(shown.first, isA<OurNode>(), reason: 'the root was answered first');
  });

  test('back restores an earlier root and reuses its scores', () async {
    final evaluator = ScriptedEvaluator();
    final search = searchWith(evaluator);
    const shallow = SearchRequest(elo: 2200, depthPlies: 1);
    await search.start(shallow);
    final original = search.found!.tree;
    fixture.session.playMove('e2e4');
    await search.start(shallow);
    fixture.session.cursor.back();
    expect(search.nodeAtBoard(), same(original));
    evaluator.asked.clear();
    await search.start(shallow);
    expect(search.found!.tree.fen, original.fen);
    expect(evaluator.asked, isEmpty);
  });

  test(
    'the current root stays preferred when the result history is full',
    () async {
      final search = searchWith(ScriptedEvaluator());
      for (var rating = 1800; rating < 1820; rating++) {
        await search.start(SearchRequest(elo: rating, depthPlies: 1));
        expect(search.nodeAtBoard(), same(search.found!.tree));
      }
    },
  );

  test('a finished search is not started again by browsing while its tree '
      'is saved', () async {
    final gate = Completer<void>();
    var starts = 0;
    final evaluator = ScriptedEvaluator();
    final search = searchWith(
      evaluator,
      tools: (_) async {
        starts++;
        return SearchToolsReady(
          evaluator: evaluator,
          policy: const ScriptedPolicy({'e8d8': 1}),
          release: () async {},
        );
      },
      keepTree: (_, _, {required runId}) => gate.future,
    );
    final run = search.start(const SearchRequest(elo: 2200, depthPlies: 1));
    while (search.state is! SearchDone) {
      await Future<void>.delayed(Duration.zero);
    }
    fixture.session.playMove('e2e4');
    gate.complete();
    await run;
    await pumpEventQueue(times: 100);
    expect(starts, 1);
    expect(search.running, isFalse);
  });

  test('manual stop during navigation prevents an automatic restart', () async {
    final evaluator = GatedEvaluator();
    var starts = 0;
    final search = searchWith(
      evaluator,
      tools: (_) async {
        starts++;
        return SearchToolsReady(
          evaluator: evaluator,
          policy: const ScriptedPolicy({'e8d8': 1}),
          release: () async {},
        );
      },
    );
    final run = search.start(request);
    await pumpEventQueue();
    fixture.session.playMove('e2e4');
    search.finish();
    evaluator.release();
    await run;
    await pumpEventQueue();
    expect(starts, 1);
  });

  test('the way out waits for a tree still being written', () async {
    final pending = PendingWrites();
    final release = Completer<void>();
    final search = searchWith(
      ScriptedEvaluator(scores: e4Best()),
      pending: pending,
      keepTree: (_, _, {required runId}) => release.future,
    );
    final running = search.start(request);
    while (search.state is! SearchDone) {
      await Future<void>.delayed(Duration.zero);
    }
    var settled = false;
    final settling = pending.settle().then((_) => settled = true);
    await pumpEventQueue();
    expect(settled, isFalse);
    release.complete();
    await settling;
    await running;
  });

  test('a lost draft acknowledgement retries its exact destination', () async {
    final documents = _LostCreate(fixture.store);
    final search = searchWith(
      ScriptedEvaluator(scores: e4Best()),
      documents: documents,
    );
    await search.start(request);
    await search.makeLines();
    expect(search.lines, isA<LinesFailed>());
    expect(search.canMakeLines, isTrue);
    await search.makeLines();
    expect((search.lines as LinesWritten).draft, draft());
  });

  test('lines are written only when asked: a draft chapter beside the one '
      'the search started on, its moves carrying their values', () async {
    final search = searchWith(ScriptedEvaluator(scores: e4Best()));
    await search.start(request);
    expect(search.lines, isNull);
    await search.makeLines();
    final written = search.lines as LinesWritten;
    expect(written.draft, draft());
    expect(written.lines, greaterThan(0));
    final text = textOf(draft());
    expect(text, startsWith('// Main (draft)\n// Draft\n// Color: White\n'));
    expect(text, contains('[FEN "$kingAndPawn"]'));
    expect(text, contains('[%expectimax'));
    expect(fixture.onDisk, chapter, reason: 'the chapter is not written');
    expect(search.canMakeLines, isFalse, reason: 'once per run');
  });

  test('on the analysis board a run writes nothing and cannot become lines, '
      'for the side at the bottom of the board', () async {
    await fixture.session.showAnalysisBoard(
      analysisBoard(side: Side.black, root: const Fen(kingAndPawn)),
    );
    final search = searchWith(
      ScriptedEvaluator(),
      policy: const ScriptedPolicy({'e2e4': 1}),
    );
    expect(search.canStart, isTrue);
    final writes = fixture.store.creates.length;
    const shallow = SearchRequest(elo: 2200, depthPlies: 2);
    expect(await search.start(shallow), isNull);
    expect(search.state, isA<SearchDone>());
    expect(fixture.store.creates, hasLength(writes), reason: 'nothing saved');
    expect(search.found!.side, Side.black);
    expect(search.canMakeLines, isFalse);
  });

  test('Finish now stops after the expansion under way and keeps what the '
      'search has so far', () async {
    final search = searchWith(ScriptedEvaluator());
    // Finish as soon as the first position is answered.
    void finishEarly() {
      if (search.state case SearchRunning(:final nodes) when nodes > 1) {
        search.finish();
      }
    }

    search.addListener(finishEarly);
    await search.start(const SearchRequest(elo: 2200, depthPlies: 8));
    search.removeListener(finishEarly);
    final done = search.state as SearchDone;
    expect(done.complete, isFalse);
    expect(done.depth, lessThan(8));
    expect(search.found!.tree, isA<OurNode>(), reason: 'the root was answered');
    expect(releases, 1);
  });

  test('every move of ours is searched, the chapter\'s or not', () async {
    final evaluator = ScriptedEvaluator();
    final search = searchWith(evaluator);
    await search.start(request);
    final root = positionOf(kingAndPawn);
    expect(evaluator.asked, contains(afterUci(root, 'e2e4').fen));
    expect(evaluator.asked, contains(afterUci(root, 'e2e3').fen));
  });

  test('the engine pane goes on beside the run on a few cores, and on its own '
      'again after it', () async {
    final gate = GatedEvaluator();
    final search = searchWith(gate);
    final run = search.start(request);
    await pumpEventQueue();
    expect(
      analysis.state,
      isA<EngineRunning>().having(
        (state) => state.notice,
        'notice',
        'Slower while searching',
      ),
    );
    expect(analysis.sharing, isTrue);
    expect(engine.current.stopped, isFalse, reason: 'the pane still looks');
    expect(engine.current.threads, 1);
    expect(search.state, isA<SearchRunning>());
    gate.release();
    await run;
    expect(analysis.sharing, isFalse);
    expect(engine.current.stopped, isFalse);
    expect(engine.current.threads, isNull, reason: 'its own again');
  });

  test('a training sitting keeps the engine hidden over a run: one that '
      'outlives it, and one that ends during it, after which the engine '
      'goes on beside the run', () async {
    final sitting = Object();
    analysis.pause(sitting, 'Hidden while training');
    await searchWith(ScriptedEvaluator(scores: e4Best())).start(request);
    expect(analysis.pausedFor, 'Hidden while training');
    expect(analysis.state, isA<EnginePaused>());
    analysis.resume(sitting);
    expect(analysis.paused, isFalse);

    final gate = GatedEvaluator();
    final run = searchWith(gate).start(request);
    await pumpEventQueue();
    analysis.pause(sitting, 'Hidden while training');
    expect(analysis.state, isA<EnginePaused>());
    analysis.resume(sitting);
    expect(analysis.state, isA<EngineRunning>());
    expect(engine.current.threads, 1);
    gate.release();
    await run;
    expect(analysis.sharing, isFalse);
  });

  test('a second run is refused while one is running', () async {
    final gate = GatedEvaluator();
    final search = searchWith(gate);
    final run = search.start(request);
    await pumpEventQueue();
    expect(search.canStart, isFalse);
    expect(await search.start(request), 'A search is already running.');
    gate.release();
    await run;
  });

  test(
    'cancel stops the run, hands the engine back and writes nothing',
    () async {
      final gate = GatedEvaluator();
      final search = searchWith(gate);
      final run = search.start(request);
      await pumpEventQueue();
      search.cancel();
      expect((search.state as SearchRunning).cancelling, isTrue);
      expect(releases, 1, reason: 'the engine is let go at once');
      gate.release();
      await run;
      expect(search.state, isA<SearchIdle>());
      expect(fixture.store.documents.keys.map((r) => r.path), [
        fixture.ref.path,
      ]);
      expect(analysis.sharing, isFalse);
    },
  );

  test(
    'no engine is a failure named on the card, and the pane resumes',
    () async {
      final search = BoardSearch(
        session: fixture.session,
        jobs: jobs,
        documents: fixture.store,
        tools: (_) async =>
            const SearchToolsUnavailable('Stockfish is not installed'),
      );
      addTearDown(search.dispose);
      await search.start(request);
      expect(
        search.state,
        isA<SearchFailed>().having(
          (f) => f.reason,
          'reason',
          'Stockfish is not installed',
        ),
      );
      expect(analysis.sharing, isFalse);
    },
  );

  test('an engine that finishes starting after dispose is still handed '
      'back', () async {
    final starting = Completer<SearchTools>();
    final search = BoardSearch(
      session: fixture.session,
      jobs: jobs,
      documents: fixture.store,
      tools: (_) => starting.future,
    );
    final run = search.start(request);
    await pumpEventQueue();
    search.dispose();
    starting.complete(
      SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e8d8': 1}),
        release: () async => releases++,
      ),
    );
    await run;
    expect(releases, 1);
  });

  test('a draft name already taken gets the next number', () async {
    fixture.store.documents[draft()] = Opened('old', scriptedRevision('old'));
    final search = searchWith(ScriptedEvaluator(scores: e4Best()));
    await search.start(request);
    await search.makeLines();
    expect((search.lines as LinesWritten).draft, draft('Main (draft 2)'));
    expect(textOf(draft('Main (draft 2)')), contains('// Draft'));
    expect(textOf(draft()), 'old');
  });

  test(
    'lines that propose nothing new are a failure, not an empty draft',
    () async {
      // Horizon one: the best move is e4, which the chapter already plays.
      final search = searchWith(ScriptedEvaluator(scores: e4Best()));
      await search.start(const SearchRequest(elo: 2200, depthPlies: 1));
      await search.makeLines();
      expect(
        search.lines,
        isA<LinesFailed>().having(
          (f) => f.reason,
          'reason',
          contains('already'),
        ),
      );
      expect(fixture.store.documents.keys, hasLength(1));
    },
  );

  test('a new search waits for the accepted draft to finish', () async {
    final search = searchWith(ScriptedEvaluator(scores: e4Best()));
    await search.start(request);
    final making = search.makeLines();
    expect(await search.start(request), contains('Finish saving'));
    await making;
    expect(search.state, isA<SearchDone>());
    expect(textOf(draft()), contains('// Draft'));
    expect(search.canStart, isTrue);
  });

  test(
    'a store that refuses the draft is a failure named in the tab',
    () async {
      fixture.store.creates.add(const IoFailure('disk full'));
      final search = searchWith(ScriptedEvaluator(scores: e4Best()));
      await search.start(request);
      await search.makeLines();
      expect(
        search.lines,
        isA<LinesFailed>().having(
          (f) => f.reason,
          'reason',
          contains('disk full'),
        ),
      );
    },
  );

  test('a document this app may not write is searched but cannot become '
      'lines', () async {
    final readOnly = await openSession(chapter, readOnly: 'outside Documents');
    addTearDown(readOnly.dispose);
    final search = BoardSearch(
      session: readOnly.session,
      jobs: jobs,
      documents: readOnly.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e8d8': 1}),
        release: () async {},
      ),
    );
    addTearDown(search.dispose);
    expect(search.canStart, isTrue);
    expect(await search.start(request), isNull);
    expect(search.state, isA<SearchDone>());
    expect(search.canMakeLines, isFalse);
  });

  test('progress is the nodes and the depth of the run so far', () async {
    final search = searchWith(ScriptedEvaluator());
    final seen = <SearchRunning>[];
    search.addListener(() {
      if (search.state case final SearchRunning running) seen.add(running);
    });
    await search.start(request);
    expect(seen.first.of, 3);
    expect(seen.last.depth, 3);
    expect(seen.last.nodes, greaterThan(1));
  });

  test('back two roots still finds the first one', () async {
    final search = searchWith(ScriptedEvaluator());
    const shallow = SearchRequest(elo: 2200, depthPlies: 1);
    await search.start(shallow);
    final original = search.found!.tree;
    fixture.session.playMove('e2e4');
    await search.start(shallow);
    fixture.session.playMove('e8d8');
    await search.start(shallow);
    fixture.session.cursor.back();
    fixture.session.cursor.back();
    expect(search.nodeAtBoard(), same(original));
  });

  test('a board reached by another move order leaves the search of the first '
      'one shown', () async {
    final search = searchWith(ScriptedEvaluator());
    const shallow = SearchRequest(elo: 2200, depthPlies: 1);
    Future<SearchNode> searchedAfter(List<String> moves) async {
      fixture.session.cursor.goTo(const NodePath.root());
      moves.forEach(fixture.session.playMove);
      await search.start(shallow);
      return search.found!.tree;
    }

    final first = await searchedAfter(['e1d1', 'e8d8', 'd1e1', 'd8e8']);
    final second = await searchedAfter(['e1f1', 'e8f8', 'f1e1', 'f8e8']);
    expect(second.fen, first.fen);
    await searchedAfter(['e2e4']);
    await searchedAfter(['e2e3']);
    fixture.session.cursor.goTo(const NodePath.root());
    ['e1d1', 'e8d8', 'd1e1', 'd8e8'].forEach(fixture.session.playMove);
    expect(search.nodeAtBoard(), same(first));
  });

  test(
    'the result history keeps the 32 searches before the current one',
    () async {
      final search = searchWith(ScriptedEvaluator());
      SearchRequest at(int elo) => SearchRequest(elo: elo, depthPlies: 1);
      for (var elo = 1800; elo < 1834; elo++) {
        await search.start(at(elo));
      }
      expect(search.nodeAtBoard(request: at(1801)), isNotNull);
      expect(
        search.nodeAtBoard(request: at(1800)),
        isNull,
        reason: 'the oldest',
      );
    },
  );

  test('a failed tree save is told, and so is giving it up', () async {
    final pending = PendingWrites();
    final search = searchWith(
      ScriptedEvaluator(scores: e4Best()),
      pending: pending,
      keepTree: (ref, text, {required runId}) async =>
          throw StateError('disk full'),
    );
    String? told;
    var notified = 0;
    search.addListener(() {
      told = search.treeSaveProblem;
      notified++;
    });
    await search.start(request);
    expect(told, isNotNull);
    notified = 0;
    search.discardTreeSave();
    expect(notified, 1);
    expect(told, isNull);
    expect(search.canRetryTree, isFalse);
  });

  test(
    'the root is a level of one, reported before anything is expanded',
    () async {
      final search = searchWith(ScriptedEvaluator());
      final seen = <SearchRunning>[];
      search.addListener(() {
        if (search.state case final SearchRunning running) seen.add(running);
      });
      await search.start(request);
      expect(
        seen.where((r) => r.depth == 0).map((r) => r.levelShare),
        contains(0.0),
      );
    },
  );

  test('the search starts from the board, not the chapter root', () async {
    fixture.session.cursor.forward();
    fixture.session.cursor.forward();
    final evaluator = ScriptedEvaluator();
    final search = searchWith(evaluator);
    await search.start(const SearchRequest(elo: 2200, depthPlies: 1));
    final board = positionOf(fixture.session.cursor.fen.value);
    expect(evaluator.asked.first, board.fen);
    expect(
      search.found!.at(const Fen(kingAndPawn), const ['e4', 'Kd8']),
      isA<OurNode>(),
    );
    // The lines are written from the chapter's root through the moves to
    // the board, so they can be dropped into the chapter.
    await search.makeLines();
    expect(textOf(draft()), contains('1. e4 Kd8 2. '));
  });

  test('with no depth it goes on until asked to stop after a level, then '
      'keeps what it points out', () async {
    final store = FindsStore.inMemory();
    addTearDown(store.close);
    final finds = Finds(store: () => store);
    addTearDown(finds.dispose);
    final search = searchWith(
      ScriptedEvaluator(scores: e4Best()),
      finds: finds,
    );
    search.addListener(() {
      if (search.state case SearchRunning(:final depth) when depth >= 2) {
        search.finishLevel();
      }
    });

    await search.start(const SearchRequest(elo: 2200));

    final done = search.state as SearchDone;
    expect(done.complete, isFalse);
    expect(done.depth, 2, reason: 'the level under way was finished');
    expect(finds.recorded, isA<FindsKept>());
    finds.load();
    // Every find's line runs from the chapter's root through the board.
    for (final kept in finds.all) {
      expect(kept.rootFen, const Fen(kingAndPawn));
      expect(kept.side, Side.white);
    }
  });
  test('no search starts while another engine job holds the machine, and '
      'one may once it is given back', () async {
    final search = searchWith(ScriptedEvaluator());
    final audit = Object();
    jobs.take(audit, 'auditing', kind: EngineJobKind.audit);
    expect(search.canStart, isFalse);
    expect(await search.start(const SearchRequest(elo: 1500)), isNotNull);
    expect(search.state, isA<SearchIdle>());
    var told = 0;
    search.addListener(() => told++);
    jobs.release(audit);
    expect(told, 1);
    expect(search.canStart, isTrue);
  });
}

/// Reports a failed acknowledgement after actually publishing the draft.
final class _LostCreate implements PgnDocumentStore {
  _LostCreate(this.inner);
  final ScriptedDocumentStore inner;
  final paths = <String>[];
  bool fail = true;
  @override
  Future<CreateResult> create(DocumentRef ref, String text) async {
    paths.add(ref.path);
    final result = await inner.create(ref, text);
    if (fail) {
      fail = false;
      return const IoFailure('lost creation acknowledgement');
    }
    return result;
  }

  @override
  Future<DocumentRead> open(DocumentRef ref) => inner.open(ref);
  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Decoder-shaped failure after the model port has successfully returned.
final class _BrokenWeights implements Map<String, double> {
  @override
  double? operator [](Object? key) => throw StateError('malformed weights');
  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
