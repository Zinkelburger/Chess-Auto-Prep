// The Expectimax tab's owner under random commands: searches started,
// paused, finished, cancelled and gone on from while the board moves and
// turns, saves fail and the app is closed and opened again. Whatever the
// order, the engine is handed back, nothing runs on, and every number kept
// is the plain recursion's for that board and that side.

import 'dart:async';
import 'dart:math' as math;

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/chess/generation/tree_wire_v4_reader.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/pending_writes.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/search/board_search.dart';
import 'package:chess_auto_prep/workspace/search/search_states.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../chess/generation/solved_tree.dart';
import '../support/expectimax_oracle.dart';
import '../support/gen/command_gen.dart';
import '../support/gen/search_world.dart';
import '../support/gen/tree_gen.dart' show nodesWithParents;
import '../support/props.dart';
import '../support/scripted_engine.dart';
import '../support/session_fixture.dart';

const _runs = 60;

/// The First move every search here asks for.
const _firstMoves = 2;

/// The board every search is on: a chapter for White with two ways to go,
/// one of them reached by two move orders.
const _chapter = '''
// Color: White

[Event "Main"]
[Result "*"]
[FEN "4k3/8/8/8/8/8/3PP3/4K3 w - - 0 1"]
[SetUp "1"]

1. e4 Kd7 (1... Kf7 2. d4 Ke6) 2. d4 Kd6 3. Kd2 *

[Event "Other"]
[Result "*"]
[FEN "4k3/8/8/8/8/8/3PP3/4K3 w - - 0 1"]
[SetUp "1"]

1. d4 Kd7 2. e4 Kd6 *
''';

enum _Do {
  search,
  pause,
  finishLevel,
  cancel,
  forward,
  back,
  other,
  flip,
  wait,
  settle,
  failSave,
  retrySave,
  reopen,
}

/// One thing the player, or the machine under them, does. [n] is how long,
/// how deep or which.
typedef _Command = ({_Do what, int n});

final Generator<_Command> _command = Generator(
  (rand) => (
    what: rand.pick(const [
      ..._Do.values,
      _Do.search,
      _Do.search,
      _Do.search,
      _Do.wait,
      _Do.wait,
      _Do.forward,
    ]),
    n: rand.between(0, 60),
  ),
  shrinker: (command) sync* {
    if (command.n > 0) {
      yield (what: command.what, n: 0);
      yield (what: command.what, n: command.n ~/ 2);
    }
  },
);

/// One engine a run was handed.
final class _Tools {
  bool released = false;
}

/// The app around the search: a chapter on the board, a disk, an engine.
final class _App {
  _App(this.world);

  final SearchWorld world;
  late final SessionFixture fixture;
  late final EngineAnalysis analysis;
  late final EngineJobs jobs;
  late BoardSearch search;
  final tools = <_Tools>[];
  final disk = <String>[];
  bool failNextSave = false;
  final started = <Future<String?>>[];
  final _solved = <String, Solved>{};
  final _problems = <String>[];

  /// The boards searched since the app was opened, by line and side.
  final _searched = <(String, Side)>{};

  Future<void> open() async {
    fixture = await openSession(_chapter);
    analysis = EngineAnalysis(
      fixture.session,
      () async => Started(ScriptedEngine()),
    );
    jobs = EngineJobs(analysis);
    _own();
  }

  void _own() {
    var last = (nodes: 0, depth: 0);
    search = BoardSearch(
      session: fixture.session,
      jobs: jobs,
      documents: fixture.store,
      pendingWrites: PendingWrites(),
      tools: (_) async => _engine(),
      keepTree: (_, text, {required runId}) async {
        await Future<void>.delayed(Duration.zero);
        if (failNextSave) {
          failNextSave = false;
          throw StateError('the disk is full');
        }
        disk.insert(0, text);
      },
      loadTree: (_, root) => Stream.fromIterable([
        for (final text in disk)
          if (text.contains('"fen": "${root.value}"') && _starts(text, root))
            text,
      ]),
    );
    final owner = search;
    owner.addListener(() {
      switch (owner.state) {
        case SearchRunning(:final nodes, :final depth):
          if (nodes < last.nodes || depth < last.depth) {
            _problems.add('progress went back: $last to $nodes at $depth');
          }
          last = (nodes: nodes, depth: depth);
        default:
          last = (nodes: 0, depth: 0);
      }
    });
  }

