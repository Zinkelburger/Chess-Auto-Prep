import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
import 'package:chess_auto_prep/features/my_games/my_games_actions.dart';
import 'package:chess_auto_prep/storage/my_accounts.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/window_fixture.dart';

/// The File and Board menus of My games over the app's own owners: what each
/// entry says and whether it can be chosen follows the usernames and what is
/// on the board.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  var accountsAsked = 0;
  List<AppAction> actions() => [
    ...myGamesActions(
      w.myGames,
      onAccounts: () => accountsAsked++,
      onAddPgn: () {},
    ),
    ...puzzleBoardActions(w.session),
  ];
  AppAction? named(String label) =>
      actions().where((action) => action.label == label).firstOrNull;
  List<String> labels(TopMenu menu) => [
    for (final action in actions())
      if (action.menu == menu) action.label,
  ];

  test('a puzzle on the board can be turned and its position copied', () async {
    await w.tactics.load();
    await w.trainer.start();
    expect(w.trainer.up, isNotNull);
    expect(labels(TopMenu.board), ['Flip board', 'Copy FEN']);

    final copied = <String>[];
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    named('Copy FEN')!.run!();
    await pumpEventQueue();
    expect(copied, [w.session.cursor.fen.value]);

    final flipped = w.session.flipped;
    named('Flip board')!.run!();
    expect(w.session.flipped, isNot(flipped));
  });

  test('with no username My games only adds accounts; with one it gets '
      'games, but not while the names are being saved', () async {
    expect(labels(TopMenu.file), ['Add PGN…', 'Add accounts…']);
    named('Add accounts…')!.run!();
    expect(accountsAsked, 1);

    final saving = w.myGames.saveUsernames(lichess: 'Me');
    expect(named('Get games')?.run, isNull, reason: 'still saving');
    await saving;
    expect(w.myGames.accounts[GameSite.lichess], isA<Account>());
    expect(labels(TopMenu.file), ['Get games', 'Add PGN…', 'My accounts…']);
    expect(named('Get games')!.run, isNotNull);
    expect(named('My accounts…')!.run, isNotNull);
  });
}
