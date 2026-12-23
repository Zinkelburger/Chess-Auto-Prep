import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/my_games/my_games_part.dart';
import 'package:chess_auto_prep/net/recent_games.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:chess_auto_prep/workspace/workspace_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/monkey/monkey_puzzles.dart';
import '../support/my_games_fixture.dart';
import '../support/props.dart';
import '../support/tactics_fixture.dart';
import '../support/two_games_fixture.dart';
import '../support/window_fixture.dart';

/// The laws of a sitting in My games ([PuzzleLaws]), whatever is done to it
/// and however the disk keeps up: the parts and modes switched, tabs picked
/// and closed, a source game opened and come back from, games downloaded and
/// reviewed, accounts and time controls changed. And however it went, going
/// back to the puzzles with a sitting under way has a puzzle up.
void main() {
  testWidgets('a sitting survives whatever is done beside it', (tester) async {
    await checkProperty(
      'a sitting survives whatever is done beside it',
      _cases,
      (steps) => _Run(tester, steps).run(),
      runs: 6,
      // A review started on a solved puzzle wrote its marks into the set.
      regressions: const [
        [(_Do.sit, 836), (_Do.sit, 168), (_Do.games, 671)],
        // The Game tab beside a puzzle whose game goes on with its answer.
        [(_Do.sit, 0), (_Do.card, 0)],
      ],
    );
  }, timeout: const Timeout(Duration(minutes: 30)));
}

enum _Do {
  turn(9),
  mode(4),
  sit(24),
  move(24),
  games(6),
  tab(5),
  close(2),
  card(9),
  key(8),
  board(3),
  slow(3),
  time(8);

  const _Do(this.weight);
  final int weight;
}

typedef _Step = (_Do what, int n);

final _whats = frequency([
  for (final what in _Do.values) (what.weight, Generator((_) => what)),
]);

final Generator<List<_Step>> _cases = Generator(
  (r) => [
    // Most sittings have begun.
    if (r.chance(80)) (_Do.sit, SitAct.play.index),
    for (var i = r.between(4, 30); i > 0; i--)
      (_whats.sample(r), r.nextInt(1 << 12)),
  ],
  shrinker: (steps) sync* {
    for (var size = steps.length ~/ 2; size > 0; size ~/= 2) {
      for (var at = 0; at + size <= steps.length; at += size) {
        yield [...steps.take(at), ...steps.skip(at + size)];
      }
    }
  },
);

const _modes = [
  Mode.repertoires,
  Mode.pgnViewer,
  Mode.databases,
  Mode.players,
  Mode.myGames,
];
const _keys = [
  LogicalKeyboardKey.space,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
  LogicalKeyboardKey.home,
  LogicalKeyboardKey.end,
  LogicalKeyboardKey.escape,
];

final class _Run {
  _Run(this.tester, this.steps);

  final WidgetTester tester;
  final List<_Step> steps;
  late final WindowFixture w = WindowFixture(
    gameSites: [
      ScriptedSite(GameSite.lichess, [
        const GamesFetched([scholarsMate]),
      ]),
    ],
    launchEngine: ({required cores, required memoryMb}) async =>
        Started(AnsweringEngine()),
  );
  late final laws = PuzzleLaws(
    () => openedText(w.store.documents[tacticsRef]),
    text: _set,
  );
  static final _set = '$twoPuzzles$customPuzzle';

  Future<void> run() async {
    saveTwoGames(w);
    try {
      await w.pumpShell(tester, openFolders: false);
      await w.tactics.load();
      w.requests.switchTo(Mode.myGames);
      await tester.pump();
      for (final (index, (what, n)) in steps.indexed) {
        await _step(what, n);
        await tester.pump();
        _holds('step $index, $what $n${_named(what, n)}');
      }
      await _settles();
    } finally {
      _release();
      await tester.pumpWidget(const SizedBox());
      w.dispose();
      await tester.pump(const Duration(minutes: 1));
    }
  }

  String _named(_Do what, int n) => switch (what) {
    _Do.sit => ' ${SitAct.values[n % SitAct.values.length].name}',
    _Do.games => ' ${GamesAct.values[n % GamesAct.values.length].name}',
    _Do.mode => ' ${_modes[n % _modes.length].name}',
    _Do.turn => ' ${MyGamesPart.values[n % 3].name}',
    _Do.key => ' ${_keys[n % _keys.length].keyLabel}',
    _ => '',
  };

  Future<void> _step(_Do what, int n) async {
    final requests = w.requests;
    final documents = requests.documents;
    switch (what) {
      case _Do.turn:
        requests.myGames.turnTo(MyGamesPart.values[n % 3]);
      case _Do.mode:
        requests.switchTo(_modes[n % _modes.length]);
      case _Do.sit:
        unawaited(sit(w.parts, SitAct.values[n % SitAct.values.length], n));
      case _Do.move:
        final act = n % 3 == 0 ? SitAct.wrong : SitAct.right;
        unawaited(sit(w.parts, act, n));
      case _Do.games:
        unawaited(
          withGames(w.parts, GamesAct.values[n % GamesAct.values.length]),
        );
      case _Do.tab:
        final open = documents.tabs.open;
        unawaited(documents.select(open[n % open.length]));
      case _Do.close:
        final open = documents.tabs.open;
        unawaited(documents.close(open[n % open.length]));
      case _Do.card:
        final view = find.byType(WorkspaceView).evaluate().firstOrNull;
        final tabs = (view?.widget as WorkspaceView?)?.tabs;
        if (tabs == null) return;
        tabs.show(
          tabs.tabs[n % tabs.tabs.length].id == WorkspaceTab.analysis
              ? WorkspaceTab.moves
              : tabs.tabs[n % tabs.tabs.length].id,
        );
      case _Do.key:
        await tester.sendKeyEvent(_keys[n % _keys.length]);
      case _Do.board:
        // What the board, the strip and the editor would write.
        final session = w.session;
        if (requests.mode != Mode.myGames) return;
        session.setGlyph(session.cursor.value, 1 + n % 4);
        w.trainer.play(const ['a2a4', 'a7a5', 'h2h4', 'h7h5'][n % 4]);
      case _Do.slow:
        w.store.hold = !w.store.hold;
        if (!w.store.hold) w.store.releaseAll();
      case _Do.time:
        await tester.pump(Duration(milliseconds: const [16, 700, 3200][n % 3]));
    }
  }

  void _release() {
    w.store
      ..hold = false
      ..releaseAll();
  }

  /// Everything has landed: back on the puzzles the sitting goes on, and
  /// what it came to is in the file.
  Future<void> _settles() async {
    _release();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    _holds('letting it settle');
    final run = w.trainer.run;
    w.requests.switchTo(Mode.repertoires);
    await tester.pumpAndSettle();
    _holds('leaving');
    w.requests
      ..switchTo(Mode.myGames)
      ..myGames.turnTo(MyGamesPart.puzzles);
    await tester.pumpAndSettle();
    _holds('coming back');
    if (run != null && w.trainer.recap == null) {
      expect(w.trainer.up, isNotNull, reason: 'the sitting goes on');
      expect(w.trainer.run!.queue, same(run.queue));
    }
    await w.saver.flush();
    _holds('saving');
  }

  void _holds(String after) {
    expect(tester.takeException(), isNull, reason: 'after $after');
    expect(laws.problem(w.parts), isNull, reason: 'after $after');
  }
}