  bool _starts(String text, Fen root) => switch (decodeTreeV4(text)) {
    TreeDecoded(root: final tree) => tree.fen == root,
    _ => false,
  };

  SearchToolsReady _engine() {
    final mine = _Tools();
    tools.add(mine);
    final sources = WorldSources(
      world,
      turns: (placement) => placement.length % 5,
      refuses: (_) => mine.released,
    );
    return SearchToolsReady(
      evaluator: sources,
      policy: sources,
      candidates: sources,
      release: () async {
        expect(mine.released, isFalse, reason: 'released twice');
        mine.released = true;
      },
    );
  }

  SearchRequest _request(int n) => SearchRequest(
    elo: 2200,
    depthPlies: n % 5 == 4 ? null : 1 + n % 5,
    rootMoves: _firstMoves,
    bothSides: n % 7 == 0,
  );

  Future<void> run(_Command command) async {
    final session = fixture.session;
    final cursor = session.cursor;
    switch (command.what) {
      case _Do.search:
        started.add(search.resume(_request(command.n), orAfresh: true));
      case _Do.pause:
        search.finish();
      case _Do.finishLevel:
        search.finishLevel();
      case _Do.cancel:
        search.cancel();
      case _Do.forward:
        cursor.forward();
      case _Do.back:
        cursor.back();
      case _Do.other:
        final tree = session.tree!;
        final moves = tree.nodeAt(cursor.value)?.children ?? tree.children;
        if (moves.isNotEmpty) {
          session.playMove(moves[command.n % moves.length].uci);
        }
      case _Do.flip:
        session.flip();
      case _Do.wait:
        await _turns(command.n);
      case _Do.settle:
        await settled();
      case _Do.failSave:
        failNextSave = true;
      case _Do.retrySave:
        await search.retryTree();
      case _Do.reopen:
        search.dispose();
        await quiet();
        _searched.clear();
        _own();
    }
    expect(tools.where((t) => !t.released).length, lessThanOrEqualTo(1));
    _expectBoard();
  }

