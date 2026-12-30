import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/draft_lines.dart'
    show continuationPlies;
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/evaluation_source.dart';
import 'package:chess_auto_prep/chess/generation/legal_moves.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/sources.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pv_text.dart';
import 'package:chess_auto_prep/engines/engine_line.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/engines/on_demand_evaluator.dart';
import 'package:chess_auto_prep/net/chessdb_moves.dart';
import 'package:chess_auto_prep/net/remote_queue.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/explorer/opening_names.dart';
import 'package:chess_auto_prep/workspace/search/board_search.dart';
import 'package:chess_auto_prep/workspace/search/search_states.dart';
import 'package:dartchess/dartchess.dart' show Position;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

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

/// The same board where the chapter answers with 1.e3, as ChessDB does in
/// the mainline books here: a book plays the chapter's own moves.
final bookChapter = chapter.replaceFirst('1. e4 Kd8', '1. e3 Kf8');

void main() {
  late SessionFixture fixture;
  late EngineAnalysis analysis;

  Future<void> openBookChapter() async {
    fixture.externalEdit(bookChapter);
    await fixture.session.open(fixture.ref);
  }

  setUp(() async {
    fixture = await openSession(chapter);
    final engine = ScriptedEngine();
    analysis = EngineAnalysis(fixture.session, () async => Started(engine));
    await analysis.enable();
  });

  tearDown(() {
    analysis.dispose();
    fixture.dispose();
  });

  test('each drafted line goes on with the engine\'s best line from where '
      'the search left it, asked for when the run had none', () async {
    final scores = {afterUci(positionOf(kingAndPawn), 'e2e4').fen: -100};
    final continuations = _FirstLegalLine();
    var releases = 0;
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(scores: scores),
        policy: const ScriptedPolicy({'e8d8': 1}),
        continuations: continuations,
        release: () async => releases++,
      ),
      clock: () => DateTime(2026, 9, 22, 12),
    );
    addTearDown(search.dispose);
    await search.start(const SearchRequest(elo: 2200, depthPlies: 3));
    await search.makeLines();
    final written = search.lines as LinesWritten;
    expect(continuations.asked, isNotEmpty);
    expect(releases, 2, reason: 'the engine is let go again after the ends');
    final text = switch (fixture.store.documents[written.draft]) {
      Opened(:final text) => text,
      _ => fail('the draft was not written'),
    };
    final draft = await readChapter(name: 'draft', text: text);
    final game = draft.treeInChapter(draft.lines.first)!;
    var node = game.children.first;
    final comments = <String?>[node.comment];
    while (node.children.isNotEmpty) {
      node = node.children.first;
      comments.add(node.comment);
    }
    expect(comments.first, contains('[%expectimax'));
    expect(
      comments.reversed.takeWhile((comment) => comment == null).length,
      continuationPlies,
    );
  });

  for (final (label, next, reusable) in const [
    ('same evaluation settings', SearchRequest(elo: 2200, depthPlies: 3), true),
    (
      'changed depth',
      SearchRequest(elo: 2200, depthPlies: 3, evalDepth: 20),
      false,
    ),
    (
      'changed source',
      SearchRequest(elo: 2200, depthPlies: 3, source: EvaluationSource.lichess),
      false,
    ),
  ]) {
    test('draft continuations respect $label', () async {
      final first = _FirstLegalLine();
      final continuations = _FirstLegalLine();
      var useFirst = true;
      final search = BoardSearch(
        session: fixture.session,
        jobs: EngineJobs(analysis),
        documents: fixture.store,
        tools: (_) async => SearchToolsReady(
          evaluator: useFirst ? first : ScriptedEvaluator(),
          policy: const ScriptedPolicy({'e8d8': 1}),
          continuations: continuations,
          release: () async {},
        ),
      );
      addTearDown(search.dispose);
      await search.start(const SearchRequest(elo: 2200, depthPlies: 3));
      expect(first.asked, isNotEmpty);
      useFirst = false;
      await search.start(next);
      await search.makeLines();
      expect(search.lines, isA<LinesWritten>());
      expect(continuations.asked, reusable ? isEmpty : isNotEmpty);
    });
  }

  test('a trap after moves the chapter has is no line, and the count is what '
      'the draft holds', () async {
    fixture.externalEdit(
      chapter.replaceFirst('1. e4 Kd8 *', '1. e4 Kd8 2. Kd2 *'),
    );
    await fixture.session.open(fixture.ref);
    final trap = pvMoves(const Fen(kingAndPawn), [
      'e2e4',
      'e8d8',
      'e1d2',
      'd8c8',
    ]).last.after;
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(scores: {trap.value: 200}),
        policy: const ScriptedPolicy({
          'e8d8': 0.5,
          'e8f8': 0.5,
          'd8c8': 0.5,
          'd8e8': 0.5,
          'f8g8': 0.5,
          'f8e8': 0.5,
        }),
        release: () async {},
      ),
    );
    addTearDown(search.dispose);
    await search.start(const SearchRequest(elo: 2200, depthPlies: 4));
    await search.makeLines();
    final written = search.lines as LinesWritten;
    final text = switch (fixture.store.documents[written.draft]) {
      Opened(:final text) => text,
      _ => fail('the draft was not written'),
    };
    final draft = await readChapter(name: 'draft', text: text);
    expect(draft.lines, hasLength(written.lines));
    expect(text, isNot(contains('Kc8')));
  });

  group('lines are not written for a chapter that has moved since the '
      'search', () {
    Future<BoardSearch> searched({OpeningNames? openings}) async {
      final search = BoardSearch(
        session: fixture.session,
        jobs: EngineJobs(analysis),
        documents: fixture.store,
        openings: openings,
        tools: (_) async => SearchToolsReady(
          evaluator: ScriptedEvaluator(
            scores: {afterUci(positionOf(kingAndPawn), 'e2e4').fen: -100},
          ),
          policy: const ScriptedPolicy({'e8d8': 1}),
          release: () async {},
        ),
        clock: () => DateTime(2026, 9, 22, 12),
      );
      addTearDown(search.dispose);
      await search.start(const SearchRequest(elo: 2200, depthPlies: 3));
      expect(search.canMakeLines, isTrue);
      return search;
    }

    void expectNoDraft() {
      expect(
        fixture.store.documents.keys.where(
          (ref) => ref.path.endsWith('(draft).pgn'),
        ),
        isEmpty,
      );
    }

    Future<void> renameFolder() async {
      final from = p.dirname(fixture.ref.path);
      final to = p.join(p.dirname(from), 'KID 1.e4');
      expect(await fixture.store.moveFolder(from, to), isA<FolderMoved>());
      fixture.session.relocated(
        ChapterRef.at(p.join(to, p.basename(fixture.ref.path))),
      );
    }

    test('its folder renamed while the lines were prepared', () async {
      final from = p.dirname(fixture.ref.path);
      final names = OpeningNames(() async {
        await renameFolder();
        return const [];
      });
      addTearDown(names.dispose);
      final search = await searched(openings: names);
      await search.makeLines();
      expect(search.lines, isA<LinesFailed>());
      expect(
        fixture.store.documents.keys.where((ref) => p.isWithin(from, ref.path)),
        isEmpty,
        reason: 'the old folder is not made again',
      );
      expectNoDraft();
    });

    test('its folder renamed', () async {
      final search = await searched();
      final from = p.dirname(fixture.ref.path);
      await renameFolder();
      await search.makeLines();
      expect(search.lines, isA<LinesFailed>());
      expect(
        fixture.store.documents.keys.where((ref) => p.isWithin(from, ref.path)),
        isEmpty,
        reason: 'the old folder is not made again',
      );
      expectNoDraft();
    });

    test('it moved to another folder', () async {
      final search = await searched();
      final to = ChapterRef.at('/repertoires/Other/Main.pgn');
      expect(
        await fixture.store.move(
          fixture.ref,
          to,
          expected: scriptedRevision(chapter),
        ),
        isA<Moved>(),
      );
      fixture.session.relocated(to);
      await search.makeLines();
      expect(search.lines, isA<LinesFailed>());
      expectNoDraft();
    });
  });

  test('the ChessDB mainline book is built from ChessDB and the masters, '
      'with no engine, and becomes lines the same way', () async {
    await openBookChapter();
    String at(List<String> ucis) {
      var fen = const Fen(kingAndPawn);
      for (final uci in ucis) {
        fen = pvMoves(fen, [uci]).single.after;
      }
      return fen.position;
    }

    final book = {
      at([]): [(uci: 'e2e3', cp: 100)],
      at(['e2e3']): [(uci: 'e8d7', cp: -100), (uci: 'e8f7', cp: -120)],
      at(['e2e3', 'e8d7']): [(uci: 'e1d2', cp: 90)],
    };
    var built = 0;
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (request) async {
        expect(request.method, SearchMethod.mainline);
        built++;
        return _bookOver((fen) => book[fen.position] ?? const []);
      },
      clock: () => DateTime(2026, 9, 22, 12),
    );
    addTearDown(search.dispose);
    expect(
      await search.start(
        const SearchRequest(elo: 2200, method: SearchMethod.mainline),
      ),
      isNull,
    );
    expect(search.state, isA<SearchDone>());
    expect((search.state as SearchDone).complete, isTrue);
    await search.makeLines();
    final written = search.lines as LinesWritten;
    final text = switch (fixture.store.documents[written.draft]) {
      Opened(:final text) => text,
      _ => fail('the draft was not written'),
    };
    expect(text, contains('1. e3 '));
    expect(text, contains(' Kd7 '));
    expect(text, contains('2. Kd2 '));
    expect(built, 1, reason: 'no engine is asked to continue the book');
  });

  test('a mainline book ChessDB stops answering is kept and says so, not '
      'finished', () async {
    await openBookChapter();
    var asked = 0;
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => _bookOver(
        (fen) => ++asked == 1 ? const [(uci: 'e2e3', cp: 100)] : null,
      ),
    );
    addTearDown(search.dispose);
    await search.start(
      const SearchRequest(elo: 2200, method: SearchMethod.mainline),
    );
    final done = search.state as SearchDone;
    expect(done.sourceLost, isTrue);
    expect(done.budgetReached, isFalse);
    expect(done.complete, isFalse);
    expect(search.found!.tree, isA<OurNode>(), reason: 'what it had is kept');
  });

  test('what Stockfish said in a search before is not the book\'s', () async {
    await openBookChapter();
    final after = pvMoves(const Fen(kingAndPawn), ['e2e3']).single.after;
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (request) async => request.method == SearchMethod.mainline
          ? _bookOver(
              (fen) => fen.position == const Fen(kingAndPawn).position
                  ? const [(uci: 'e2e3', cp: 100)]
                  : const [],
            )
          : SearchToolsReady(
              evaluator: _FirstLegalLine(),
              policy: const ScriptedPolicy({'e8d8': 1}),
              release: () async {},
            ),
    );
    addTearDown(search.dispose);
    await search.start(const SearchRequest(elo: 2200, depthPlies: 1));
    expect(search.engineDepthAt(after), isNotNull);
    await search.start(
      const SearchRequest(elo: 2200, method: SearchMethod.mainline),
    );
    expect(search.state, isA<SearchDone>());
    expect(search.engineDepthAt(after), isNull);
  });

  test('one position ChessDB does not answer leaves the book to resume, '
      'not stopped as an outage', () async {
    await openBookChapter();
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => _bookOver(
        (fen) => const [(uci: 'e2e3', cp: 100)],
        missed: {
          pvMoves(const Fen(kingAndPawn), ['e2e3']).single.after.position,
        },
      ),
    );
    addTearDown(search.dispose);
    await search.start(
      const SearchRequest(elo: 2200, method: SearchMethod.mainline),
    );
    final done = search.state as SearchDone;
    expect(done.complete, isFalse, reason: 'the missed position is to do');
    expect(done.sourceLost, isFalse, reason: 'one miss is not an outage');
    expect(done.budgetReached, isFalse);
    final after = (search.found!.tree as OurNode).chosen.child;
    expect(after, isA<FrontierNode>());
  });

  test('a mainline book plays the move the chapter has, not ChessDB\'s, so '
      'its lines can be added to the chapter', () async {
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => _bookOver(
        (fen) => fen.position == const Fen(kingAndPawn).position
            ? const [(uci: 'e2e3', cp: 100), (uci: 'e2e4', cp: 60)]
            : const [],
      ),
    );
    addTearDown(search.dispose);
    await search.start(
      const SearchRequest(elo: 2200, method: SearchMethod.mainline),
    );
    final tree = search.found!.tree as OurNode;
    expect(tree.candidates.map((c) => c.move.san), ['e4']);
    expect(tree.chosen.child.evalForUs.cp, 60);
  });

  group('a master reply ChessDB does not know', () {
    setUp(openBookChapter);

    // The board's own position is the one it does not know, the shortest
    // such book.
    Future<BoardSearch> asking(Future<EngineStart> Function() engine) async {
      final search = BoardSearch(
        session: fixture.session,
        jobs: EngineJobs(analysis),
        documents: fixture.store,
        tools: (_) async => _bookOver((_) => const [], engine: engine),
      );
      addTearDown(search.dispose);
      return search;
    }

    const request = SearchRequest(elo: 2200, method: SearchMethod.mainline);

    test('is answered by Stockfish, which goes when the run is over', () async {
      final engine = ScriptedEngine();
      final search = await asking(() async => Started(engine));
      final run = search.start(request);
      await pumpEventQueue();
      expect(engine.current.depth, 30);
      engine.current
        ..emit(
          const EngineLine(
            depth: 30,
            multiPv: 1,
            score: Centipawns(120),
            pv: ['e2e3'],
          ),
        )
        ..end();
      await run;
      expect((search.state as SearchDone).complete, isTrue);
      final tree = search.found!.tree as OurNode;
      expect(tree.chosen.move.san, 'e3');
      expect(tree.evalForUs.cp, 120);
      expect(engine.quitCalled, isTrue);
    });

    test('is written with what Stockfish expects after its answer', () async {
      // A chapter that has no move there yet.
      fixture.externalEdit(chapter.replaceFirst('1. e4 Kd8 ', ''));
      await fixture.session.open(fixture.ref);
      final engine = ScriptedEngine();
      final search = await asking(() async => Started(engine));
      final run = search.start(request);
      await pumpEventQueue();
      engine.current
        ..emit(
          const EngineLine(
            depth: 30,
            multiPv: 1,
            score: Centipawns(120),
            pv: ['e2e3', 'e8d8', 'e1d2'],
          ),
        )
        ..end();
      await run;
      await search.makeLines();
      final written = search.lines as LinesWritten;
      final text = (fixture.store.documents[written.draft]! as Opened).text;
      expect(
        text,
        contains(RegExp(r'1\. e3 \{[^}]*\} (1\.\.\. )?Kd8 2\. Kd2')),
      );
    });

    test('does not hold up a pause while Stockfish thinks', () async {
      final engine = ScriptedEngine();
      final search = await asking(() async => Started(engine));
      final run = search.start(request);
      await pumpEventQueue();
      expect(engine.searches, hasLength(1));
      search.finish();
      await run;
      expect(
        search.state,
        isA<SearchIdle>(),
        reason: 'nothing found, no failure',
      );
      expect(engine.quitCalled, isTrue);
    });

    test('is left to do, and the status says why, when Stockfish cannot '
        'answer it', () async {
      final search = BoardSearch(
        session: fixture.session,
        jobs: EngineJobs(analysis),
        documents: fixture.store,
        tools: (_) async => _bookOver(
          (fen) => fen.position == const Fen(kingAndPawn).position
              ? const [(uci: 'e2e3', cp: 100)]
              : fen.value.contains(' b ')
              ? const [(uci: 'e8d8', cp: -100)]
              : const [],
          engine: () async => const StartFailed('not here'),
        ),
      );
      addTearDown(search.dispose);
      await search.start(request);
      final done = search.state as SearchDone;
      expect(done.complete, isFalse);
      expect(
        done.stoppedBy,
        'Stockfish could not answer where ChessDB had nothing',
      );
    });

    test('says so when Stockfish does not start', () async {
      final search = await asking(() async => const StartFailed('not here'));
      await search.start(request);
      expect(
        (search.state as SearchFailed).reason,
        contains('ChessDB does not know it and Stockfish gave no answer.'),
      );
    });
  });

  test('a book run out of requests ends as the position budget, not as '
      'ChessDB going quiet', () async {
    await openBookChapter();
    final search = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async =>
          _bookOver((fen) => const [(uci: 'e2e3', cp: 100)], limit: 1),
    );
    addTearDown(search.dispose);
    await search.start(
      const SearchRequest(elo: 2200, method: SearchMethod.mainline),
    );
    final done = search.state as SearchDone;
    expect(done.budgetReached, isTrue);
    expect(done.sourceLost, isFalse);
    expect(done.complete, isFalse);
  });

  group('making lines', () {
    late BoardSearch search;
    late EngineJobs jobs;
    late _FirstLegalLine continuations;
    var toolsAsked = 0;

    setUp(() {
      toolsAsked = 0;
      continuations = _FirstLegalLine();
      jobs = EngineJobs(analysis);
      search = BoardSearch(
        session: fixture.session,
        jobs: jobs,
        documents: fixture.store,
        tools: (_) async {
          toolsAsked++;
          return SearchToolsReady(
            evaluator: ScriptedEvaluator(
              scores: {afterUci(positionOf(kingAndPawn), 'e2e4').fen: -100},
            ),
            policy: const ScriptedPolicy({'e8d8': 1}),
            continuations: continuations,
            release: () async {},
          );
        },
        clock: () => DateTime(2026, 9, 22, 12),
      );
      addTearDown(search.dispose);
    });

    test('while another job holds the machine writes the lines as they are, '
        'without the engine', () async {
      await search.start(const SearchRequest(elo: 2200, depthPlies: 3));
      final asked = toolsAsked;
      final other = Object();
      expect(
        jobs.take(other, 'reviewing a game', kind: EngineJobKind.review),
        isTrue,
      );
      await search.makeLines();
      expect(search.lines, isA<LinesWritten>());
      expect(toolsAsked, asked, reason: 'the machine was not this job\'s');
      expect(continuations.asked, isEmpty);
      expect(jobs.heldByOther(search), isTrue);
    });

    test('a draft whose save failed can be given up, once; a written one '
        'cannot', () async {
      await search.start(const SearchRequest(elo: 2200, depthPlies: 3));
      fixture.store.creates.add(const IoFailure('disk full'));
      await search.makeLines();
      expect(search.lines, isA<LinesFailed>());
      expect(search.canDiscardDraft, isTrue);
      search.discardDraftSave();
      expect(search.canDiscardDraft, isFalse);
      expect(
        (search.lines as LinesFailed).reason,
        startsWith('Draft save abandoned'),
      );
      expect(search.canStart, isTrue);

      await search.start(const SearchRequest(elo: 2200, depthPlies: 3));
      await search.makeLines();
      final written = search.lines;
      expect(written, isA<LinesWritten>());
      search.discardDraftSave();
      expect(search.lines, same(written));
    });
  });

  test('a root the chapter\'s games do not start from is left out of the '
      'draft', () async {
    fixture.dispose();
    fixture = await openSession('// Root: 1. e4\n$chapter');
    analysis.dispose();
    analysis = EngineAnalysis(
      fixture.session,
      () async => Started(ScriptedEngine()),
    );
    await analysis.enable();
    final own = BoardSearch(
      session: fixture.session,
      jobs: EngineJobs(analysis),
      documents: fixture.store,
      tools: (_) async => SearchToolsReady(
        evaluator: ScriptedEvaluator(),
        policy: const ScriptedPolicy({'e8d8': 1}),
        release: () async {},
      ),
    );
    addTearDown(own.dispose);
    await own.start(const SearchRequest(elo: 2200, depthPlies: 3));
    await own.makeLines();
    final written = own.lines as LinesWritten;
    final text = switch (fixture.store.documents[written.draft]) {
      Opened(:final text) => text,
      _ => fail('the draft was not written'),
    };
    expect(text, isNot(contains('// Root:')));
    expect(text, contains('// Draft'));
  });
}

