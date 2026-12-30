import 'dart:async';
import 'dart:convert';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/search_config.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/search_seed.dart';
import 'package:chess_auto_prep/chess/generation/sources.dart';
import 'package:chess_auto_prep/chess/generation/tree_wire_v4.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/finds_store.dart';
import 'package:chess_auto_prep/storage/generation_trees.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/search/board_search.dart';
import 'package:chess_auto_prep/workspace/search/finds.dart';
import 'package:chess_auto_prep/workspace/search/search_opponents.dart';
import 'package:chess_auto_prep/workspace/search/search_states.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../chess/generation/scripted_sources.dart';
import '../chess/generation/search_harness.dart' show searchFrom, treeOf;
import '../support/scripted_engine.dart';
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

/// Resume goes on from a search kept in memory or saved beside the chapter,
/// and only from one this board and these settings can use.
void main() {
  late SessionFixture fixture;
  late EngineAnalysis analysis;
  late EngineJobs jobs;

  const request = SearchRequest(elo: 2200, depthPlies: 3);

  setUp(() async {
    fixture = await openSession(chapter);
    analysis = EngineAnalysis(
      fixture.session,
      () async => Started(ScriptedEngine()),
    );
    jobs = EngineJobs(analysis);
    await analysis.enable();
  });

  tearDown(() {
    analysis.dispose();
    fixture.dispose();
  });

  BoardSearch searchWith(
    PositionEvaluator evaluator, {
    TreeKeeper? keepTree,
    TreeLoader? loadTree,
    Finds? finds,
    SearchToolsFactory? tools,
  }) {
    final search = BoardSearch(
      session: fixture.session,
      jobs: jobs,
      documents: fixture.store,
      tools:
          tools ??
          (_) async => SearchToolsReady(
            evaluator: evaluator,
            policy: const ScriptedPolicy({'e8d8': 1}),
            release: () async {},
          ),
      keepTree: keepTree,
      loadTree: loadTree,
      finds: finds,
      clock: () => DateTime(2026, 9, 22, 12),
    );
    addTearDown(search.dispose);
    return search;
  }

  test(
    'a new owner resumes saved work at a greater depth without rescoring it',
    () async {
      String? saved;
      final first = searchWith(
        ScriptedEvaluator(),
        keepTree: (_, text, {required runId}) async {
          saved = text;
        },
      );
      await first.start(const SearchRequest(elo: 2200, depthPlies: 1));
      final prior = first.found!.tree as OurNode;
      final evaluator = ScriptedEvaluator();
      final restarted = searchWith(
        evaluator,
        loadTree: (_, _) => Stream.value(saved!),
      );
      expect(
        await restarted.resume(const SearchRequest(elo: 2200, depthPlies: 2)),
        isNull,
      );
      expect(restarted.state, isA<SearchDone>());
      expect(evaluator.asked, isNot(contains(prior.fen.value)));
      for (final move in prior.candidates) {
        expect(evaluator.asked, isNot(contains(move.child.fen.value)));
      }
      expect(
        (restarted.found!.tree as OurNode).candidates.first.child,
        isA<OpponentNode>(),
      );
    },
  );

  test('resuming an uncut builder tree scores and saves an unscored reply '
      'at the new horizon', () async {
    fixture.session.playMove('e2e4');
    final root = fixture.session.cursor.fen.value;
    final afterKd8 = afterUci(positionOf(root), 'e8d8').fen;
    const oldConfig = SearchConfig(
      side: Side.white,
      horizonPlies: 2,
      lossLimitCp: null,
    );
    final uncut = treeOf(
      await searchFrom(
        root,
        config: oldConfig,
        policy: const ScriptedPolicy({'e8d8': 0.95, 'e8f8': 0.05}),
      ),
    );
    final text = encodeTreeV4(
      uncut,
      oldConfig,
      complete: true,
      evalDepth: request.evalDepth,
      opponentRating: request.elo,
    );
    // The C builder scored our continuations without scoring the
    // opponent replies that led to them.
    final document = jsonDecode(text) as Map<String, Object?>;
    final tree = document['tree'] as Map<String, Object?>;
    for (final reply in (tree['children'] as List).cast<Map>()) {
      reply.remove('engine_eval_cp');
    }

    String? saved;
    final evaluator = ScriptedEvaluator(scores: {afterKd8: 300});
    final restarted = searchWith(
      evaluator,
      loadTree: (_, _) => Stream.value(jsonEncode(document)),
      keepTree: (_, text, {required runId}) async {
        saved = text;
      },
    );
    expect(
      await restarted.resume(const SearchRequest(elo: 2200, depthPlies: 1)),
      isNull,
    );
    expect(evaluator.asked, contains(afterKd8));
    final savedTree = (jsonDecode(saved!) as Map)['tree'] as Map;
    final kept = (savedTree['children'] as List).single as Map;
    expect(kept['fen'], afterKd8);
    expect(kept['engine_eval_cp'], 300);
  });

  test(
    'candidate count and reply coverage govern and survive the saved search',
    () async {
      String? saved;
      final search = searchWith(
        ScriptedEvaluator(),
        keepTree: (_, text, {required runId}) async {
          saved = text;
        },
      );
      const custom = SearchRequest(
        elo: 1800,
        depthPlies: 3,
        rootMoves: 2,
        replyFloor: 0.02,
      );
      await search.start(custom);
      final root = search.found!.tree as OurNode;
      expect(
        root.candidates.map((c) => c.move.san),
        hasLength(3),
        reason: 'the two root moves and the chapter\'s own e4 beside them',
      );
      expect(root.candidates.map((c) => c.move.san), contains('e4'));
      for (final candidate in root.candidates) {
        for (final reply in (candidate.child as OpponentNode).replies) {
          expect((reply.child as OurNode).candidates, hasLength(1));
        }
      }
      final config = (jsonDecode(saved!) as Map)['config'] as Map;
      expect(config['v2_max_our_moves'], 1);
      expect(config['v2_root_moves'], 2);
      expect(config['v2_reply_floor'], 0.02);
      final restarted = searchWith(
        ScriptedEvaluator(),
        loadTree: (_, _) => Stream.value(saved!),
      );
      expect(await restarted.resume(custom), isNull);
      expect(restarted.state, isA<SearchDone>());
    },
  );

  test(
    'saved searches with every legal move at the root are refused',
    () async {
      String? saved;
      final first = searchWith(
        ScriptedEvaluator(),
        keepTree: (_, text, {required runId}) async {
          saved = text;
        },
      );
      await first.start(request);
      final json = jsonDecode(saved!) as Map<String, Object?>;
      (json['config'] as Map).remove('v2_root_moves');
      final restarted = searchWith(
        ScriptedEvaluator(),
        loadTree: (_, _) => Stream.value(jsonEncode(json)),
      );
      expect(
        await restarted.resume(request),
        'The saved search uses different search settings or side.',
      );
    },
  );

  test(
    'resuming the mainline book keeps every master reply it saved',
    () async {
      const request = SearchRequest(
        elo: 2200,
        depthPlies: 1,
        method: SearchMethod.mainline,
      );
      const root = '4k3/8/8/8/8/8/4P3/4K3 b - - 0 1';
      Fen after(String uci) => fenOf(afterUci(positionOf(root), uci));
      final shares = {'e8d8': 0.625, 'e8f8': 0.25, 'e8d7': 0.075, 'e8f7': 0.05};
      final sans = {'e8d8': 'Kd8', 'e8f8': 'Kf8', 'e8d7': 'Kd7', 'e8f7': 'Kf7'};
      final book = OpponentNode.over(
        fen: const Fen(root),
        evalForUs: null,
        replies: [
          for (final MapEntry(key: uci, value: share) in shares.entries)
            ReplyMove(
              move: MoveRef(uci: uci, san: sans[uci]!),
              probability: share,
              child: HorizonNode(fen: after(uci), evalForUs: const Eval(300)),
            ),
        ],
      );
      final text = await encodeSearchTree(
        book,
        const SearchConfig(
          side: Side.white,
          horizonPlies: 1,
          lossLimitCp: null,
        ),
        complete: true,
        evalDepth: request.evalDepth,
        opponentRating: request.treeRating,
        evaluationSource: request.treeSource,
        replySource: request.replyKey,
      );

      final seed = await savedSeed(Stream.value(text), request, Side.white);

      final replies = ((seed as SeedFound).tree as OpponentNode).replies;
      expect({for (final r in replies) r.move.uci: r.probability}, shares);
    },
  );

  test('saved searches refuse a changed opponent rating', () async {
    String? saved;
    final first = searchWith(
      ScriptedEvaluator(),
      keepTree: (_, text, {required runId}) async {
        saved = text;
      },
    );
    await first.start(const SearchRequest(elo: 2200, depthPlies: 1));
    final restarted = searchWith(
      ScriptedEvaluator(),
      loadTree: (_, _) => Stream.value(saved!),
    );
    expect(
      await restarted.resume(const SearchRequest(elo: 1800, depthPlies: 2)),
      contains('original opponent rating'),
    );
    expect(restarted.state, isA<SearchIdle>());
  });

  test('saved searches refuse a changed reply source', () async {
    String? saved;
    final first = searchWith(
      ScriptedEvaluator(),
      keepTree: (_, text, {required runId}) async {
        saved = text;
      },
    );
    const masters = SearchRequest(
      elo: 2200,
      depthPlies: 1,
      replies: ReplySource.masters,
      fallbackUnder: 10,
    );
    await first.start(masters);
    expect(saved, contains('"v2_reply_source": "masters+maia<10"'));
    expect(saved, contains('"maia_only": false'));
    for (final other in const [
      SearchRequest(elo: 2200, depthPlies: 2),
      SearchRequest(elo: 2200, depthPlies: 2, replies: ReplySource.masters),
    ]) {
      final restarted = searchWith(
        ScriptedEvaluator(),
        loadTree: (_, _) => Stream.value(saved!),
      );
      expect(
        await restarted.resume(other),
        'Choose the reply source used by this saved search.',
      );
    }
    final same = searchWith(
      ScriptedEvaluator(),
      loadTree: (_, _) => Stream.value(saved!),
    );
    expect(
      await same.resume(
        const SearchRequest(
          elo: 2200,
          depthPlies: 2,
          replies: ReplySource.masters,
          fallbackUnder: 10,
        ),
      ),
      isNull,
    );
  });

  test('a saved search keeps who gave each position\'s replies, through '
      'Resume; a tree saved before that was kept says nothing', () async {
    // Masters played after 1.e4 here; everywhere else they have too few
    // games, and Maia answers.
    final masters = DatabaseOpponent(
      name: 'Lichess masters',
      played: (fen) async => PlayedFound(
        fen.value.startsWith('4k3/8/8/8/4P3/')
            ? const [(uci: 'e8d8', games: 70), (uci: 'e8f7', games: 30)]
            : const [(uci: 'e8d8', games: 2)],
      ),
      fallback: const ScriptedPolicy({'e8d8': 2, 'e8e7': 1}),
      fallbackUnder: 10,
    );
    Map<String, RepliesFrom?> fromIn(SearchNode tree) => {
      for (final c in (tree as OurNode).candidates)
        if (c.child case final OpponentNode node) c.move.uci: node.repliesFrom,
    };
    const request = SearchRequest(
      elo: 2200,
      depthPlies: 2,
      rootMoves: 6,
      replies: ReplySource.masters,
      fallbackUnder: 10,
    );
    String? saved;
    final first = searchWith(
      ScriptedEvaluator(),
      keepTree: (_, text, {required runId}) async {
        saved = text;
      },
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: masters,
        release: () async {},
      ),
    );
    await first.start(request);
    final searched = fromIn(first.found!.tree);
    expect(searched['e2e4'], RepliesFrom.games);
    expect(
      searched.values.where((from) => from == RepliesFrom.maia),
      isNotEmpty,
    );
    expect(saved, contains('"v2_replies_from": "maia"'));

    // Resumed with a model that names no source: the saved positions keep
    // theirs.
    final restarted = searchWith(
      ScriptedEvaluator(),
      loadTree: (_, _) => Stream.value(saved!),
    );
    expect(
      await restarted.resume(
        const SearchRequest(
          elo: 2200,
          depthPlies: 3,
          rootMoves: 6,
          replies: ReplySource.masters,
          fallbackUnder: 10,
        ),
      ),
      isNull,
    );
    expect(fromIn(restarted.found!.tree), searched);

    final older = saved!.replaceAll(
      RegExp(r'\n *"v2_replies_from": "\w+",'),
      '',
    );
    final seed = await savedSeed(Stream.value(older), request, Side.white);
    expect(fromIn((seed as SeedFound).tree).values.toSet(), {null});
  });

  group('resume passes over newer saved searches it cannot use', () {
    Future<String> savedAt(int elo) async {
      String? saved;
      final search = searchWith(
        ScriptedEvaluator(),
        keepTree: (_, text, {required runId}) async {
          saved = text;
        },
      );
      await search.start(SearchRequest(elo: elo, depthPlies: 1));
      return saved!;
    }

    test('an older tree at this rating is used', () async {
      final newer = await savedAt(2000);
      final older = await savedAt(1800);
      final prior = (jsonDecode(older) as Map)['tree'] as Map;
      final evaluator = ScriptedEvaluator();
      final restarted = searchWith(
        evaluator,
        loadTree: (_, _) => Stream.fromIterable([newer, older]),
      );
      expect(
        await restarted.resume(const SearchRequest(elo: 1800, depthPlies: 2)),
        isNull,
      );
      expect(restarted.state, isA<SearchDone>());
      expect(evaluator.asked, isNot(contains(prior['fen'])));
    });

    test('with none usable the newest refusal is said', () async {
      final newer = jsonDecode(await savedAt(1800)) as Map<String, Object?>;
      newer['v2_evaluation_source'] = 'elsewhere';
      final older = await savedAt(2000);
      final restarted = searchWith(
        ScriptedEvaluator(),
        loadTree: (_, _) => Stream.fromIterable([jsonEncode(newer), older]),
      );
      expect(
        await restarted.resume(const SearchRequest(elo: 1800, depthPlies: 2)),
        'Choose the evaluation source used by this saved search.',
      );
      expect(restarted.state, isA<SearchIdle>());
    });

    test('a malformed newest tree falls through to an older one', () async {
      final older = await savedAt(1800);
      final restarted = searchWith(
        ScriptedEvaluator(),
        loadTree: (_, _) => Stream.fromIterable(['{"tree": ', older]),
      );
      expect(
        await restarted.resume(const SearchRequest(elo: 1800, depthPlies: 2)),
        isNull,
      );
      expect(restarted.state, isA<SearchDone>());
    });

    test('no saved tree at the board says so', () async {
      final restarted = searchWith(
        ScriptedEvaluator(),
        loadTree: (_, _) => const Stream.empty(),
      );
      expect(
        await restarted.resume(request),
        'No saved search starts at this board position.',
      );
    });

    test('the Expectimax button searches afresh when there is nothing to '
        'continue, or only a search of other settings', () async {
      final other = await savedAt(2000);
      final restarted = searchWith(
        ScriptedEvaluator(),
        loadTree: (_, _) => Stream.value(other),
      );
      expect(
        await restarted.resume(
          const SearchRequest(elo: 1800, depthPlies: 1),
          orAfresh: true,
        ),
        isNull,
      );
      expect(restarted.state, isA<SearchDone>());
      expect(restarted.found!.request.elo, 1800);
    });
  });

  test('a board flipped while a saved search decodes starts no search for '
      'the other side', () async {
    String? saved;
    final first = searchWith(
      ScriptedEvaluator(),
      keepTree: (_, text, {required runId}) async {
        saved = text;
      },
    );
    await first.start(const SearchRequest(elo: 2200, depthPlies: 1));
    final store = FindsStore.inMemory();
    addTearDown(store.close);
    final finds = Finds(store: () => store);
    addTearDown(finds.dispose);
    var toolsTaken = 0;
    final restarted = searchWith(
      ScriptedEvaluator(),
      finds: finds,
      // The flip lands after the tree is delivered, while it decodes.
      loadTree: (_, _) async* {
        Timer.run(fixture.session.flip);
        yield saved!;
      },
      tools: (_) async {
        toolsTaken++;
        return SearchToolsReady(
          evaluator: ScriptedEvaluator(),
          policy: const ScriptedPolicy({'e8d8': 1}),
          release: () async {},
        );
      },
    );
    expect(
      await restarted.resume(const SearchRequest(elo: 2200, depthPlies: 2)),
      'The board changed while loading the search.',
    );
    expect(restarted.state, isA<SearchIdle>());
    expect(toolsTaken, 0);
    expect(store.all(), isEmpty);
  });

  for (final stop in <String, void Function(BoardSearch)>{
    'cancel': (search) => search.cancel(),
    'finish': (search) => search.finish(),
    'finish level': (search) => search.finishLevel(),
  }.entries) {
    test('${stop.key} invalidates a saved search still loading', () async {
      final reading = Completer<void>();
      final gate = Completer<void>();
      final evaluator = ScriptedEvaluator();
      final search = searchWith(
        evaluator,
        loadTree: (_, _) async* {
          if (!reading.isCompleted) reading.complete();
          await gate.future;
        },
      );
      final loading = search.resume(request, orAfresh: true);
      await reading.future;
      stop.value(search);
      gate.complete();
      expect(await loading, isNotNull);
      expect(evaluator.asked, isEmpty);
      expect(search.state, isA<SearchIdle>());
    });
  }

  test(
    'leaving and returning to the board invalidates a pending resume',
    () async {
      final reading = Completer<void>();
      final gate = Completer<void>();
      final evaluator = ScriptedEvaluator();
      final search = searchWith(
        evaluator,
        loadTree: (_, _) async* {
          if (!reading.isCompleted) reading.complete();
          await gate.future;
        },
      );
      final loading = search.resume(request, orAfresh: true);
      await reading.future;
      fixture.session.playMove('e2e4');
      fixture.session.cursor.back();
      gate.complete();
      expect(await loading, isNotNull);
      expect(evaluator.asked, isEmpty);
      expect(search.state, isA<SearchIdle>());
    },
  );

  test('an older resume cannot replace a newer completed search', () async {
    final reading = Completer<void>();
    final gate = Completer<void>();
    final search = searchWith(
      ScriptedEvaluator(),
      loadTree: (_, _) async* {
        if (!reading.isCompleted) reading.complete();
        await gate.future;
      },
    );
    final loading = search.resume(request, orAfresh: true);
    await reading.future;
    const newer = SearchRequest(elo: 1800, depthPlies: 1);
    await search.start(newer);
    final found = search.found;
    gate.complete();
    expect(await loading, isNotNull);
    expect(search.found, same(found));
    expect(search.found!.request, same(newer));
  });

  test(
    'the most recent resume wins even if the older load finishes first',
    () async {
      final gates = [Completer<void>(), Completer<void>()];
      final reads = [Completer<void>(), Completer<void>()];
      var loads = 0;
      final search = searchWith(
        ScriptedEvaluator(),
        loadTree: (_, _) async* {
          final at = loads++;
          if (at < gates.length) {
            reads[at].complete();
            await gates[at].future;
          }
        },
      );
      final older = search.resume(request, orAfresh: true);
      await reads[0].future;
      const newerRequest = SearchRequest(elo: 1800, depthPlies: 1);
      final newer = search.resume(newerRequest, orAfresh: true);
      await reads[1].future;
      gates[0].complete();
      expect(await older, isNotNull);
      expect(search.state, isA<SearchIdle>());
      gates[1].complete();
      expect(await newer, isNull);
      expect(search.found!.request, same(newerRequest));
    },
  );

  test('a search gone on from says the depth its tree has reached, and keeps '
      'saying it when paused before it gets further', () async {
    final search = searchWith(ScriptedEvaluator());
    await search.start(request);
    final seen = <int>[];
    void changed() {
      if (search.state case SearchRunning(:final depth, stopping: false)) {
        seen.add(depth);
        search.finish();
      }
    }

    search.addListener(changed);
    await search.resume(const SearchRequest(elo: 2200, depthPlies: 5));
    search.removeListener(changed);
    expect(seen, [3]);
    expect(
      search.state,
      isA<SearchDone>()
          .having((s) => s.depth, 'depth', 3)
          .having((s) => s.complete, 'complete', isFalse),
    );
  });

  test('a shallower search gone on from a deeper one counts only the '
      'positions it keeps', () async {
    final search = searchWith(ScriptedEvaluator());
    await search.start(const SearchRequest(elo: 2200, depthPlies: 5));
    final deep = (search.state as SearchDone).nodes;
    final seen = <int>[];
    void changed() {
      if (search.state case SearchRunning(:final nodes)) seen.add(nodes);
    }

    search.addListener(changed);
    await search.resume(const SearchRequest(elo: 2200, depthPlies: 2));
    search.removeListener(changed);
    final kept = (search.state as SearchDone).nodes;
    expect(kept, lessThan(deep));
    expect(seen, everyElement(kept));
  });
}