  Future<void> _turns(int n) async {
    for (var i = 0; i < n; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Waits for whatever was started to be over: it always is.
  Future<void> quiet() async {
    final all = Future.wait(started);
    var over = false;
    unawaited(all.whenComplete(() => over = true));
    for (var turn = 0; !over; turn++) {
      if (turn > 200000) fail('the search never ends: ${search.state}');
      await Future<void>.delayed(Duration.zero);
    }
    started.clear();
    expect(tools.where((t) => !t.released), isEmpty, reason: 'engine left');
    expect(jobs.heldByOther(this), isFalse, reason: 'machine still held');
  }

  Future<void> settled() async {
    // A search with no depth goes on until it is told to stop.
    await _turns(40);
    if (search.state case SearchRunning(of: null)) search.finishLevel();
    await quiet();
    expect(search.running, isFalse);
    _expectOutcome();
    for (final text in disk) {
      final read = decodeTreeV4(text) as TreeDecoded;
      _expectTrue(read.root, read.config.side, read.config.horizonPlies);
      if (read.complete) {
        expect(_waiting(read.root), isFalse, reason: 'saved as finished');
        expect(_owed(read.root, _firstMoves), isFalse);
      }
    }
    _expectBoard();
    expect(_problems, isEmpty);
  }

  bool _waiting(SearchNode tree) =>
      positionsIn(tree).any((p) => p.$1 is FrontierNode);

  /// Whether a first move of [tree] still holds fewer of ours than the
  /// [most] a first move is given: a later one gone on from, stopped before
  /// it was asked again.
  bool _owed(SearchNode tree, int most) => positionsIn(tree).any(
    (p) => switch (p) {
      (OurNode(:final fen, :final candidates), final ply, _) when ply < 2 =>
        candidates.length <
            math.min(most, legalMovesOf(positionFrom(fen.value)).length),
      _ => false,
    },
  );

  void _expectOutcome() {
    switch (search.state) {
      case SearchFailed(:final reason):
        fail('every source answers, yet: $reason');
      case SearchDone(:final nodes, :final depth, :final complete):
        final found = search.found!;
        _searched.add((found.target.sans.join(' '), found.side));
        expect(nodes, nodesIn(found.tree));
        expect(
          search.state,
          isA<SearchDone>().having((s) => s.stoppedBy, '', null),
        );
        expect(
          complete,
          !_waiting(found.tree) && !_owed(found.tree, found.request.rootMoves),
          reason: 'said to be finished',
        );
        final deepest = positionsIn(
          found.tree,
        ).map((p) => p.$2).reduce((a, b) => a > b ? a : b);
        if (!complete) expect(depth, deepest, reason: 'depth it says');
        if (search.treeSaveProblem == null) {
          expect(
            disk.map((text) => (decodeTreeV4(text) as TreeDecoded).root.fen),
            contains(found.tree.fen),
          );
        }
      case SearchIdle():
      case SearchRunning():
    }
  }

  /// What the tab shows for the board is a tree of that board, for the side
  /// asked about.
  void _expectBoard() {
    for (final side in Side.values) {
      final node = search.nodeAtBoard(side: side);
      if (node == null) {
        expect(_searched, isNot(contains((_line, side))), reason: 'forgotten');
        continue;
      }
      expect(node.fen, fixture.session.cursor.fen);
      if (node is OurNode) expect(node.fen.whiteToMove, side == Side.white);
      if (node is OpponentNode) {
        expect(node.fen.whiteToMove, side == Side.black);
      }
    }
    // While it runs a search shows the tree it goes on from, which may be a
    // shallower one's.
    if (search.found case final found? when search.state is SearchDone) {
      _expectTrue(found.tree, found.side, found.request.depthPlies);
    }
  }

  String get _line {
    final session = fixture.session;
    return [
      for (final move in session.tree!.lineTo(session.cursor.value)) move.san,
    ].join(' ');
  }

  /// [tree] is the plain recursion's for its root and [side], as far as it
  /// goes, once its first moves are all there. White's searches may hold the
  /// chapter's moves or not, by which way the board was turned.
  void _expectTrue(SearchNode tree, Side side, int? depth) {
    if (_owed(tree, _firstMoves)) return;
    Object? why;
    for (final pinned in [side == Side.white, false]) {
      try {
        _expectAs(tree, side, depth, pinned: pinned);
        return;
      } on TestFailure catch (failure) {
        why ??= failure;
      }
    }
    fail('$why');
  }

  void _expectAs(
    SearchNode tree,
    Side side,
    int? depth, {
    required bool pinned,
  }) {
    final deepest = positionsIn(
      tree,
    ).map((p) => p.$2).reduce((a, b) => a > b ? a : b);
    final horizon = depth ?? deepest + 1;
    final fresh = _solved['${tree.fen.value} $side $horizon $pinned'] ??= solve(
      positionFrom(tree.fen.value),
      configWith(
        _request(0).expectimaxFor(side, pins: pinned ? _pins : const {}),
        horizon: () => horizon,
      ),
      world,
      most: 20000,
    )!;
    expectSolved(tree, fresh, whole: false);
  }

  /// The chapter's own moves for White, by the position they are played in.
  late final Map<String, Set<String>> _pins = () {
    final played = <String, Set<String>>{};
    for (final (at, node) in nodesWithParents(fixture.session.tree!)) {
      if (!at.whiteToMove) continue;
      played.putIfAbsent(at.position, () => {}).add(node.uci);
    }
    return played;
  }();

  Future<void> close() async {
    search.dispose();
    await quiet();
    jobs.dispose();
    analysis.dispose();
    fixture.dispose();
  }
}

void main() {
  // Seeds 806487 and 806494: a board turned while the engine still scored it
  // was reported as the engine's failure.
  forAllAsync(
    'whatever is pressed, in whatever order, the engine is handed '
    'back and every tree is the true one for its board and '
    'side',
    commandLists(_command, min: 2, max: 14),
    (commands) async {
      final app = _App(
        SearchWorld(seed: commands.first.n, replies: ReplyStyle.few),
      );
      await app.open();
      try {
        for (final command in commands) {
          await app.run(command);
        }
        await app.settled();
      } finally {
        await app.close();
      }
    },
    runs: _runs,
    // A board turned while the engine still scored it was reported as the
    // engine's failure. A shallower search counted the positions it had left
    // behind. A finished search gone on from and paused was no longer
    // finished.
    regressionSeeds: const [806487, 806494, 300086, 300263, 900235],
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