/// The mainline book's tools over a ChessDB that answers [movesAt] — null
/// for a server error, which drops the run — and no master games. A
/// position in [missed] is answered 404: one position not answered. The run
/// may ask [limit] questions.
BookReady _bookOver(
  List<({String uci, int cp})>? Function(Fen fen) movesAt, {
  Set<String> missed = const {},
  int limit = 1000,
  Future<EngineStart> Function()? engine,
}) => BookReady(
  engine: OnDemandEvaluator(
    engine ?? () async => fail('ChessDB knew every position'),
    depth: 30,
  ),
  chessDb: ChessDbMoves(
    RemoteQueue(
      MockClient((request) async {
        final board = Fen(request.url.queryParameters['board']!);
        if (missed.contains(board.position)) return http.Response('', 404);
        final moves = movesAt(board);
        if (moves == null) return http.Response('', 503);
        // ChessDB's word for a position it has no move for.
        if (moves.isEmpty) return http.Response('unknown', 200);
        return http.Response(
          [for (final m in moves) 'move:${m.uci},score:${m.cp}'].join('|'),
          200,
        );
      }),
    ).run(limit: limit),
  ),
  practiceAt: (_) async => const [],
);

/// An engine whose best line is always the first legal move, again and
/// again: a real, legal line from any position.
final class _FirstLegalLine implements PositionEvaluator {
  final asked = <String>[];

  @override
  Future<EvaluationResult> evaluate(Position position) async {
    asked.add(position.fen);
    final pv = <String>[];
    var at = position;
    for (var i = 0; i < 8; i++) {
      final moves = legalMovesOf(at);
      if (moves.isEmpty) break;
      pv.add(moves.first.uci);
      at = at.play(moves.first.move);
    }
    return Evaluated(const Eval(0), depth: 14, pv: pv);
  }
}
