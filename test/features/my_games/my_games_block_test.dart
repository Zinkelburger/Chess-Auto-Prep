import 'dart:async';
import 'dart:io';

import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/my_games/my_games.dart';
import 'package:chess_auto_prep/features/my_games/my_games_actions.dart';
import 'package:chess_auto_prep/features/my_games/my_games_block.dart';
import 'package:chess_auto_prep/features/my_games/set_additions.dart';
import 'package:chess_auto_prep/features/my_games/tactics_set.dart';
import 'package:chess_auto_prep/net/recent_games.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/storage/my_games_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/ui/app_icons.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/menus.dart';
import '../../support/my_games_fixture.dart';
import '../../support/scripted_store.dart';
import '../../support/tactics_fixture.dart';

/// A site whose download waits until the test lets it answer.
final class _HeldSite implements RecentGames {
  _HeldSite(this.answer);

  @override
  GameSite get site => GameSite.lichess;
  final GamesFetch answer;
  Completer<void> gate = Completer<void>();

  @override
  Future<GamesFetch> recent(
    String username, {
    int? max,
    DateTime? since,
    Set<GameSpeed>? speeds,
    void Function(String)? progress,
  }) async {
    await gate.future;
    return answer;
  }
}

/// The top of the My games column over the real review, with a site the
/// test holds and an engine that never starts.
void main() {
  late ScriptedDocumentStore store;
  late DocumentSaver saver;
  late DocumentSession session;
  late SettingsStore settings;
  late TacticsSet set;
  late MemoryAccounts accounts;
  late _HeldSite site;
  late MyGames games;
  late Directory folder;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('v2-my-games-block-');
    store = ScriptedDocumentStore()
      ..documents[tacticsRef] = Opened(
        tacticsSet,
        scriptedRevision(tacticsSet),
      );
    saver = DocumentSaver(store, delay: Duration.zero);
    session = DocumentSession(store, saver);
    settings = SettingsStore();
    set = TacticsSet(
      documents: store,
      session: session,
      settings: settings,
      ref: tacticsRef,
    );
    accounts = MemoryAccounts();
    site = _HeldSite(const GamesFetched([scholarsMate]));
    games = MyGames(
      accounts: accounts,
      sites: [site],
      cache: GamesCache(store, folder: folder.path),
      set: SetAdditions(
        documents: store,
        session: session,
        saver: saver,
        set: set,
      ),
      engine: () async => const StartFailed('no Stockfish'),
      settings: settings,
    );
  });

  tearDown(() {
    if (!site.gate.isCompleted) site.gate.complete();
    games.dispose();
    set.dispose();
    session.dispose();
    saver.dispose();
    settings.dispose();
    folder.deleteSync(recursive: true);
  });

  /// Lets the review's file work happen, a little at a time, until [done].
  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 4000 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    await tester.pump();
    expect(done(), isTrue);
  }

  Future<void> pumpBlock(WidgetTester tester, {bool primary = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: UnderMenu(
            actions: (context) => myGamesActions(
              games,
              onAccounts: () => unawaited(editAccounts(context, games)),
              onAddPgn: () {},
            ),
            child: Column(
              children: [
                MyGamesBlock(games: games, primary: primary),
                ListenableBuilder(
                  listenable: games,
                  builder: (_, _) => TimeControls(games: games),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> withAccount(WidgetTester tester) async {
    accounts.accounts[GameSite.lichess] = const Account('Me');
    await games.accounts.load();
    await tester.pump();
  }

  ButtonStyleButton button(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(
        find
            .ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            )
            .first,
      );

  /// Opens the File menu's rows and gives its accounts entry.
  Future<Finder> accountsEntry(WidgetTester tester) async {
    await openMenuOver(tester);
    return find.widgetWithText(MenuItemButton, 'My accounts');
  }

  /// The button that gets the games, by what it says it does now.
  Finder transport(String label) => find.byTooltip(RegExp('^$label\n'));

  bool chipOn(WidgetTester tester, String label) =>
      tester
          .widget<FilterChip>(find.widgetWithText(FilterChip, label))
          .onSelected !=
      null;

  testWidgets('with no username it asks for one and says what for, '
      'filled only where it is the thing to do', (tester) async {
    await pumpBlock(tester);
    expect(
      find.text(
        'Add your Lichess or Chess.com username, or a PGN of your games, '
        'to see where they left your book and to turn your mistakes into '
        'puzzles.',
      ),
      findsOneWidget,
    );
    expect(button(tester, 'Add accounts'), isA<FilledButton>());
    await pumpBlock(tester, primary: false);
    expect(button(tester, 'Add accounts'), isA<OutlinedButton>());
  });

  testWidgets('the accounts dialog keeps the names typed, trimmed, and '
      'Enter saves them', (tester) async {
    await withAccount(tester);
    await pumpBlock(tester);
    await tester.tap(await accountsEntry(tester));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Me'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Chess.com username'),
      '  Other  ',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(accounts.accounts[GameSite.chesscom]?.username, 'Other');
    expect(accounts.accounts[GameSite.lichess]?.username, 'Me');

    await tester.tap(await accountsEntry(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(accounts.accounts, hasLength(2), reason: 'backing out keeps them');
  });

  testWidgets('a pasted profile address is kept as the username in it', (
    tester,
  ) async {
    await withAccount(tester);
    await pumpBlock(tester);
    await tester.tap(await accountsEntry(tester));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Chess.com username'),
      'https://www.chess.com/member/Other',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(accounts.accounts[GameSite.chesscom]?.username, 'Other');
  });

  testWidgets('a time control can be turned off, but never the last one', (
    tester,
  ) async {
    await withAccount(tester);
    await pumpBlock(tester);
    await tester.tap(find.text('Bullet'));
    await tester.pump();
    expect(games.speeds, isNot(contains(GameSpeed.bullet)));
    await tester.tap(find.text('Bullet'));
    await tester.pump();
    expect(games.speeds, contains(GameSpeed.bullet));
    games.setSpeeds({GameSpeed.blitz});
    await tester.pump();
    expect(chipOn(tester, 'Blitz'), isFalse, reason: 'the only one on');
    expect(chipOn(tester, 'Rapid'), isTrue);
  });

  testWidgets('Get games runs the review: Pause while it runs, nothing to '
      'change meanwhile, and Resume after', (tester) async {
    await withAccount(tester);
    await pumpBlock(tester);
    expect(
      find.byTooltip(RegExp('^Get games\nGet the games you played since')),
      findsOne,
    );
    await tester.tap(transport('Get games'));
    await settle(tester, () => games.running);
    expect(find.text('Getting your games…'), findsOneWidget);
    expect(chipOn(tester, 'Blitz'), isFalse);
    expect(
      tester.widget<MenuItemButton>(await accountsEntry(tester)).onPressed,
      isNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.byTooltip(
        'Pause\nStop after the game being looked at; press again to carry on',
      ),
      findsOne,
    );

    await tester.tap(transport('Pause'));
    await tester.pump();
    expect(find.text('Pausing…'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byIcon(AppIcons.pause),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );

    site.gate.complete();
    await settle(tester, () => games.status is MyGamesPaused);
    expect(find.text('Paused — 1 game left'), findsOneWidget);
    expect(
      find.byTooltip('Resume\nCarry on with the 1 game still to look at'),
      findsOne,
    );
    expect(
      tester.widget<MenuItemButton>(await accountsEntry(tester)).onPressed,
      isNotNull,
    );
  });

  testWidgets('a failed review says so in the error colour', (tester) async {
    await withAccount(tester);
    await pumpBlock(tester);
    site.gate.complete();
    await tester.tap(transport('Get games'));
    await settle(tester, () => games.status is MyGamesFailed);
    await tester.pump();
    final line = tester.widget<Text>(find.textContaining('Analysis failed'));
    final context = tester.element(find.byType(MyGamesBlock));
    expect(line.style?.color, Theme.of(context).colorScheme.error);
  });

  testWidgets('the menu\'s My games entries follow the button: Pause while '
      'it runs, Resume after, and no accounts dialog meanwhile', (
    tester,
  ) async {
    var asked = 0;
    List<String> labels() => [
      for (final action in myGamesActions(
        games,
        onAccounts: () => asked++,
        onAddPgn: () {},
      ))
        action.label,
    ];
    AppAction named(String label) => myGamesActions(
      games,
      onAccounts: () => asked++,
      onAddPgn: () {},
    ).firstWhere((action) => action.label == label);

    await withAccount(tester);
    await pumpBlock(tester);
    expect(labels(), ['Get games', 'Add PGN', 'My accounts']);
    named('Get games').run!();
    await settle(tester, () => games.running);
    expect(labels(), ['Pause', 'Add PGN', 'My accounts']);
    expect(named('My accounts').run, isNull);
    named('Pause').run!();
    site.gate.complete();
    await settle(tester, () => games.status is MyGamesPaused);
    expect(games.queued, 1);
    expect(labels(), ['Resume', 'Add PGN', 'My accounts']);
    named('My accounts').run!();
    expect(asked, 1);
  });

  testWidgets('a username changed after a pause lets the queued games go', (
    tester,
  ) async {
    await withAccount(tester);
    await pumpBlock(tester);
    await tester.tap(transport('Get games'));
    await settle(tester, () => games.running);
    await tester.tap(transport('Pause'));
    site.gate.complete();
    await settle(tester, () => games.status is MyGamesPaused);
    expect(games.queued, 1);
    await games.saveUsernames(lichess: 'Someone else');
    await tester.pump();
    expect(games.queued, 0, reason: 'they may be the other account\'s');
    expect(games.status, isA<MyGamesIdle>());
    expect(transport('Get games'), findsOneWidget);
  });
}
