// Opening the app on the files version 2.0.8 left, when the user's games and
// their puzzles were two modes. The files in
// test/fixtures/two_game_modes_2.0.8 are as that version writes them: two
// downloaded games, the two puzzles made of one of them, one of those tried
// and rated, puzzle filters and time controls of the user's choosing, and the
// board and tabs of each mode as it was left. It was closed once in each.
import 'dart:convert';
import 'dart:io';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle.dart';
import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/features/my_games/games_list.dart';
import 'package:chess_auto_prep/features/my_games/my_games_part.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_list.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/workspace/action_layout.dart';
import 'package:chess_auto_prep/workspace/board/board_and_card.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../storage/store_fixture.dart';
import '../support/my_games_fixture.dart';
import '../support/native_window_fixture.dart';
import '../support/scripted_policy.dart';
import '../support/window_fixture.dart';

final _written = Directory(p.join('test', 'fixtures', 'two_game_modes_2.0.8'));
final _set = p.join('Documents', 'tactics_sets', 'Default.pgn');
final _library = p.join('Documents', 'games_library', 'lichess_me.pgn');

void main() {
  late StoreFixture disk;
  late NativeWindowFixture w;

  /// Does [body] on the real disk, the window going on meanwhile.
  Future<void> real(
    WidgetTester tester, [
    Future<void> Function()? body,
  ]) async {
    var done = body == null;
    if (body != null) {
      await tester.runAsync(() async {
        body().whenComplete(() => done = true).ignore();
      });
    }
    for (var i = 0; i < 12 || !done; i++) {
      expect(i, lessThan(400), reason: 'the disk answers');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  String text(String relative) =>
      File(p.join(disk.root.path, relative)).readAsStringSync();

  /// What 2.0.8 wrote, for this test's folder.
  String was(String relative) => File(
    p.join(_written.path, relative),
  ).readAsStringSync().replaceAll('{root}', disk.root.path);

  /// The window opened on those files, 2.0.8 last left in [mode].
  Future<void> open(WidgetTester tester, String mode) async {
    await tester.runAsync(() async {
      disk = await StoreFixture.create();
      for (final relative in [_set, _library]) {
        final to = File(p.join(disk.root.path, relative));
        to.parent.createSync(recursive: true);
        to.writeAsStringSync(was(relative));
      }
      File(
        p.join(disk.support.path, 'settings.json'),
      ).writeAsStringSync(was(p.join('Support', 'settings_$mode.json')));
      w = NativeWindowFixture(disk, policy: const NoOpinion());
      (w.env.accounts as MemoryAccounts).accounts[GameSite.lichess] =
          const Account('Me');
    });
    await tester.binding.setSurfaceSize(const Size(1400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      w.dispose();
      await tester.pump(const Duration(minutes: 1));
      await tester.runAsync(disk.dispose);
    });
    await tester.pumpWidget(w.window());
    await real(tester, () async {
      await w.ready();
      await w.parts.resumed;
    });
  }

  ActionLayout layout(WidgetTester tester) =>
      tester.widget<BoardAndCard>(find.byType(BoardAndCard)).layout!;

  testWidgets('left in Tactics, it opens in My games on the puzzles, at the '
      'puzzle that was up with its answer hidden', (tester) async {
    await open(tester, 'tactics');
    final requests = w.parts.requests;
    expect(requests.mode, Mode.myGames);
    expect(requests.myGames.part, MyGamesPart.puzzles);
    expect(find.byType(PuzzleList), findsOneWidget);
    expect(find.byTooltip('Play 1 puzzle'), findsOneWidget);
    expect(w.parts.session.source?.path, p.join(disk.root.path, _set));
    expect(w.parts.session.game, 1);
    expect(w.parts.session.shownTo, isNotNull);
    expect(find.textContaining('Rg8'), findsNothing);
    // The board as wide and the tabs as they were: the puzzle and its game,
    // which had a tab apart from the answer's moves.
    expect(layout(tester).boardFraction, closeTo(0.55, 0.001));
    expect(layout(tester).openIn(0), [WorkspaceTab.puzzle, WorkspaceTab.moves]);
    expect(layout(tester).tabs.selected, WorkspaceTab.moves);
    expect(tester.takeException(), isNull);
  });

  testWidgets('left in My games, it opens on the games with the game that was '
      'up, and the puzzles are a switch away', (tester) async {
    await open(tester, 'myGames');
    final requests = w.parts.requests;
    expect(requests.mode, Mode.myGames);
    expect(requests.myGames.part, MyGamesPart.games);
    expect(find.byType(GamesList), findsOneWidget);
    expect(w.parts.session.source?.path, p.join(disk.root.path, _library));
    expect(w.parts.session.game, 1);
    expect(layout(tester).boardFraction, closeTo(0.35, 0.001));
    expect(layout(tester).openIn(0), [WorkspaceTab.moves, WorkspaceTab.book]);
    expect(layout(tester).tabs.selected, WorkspaceTab.book);
    await tester.tap(underTabs('Puzzles'));
    await real(tester);
    expect(find.byType(PuzzleList), findsOneWidget);
    expect(layout(tester).tabs.selected, WorkspaceTab.puzzle);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the filters, time controls and other choices are kept, and '
      'so is every byte of the puzzles and games until one is tried', (
    tester,
  ) async {
    await open(tester, 'tactics');
    final settings = w.parts.settings.value;
    expect(settings.puzzles.kinds, {MistakeKind.blunder, MistakeKind.mistake});
    expect(settings.autoAdvance, isFalse);
    expect(settings.myGameSpeeds, {GameSpeed.blitz, GameSpeed.rapid});
    final tried = w.parts.training.tactics.at(0)!;
    expect((tried.stats.reviews, tried.stats.successes), (2, 1));
    expect(tried.stats.stars, 4);
    // Every part, a game and a puzzle looked at.
    for (final part in ['Games', 'Openings', 'Puzzles']) {
      await tester.tap(underTabs(part));
      await real(tester);
    }
    // The one tried before was found once, so the other is what is left.
    await tester.tap(find.byTooltip('Play 1 puzzle'));
    await real(tester);
    expect(w.parts.training.puzzles.up, isNotNull);
    await tester.tap(find.text('Games'));
    await real(tester);
    expect(text(_set), was(_set));
    expect(text(_library), was(_library));

    // One tried: only its own headers change, in the shape 2.0.8 reads.
    await tester.tap(underTabs('Puzzles'));
    await real(tester);
    final puzzles = w.parts.training.puzzles;
    expect(puzzles.up!.puzzle.index, 1, reason: 'the one never tried');
    puzzles.play('h8g8');
    await real(tester, w.parts.workspace.saver.flush);
    List<String> games(String text) => text.split(RegExp(r'\n(?=\[Event )'));
    final before = games(was(_set));
    final after = games(text(_set));
    expect(after, hasLength(before.length));
    expect(after.first, before.first);
    expect(after.last, isNot(before.last));
    final untouched = before.last.split('\n');
    final added = after.last.split('\n')..removeWhere(untouched.contains);
    expect(
      [for (final line in added) line.split(' ').first],
      [
        '[ReviewCount',
        '[SuccessCount',
        '[LastReviewed',
        '[TimeToSolve',
        '[LastResult',
      ],
    );
    expect(after.last.split('\n')..removeWhere(added.contains), untouched);
  });

  testWidgets('the place kept is one 2.0.8 can read', (tester) async {
    await open(tester, 'tactics');
    Future<Map<String, Object?>> kept() async {
      await tester.pump(const Duration(seconds: 1));
      await real(tester, w.parts.env.pendingWrites.settle);
      return jsonDecode(text(p.join('Support', 'settings.json')))
          as Map<String, Object?>;
    }

    await tester.tap(find.text('Games'));
    await real(tester);
    expect((await kept())['lastPlace'], containsPair('mode', 'myGames'));
    await tester.tap(underTabs('Puzzles'));
    await real(tester);
    final settings = await kept();
    expect(settings['lastPlace'], containsPair('mode', 'tactics'));
    final before =
        jsonDecode(was(p.join('Support', 'settings_tactics.json')))
            as Map<String, Object?>;
    expect(settings['puzzles'], before['puzzles']);
    expect(settings['myGameSpeeds'], before['myGameSpeeds']);
    expect(
      (settings['workspaceLayouts']! as Map).keys,
      containsAll((before['workspaceLayouts']! as Map).keys),
    );
  });

  test('a mode of its own no more, its name still leads to the puzzles', () {
    final kept = Mode.kept('tactics')!;
    expect((kept.mode, kept.puzzles), (Mode.myGames, true));
    expect(Mode.kept('myGames')!.puzzles, isFalse);
    expect(Mode.values, hasLength(8));
  });
}
