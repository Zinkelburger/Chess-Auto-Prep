import 'dart:async';

import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle.dart';
import 'package:chess_auto_prep/chess/tactics/puzzle_queue.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/my_games/my_games_panel.dart';
import 'package:chess_auto_prep/features/my_games/my_games_part.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_filters.dart';
import 'package:chess_auto_prep/features/my_games/puzzle_list.dart';
import 'package:chess_auto_prep/net/recent_games.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/column_top.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/ui/row_actions.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_fonts.dart';
import '../../support/my_games_fixture.dart';
import '../../support/scripted_store.dart';
import '../../support/status_host.dart';
import '../../support/tactics_fixture.dart';
import '../../support/window_fixture.dart';

/// The My games column on its puzzles over the app's own set, trainer and review, with the
/// set the window fixture holds: two blunders, a mistake, an inaccuracy
/// the default filter leaves out and a custom puzzle.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  final played = <Puzzle?>[];

  Future<void> pumpPanel(
    WidgetTester tester, {
    MyGamesPart part = MyGamesPart.puzzles,
    double width = 500,
    double scale = 1,
  }) async {
    played.clear();
    tester.view.physicalSize = Size(width, 1400);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatusHost(
            child: MyGamesPanel(
              games: w.myGames,
              set: w.tactics,
              trainer: w.trainer,
              shown: part,
              onPart: (_) {},
              onPlay: () => played.add(null),
              tools: [rowAction('Edit opening books', () {})],
              child: PuzzleList(
                set: w.tactics,
                trainer: w.trainer,
                myGames: w.myGames,
                sources: w.parts.training.sources,
                onPlay: played.add,
                onOpenGame: (_) {},
                onAddToStudy: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> setFilter(PuzzleFilter filter) =>
      w.settings.update(w.settings.value.copyWith(puzzles: filter));

  Finder playButton() => find.byType(ColumnAction);

  /// The words on the button, and what they stand for on hover.
  (String, String) playLabel(WidgetTester tester) => (
    tester
        .widget<Text>(
          find
              .descendant(of: playButton().first, matching: find.byType(Text))
              .last,
        )
        .data!,
    tester
        .widget<Tooltip>(
          find
              .descendant(of: playButton(), matching: find.byType(Tooltip))
              .first,
        )
        .message!,
  );

  testWidgets('the puzzles are read on opening; Play plays the list, and '
      'reads Show puzzle while one is up and Resume while one is put '
      'down', (tester) async {
    await pumpPanel(tester);
    expect(find.text('Reading puzzles…'), findsOneWidget);
    expect(playButton(), findsNothing);
    await tester.pump();
    expect(playLabel(tester), ('Play 4', 'Play 4 puzzles'));
    await tester.tap(playButton().first);
    expect(played, [null]);

    await w.trainer.start();
    await tester.pump();
    expect(playLabel(tester), ('Show', 'Show puzzle'));
    w.trainer.putDown();
    await tester.pump();
    expect(playLabel(tester), ('Resume', 'Resume puzzles'));

    // A search that finds nothing leaves a sitting to resume.
    await tester.enterText(find.byType(TextField), 'no such opponent');
    await tester.pump();
    expect(find.text('Nothing matches "no such opponent".'), findsOneWidget);
    expect(playLabel(tester), ('Resume', 'Resume puzzles'));
    w.trainer
      ..end()
      ..closeRecap();
    await tester.pump();
    expect(playButton(), findsNothing, reason: 'none to play');
  });

  testWidgets('one line over the switch, which nothing in it moves or is cut '
      'by in the narrowest column with large text', (tester) async {
    await tester.runAsync(loadAppFonts);
    w.accounts.accounts[GameSite.lichess] = const Account('Me');
    await w.myGames.load();
    Future<void> at(double width, double scale) =>
        pumpPanel(tester, width: width, scale: scale);
    for (final scale in [1.0, 1.5]) {
      for (final width in [paneMinWidth, listColumnWidth]) {
        await at(width, scale);
        await tester.pump();
        final reason = '$width at $scale';
        final tabs = tester.getTopLeft(find.text('Openings'));
        expect(find.text('Play 4'), findsOneWidget, reason: reason);
        await w.trainer.start();
        w.trainer.putDown();
        await tester.pump();
        final words = tester.renderObject<RenderParagraph>(find.text('Resume'));
        expect(words.didExceedMaxLines, isFalse, reason: reason);
        expect(tester.getTopLeft(find.text('Openings')), tabs, reason: reason);
        w.trainer
          ..end()
          ..closeRecap();
        await tester.pump();
        expect(tester.takeException(), isNull, reason: reason);
      }
    }
  });

  testWidgets('its menu has whose games these are, a PGN and the opening '
      'book, on every part', (tester) async {
    w.accounts.accounts[GameSite.lichess] = const Account('Me');
    await w.myGames.load();
    for (final part in MyGamesPart.values) {
      await pumpPanel(tester, part: part);
      await tester.pump();
      expect(playButton(), findsOneWidget, reason: part.label);
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      expect(find.text('My accounts…'), findsOneWidget);
      expect(find.text('Edit opening books'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('puzzles that could not be read are said so once on each part, '
      'to be tried again', (tester) async {
    final whole = w.store.documents[tacticsRef]!;
    w.accounts.accounts[GameSite.lichess] = const Account('Me');
    await w.myGames.load();
    w.store.documents[tacticsRef] = const Unreadable('no access');
    await pumpPanel(tester);
    await tester.pump();
    expect(find.textContaining('Could not read the puzzles'), findsOneWidget);
    await pumpPanel(tester, part: MyGamesPart.games);
    await tester.pump();
    expect(playButton(), findsNothing);
    w.store.documents[tacticsRef] = whole;
    await tester.tap(find.text('Try again').first);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Could not read the puzzles'), findsNothing);
    expect(playButton(), findsOneWidget);
  });

  testWidgets('a puzzle clicked in the list is played from, and the one up '
      'is marked with how it went', (tester) async {
    await pumpPanel(tester);
    await tester.pump();
    final mistake = w.tactics.queue.firstWhere(
      (puzzle) => puzzle.kind == MistakeKind.mistake,
    );
    expect(
      find.text('${mistake.date} · vs ${mistake.opponent}'),
      findsOneWidget,
    );
    await tester.tap(find.text(mistake.label));
    expect(played, [mistake]);

    ListRow row(Puzzle puzzle) => tester.widget<ListRow>(
      find.ancestor(
        of: find.text(puzzle.label),
        matching: find.byType(ListRow),
      ),
    );
    expect(row(mistake).selected, isFalse);
    await w.trainer.start(first: mistake);
    w.trainer.play('a7a6');
    await tester.pump();
    expect(row(mistake).selected, isTrue, reason: 'the puzzle on the board');
    final other = w.tactics.queue.firstWhere((p) => p.index != mistake.index);
    expect(row(other).selected, isFalse);
    final failed = tester.widget<Text>(find.text('failed'));
    final context = tester.element(find.byType(PuzzleList));
    expect(failed.style?.color, Theme.of(context).colorScheme.error);
  });

  testWidgets('the count says what the queue holds, worst first, and the '
      'filters open beside it', (tester) async {
    await pumpPanel(tester);
    await tester.pump();
    expect(
      find.byTooltip('4 of 5 · 2 blunders, 1 mistake, 1 custom'),
      findsOneWidget,
    );
    expect(find.byType(PuzzleFilters), findsNothing);
    await tester.tap(find.byTooltip('Filters'));
    await tester.pump();
    expect(find.byType(PuzzleFilters), findsOneWidget);
    await tester.tap(find.text('Inaccuracies ?!'));
    await tester.pump();
    expect(
      find.byTooltip('5 of 5 · 2 blunders, 1 mistake, 1 inaccuracy, 1 custom'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Filters'));
    await tester.pump();
    expect(find.byType(PuzzleFilters), findsNothing);
  });

  testWidgets('filters that let nothing through say so, and a day window '
      'offers the older puzzles back', (tester) async {
    await pumpPanel(tester);
    await tester.pump();
    await setFilter(const PuzzleFilter(kinds: {}));
    await tester.pump();
    expect(find.text('0 of 5'), findsOneWidget);
    expect(
      find.text(
        'Your filters rule out every puzzle you have. Open Filters to '
        'loosen them.',
      ),
      findsOneWidget,
    );

    await setFilter(
      const PuzzleFilter(
        days: 1,
        kinds: {MistakeKind.blunder, MistakeKind.mistake},
      ),
    );
    await tester.pump();
    expect(find.text('No puzzles from the last day.'), findsOneWidget);
    await tester.tap(find.text('Include older puzzles'));
    await tester.pump();
    expect(w.settings.value.puzzles.days, isNull);
    expect(find.textContaining('3 of 5'), findsOneWidget);
  });

  testWidgets('a puzzle tried before shows how often it was solved', (
    tester,
  ) async {
    final tried = tacticsSet.replaceFirst(
      '[FlawTags "opening hasty"]',
      '[FlawTags "opening hasty"]\n[ReviewCount "3"]\n[SuccessCount "2"]',
    );
    w.store.documents[tacticsRef] = Opened(tried, scriptedRevision(tried));
    await pumpPanel(tester);
    await tester.pump();
    expect(find.text('2/3'), findsOneWidget);
    expect(find.byTooltip('Solved 2 of 3 tries'), findsOneWidget);
    expect(find.text('0/0'), findsNothing, reason: 'new puzzles say nothing');
  });

  testWidgets('new puzzles come first, then the failed, then the solved; '
      'Play leaves out the solved', (tester) async {
    final tried = tacticsSet
        .replaceFirst(
          '[FlawTags "opening hasty"]',
          '[FlawTags "opening hasty"]\n[ReviewCount "3"]\n[SuccessCount "2"]',
        )
        .replaceFirst(
          '[UserMove "f6"]',
          '[UserMove "f6"]\n[ReviewCount "2"]\n[SuccessCount "1"]\n'
              '[LastResult "failed"]',
        );
    w.store.documents[tacticsRef] = Opened(tried, scriptedRevision(tried));
    await pumpPanel(tester);
    await tester.pump();
    final tops = [
      for (final text in [
        'Not tried (2)',
        'Failed (1)',
        '1... f6?',
        'Solved (1)',
        '4. Qe2??',
      ])
        tester.getTopLeft(find.text(text)).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(playLabel(tester), ('Play 3', 'Play 3 puzzles'));
  });

  testWidgets('with no set yet it says how to get one, unless the block '
      'above already asks for a username', (tester) async {
    w.store.documents.remove(tacticsRef);
    await pumpPanel(tester);
    await tester.pump();
    const words = 'Get games to turn your mistakes into puzzles.';
    expect(find.text(words), findsNothing);
    expect(
      find.text(
        'Add your Lichess or Chess.com username, or a PGN of your games, '
        'to see where they left your book and to turn your mistakes into '
        'puzzles.',
      ),
      findsOneWidget,
    );
    w.accounts.accounts[GameSite.lichess] = const Account('Me');
    await w.myGames.load();
    await tester.pump();
    expect(find.text(words), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Get games'), findsOneWidget);
  });

  testWidgets('while the first games are gone through it says the puzzles are '
      'on their way, not to get games', (tester) async {
    w.dispose();
    final engine = Completer<EngineStart>();
    w = WindowFixture(
      gameSites: [
        ScriptedSite(GameSite.lichess, [
          const GamesFetched([scholarsMate]),
        ]),
      ],
      launchEngine: ({required cores, required memoryMb}) => engine.future,
    );
    w.store.documents.remove(tacticsRef);
    w.accounts.accounts[GameSite.lichess] = const Account('Me');
    await pumpPanel(tester);
    await w.myGames.load();
    unawaited(w.myGames.start());
    await tester.pump();
    await tester.pump();
    expect(w.myGames.running, isTrue);
    expect(
      find.text('Your mistakes appear here as they are found.'),
      findsOneWidget,
    );
    engine.complete(const StartFailed('no engine'));
    await tester.pumpAndSettle();
  });

  testWidgets('a set that cannot be read says why and reads it again on '
      'Try again', (tester) async {
    w.store.documents[tacticsRef] = const Unreadable('disk error');
    await pumpPanel(tester);
    await tester.pump();
    expect(find.text('Could not read the puzzles: disk error'), findsOneWidget);
    w.store.documents[tacticsRef] = Opened(
      tacticsSet,
      scriptedRevision(tacticsSet),
    );
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('4 of 5'), findsOneWidget);
  });

  testWidgets('a puzzle from no saved game copies its own game; a delete '
      'that fails says why, and Cancel deletes nothing', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpPanel(tester);
    await tester.pump();
    final first = w.tactics.queue.first;
    Future<void> menu(String entry) async {
      await tester.tap(find.byTooltip('Puzzle actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry));
      await tester.pumpAndSettle();
    }

    await menu('Copy game PGN');
    expect(copied.single, w.tactics.textOf(first));
    expect(copied.single, contains(first.fen.value));

    await menu('Delete puzzle…');
    expect(find.text('Delete this puzzle?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(w.tactics.puzzles, hasLength(5));
    expect(w.store.requestedSaves, isEmpty);

    w.store.saves.add(const Conflict(null));
    await menu('Delete puzzle…');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Could not delete the puzzle: The puzzles changed on disk. Try again.',
      ),
      findsOneWidget,
    );
    expect(w.tactics.puzzles, hasLength(5));
  });
}
