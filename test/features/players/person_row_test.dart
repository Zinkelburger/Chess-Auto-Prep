// One person in the list of Players: who they are and where their games come
// from, the count of their saved games, and what the row and its menu offer
// for the prep and the downloads they have. (Deleting downloads, removing a
// person and the prepared tick are driven in shell_players_test.dart.)
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/person_row.dart';
import 'package:chess_auto_prep/features/players/saved_games.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/menu_entry.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/players_fixture.dart';
import '../../support/scripted_store.dart';
import '../../support/window_fixture.dart';

const _oneGame =
    '[Event "Club"]\n[White "Alex"]\n[Black "Bob"]\n[Result "1-0"]\n\n'
    '1. e4 e5 1-0\n';

GamesSummary _summary({int downloaded = 0, int linked = 0, DateTime? at}) => (
  downloaded: downloaded,
  linked: linked,
  fetched: at,
  kept: const [],
  keptGames: 0,
  keptKnown: true,
);

void main() {
  late WindowFixture w;
  var opened = 0;
  setUp(() {
    opened = 0;
    w = WindowFixture();
  });
  tearDown(() => w.dispose());

  Future<Player> saved(WidgetTester tester, Player player) async {
    await tester.runAsync(() => w.parts.players.directory.save(player));
    return w.parts.players.directory.players.single;
  }

  Future<void> show(
    WidgetTester tester,
    Player player, {
    double width = 1200,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: PersonRow(
            player: player,
            group: null,
            person: personActions(w),
            onOpen: () => opened++,
          ),
        ),
      ),
    );
  }

  /// The entries of the row's `⋯` menu, which is opened and shut again.
  Future<Map<String, VoidCallback?>> menu(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Player actions'));
    await tester.pumpAndSettle();
    final entries = {
      for (final entry in tester.widgetList<MenuEntry>(find.byType(MenuEntry)))
        entry.label: entry.run,
    };
    await tester.tap(find.byTooltip('Player actions'));
    await tester.pumpAndSettle();
    return entries;
  }

  /// What is said on hover, of whichever cells say anything.
  Iterable<String?> hovers(WidgetTester tester) =>
      tester.widgetList<Tooltip>(find.byType(Tooltip)).map((t) => t.message);

  testWidgets('says the name, the rating and every username once, with the '
      'sites and the IDs on hover', (tester) async {
    await show(
      tester,
      Player.create('Alex Kim').edited({
        'rating': 1850,
        'lichess': 'akim, alex2',
        'chesscom': 'AKim',
        'uscf_id': '12345678',
        'fide_id': 2016192,
        'notes': 'Plays the French',
      }),
    );
    expect(find.text('Alex Kim'), findsOneWidget);
    expect(find.text('1850'), findsOneWidget);
    expect(find.text('AKim, alex2'), findsOneWidget);
    expect(find.textContaining('12345678'), findsNothing);
    expect(find.text('Plays the French'), findsNothing);
    expect(
      hovers(tester),
      containsAll([
        'US Chess 12345678 · FIDE 2016192',
        'Lichess akim, alex2\nChess.com AKim',
      ]),
    );
  });

  testWidgets('a click beside the words opens the person', (tester) async {
    await show(tester, Player.create('Alex Kim'));
    await tester.tapAt(tester.getCenter(find.byType(PersonRow)));
    expect(opened, 1);
  });

  testWidgets('says in a word that research suggests accounts', (tester) async {
    const lookup = {
      'candidates': [
        {'site': 'lichess', 'username': 'alexk'},
      ],
    };
    await show(tester, Player.create('Alex Kim').edited({'lookup': lookup}));
    expect(find.text('1 suggested'), findsOneWidget);
    expect(hovers(tester), contains('1 suggested account'));
    await show(
      tester,
      Player.create('Bea').edited({'lichess': 'bea', 'lookup': lookup}),
    );
    expect(find.text('bea · 1 suggested'), findsOneWidget);
  });

  testWidgets('at twice the text size the accounts go under the name', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(
      tester,
      Player.create('Alex Kim').edited({'lichess': 'akim'}),
      width: 1000,
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text('akim')).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('Alex Kim')).dy),
    );
  });

  testWidgets('a person with nothing known is a name and empty cells', (
    tester,
  ) async {
    final bea = await saved(tester, Player.create('Bea'));
    await tester.runAsync(w.parts.players.saved.refresh);
    await show(tester, bea);
    final words = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '')
        .where((text) => text.isNotEmpty);
    expect(words, ['Bea']);
  });

  testWidgets('with a prep study, opens it and offers to unlink it; without, '
      'makes one', (tester) async {
    final alex = await saved(tester, Player.create('Alex'));
    await show(tester, alex);
    final before = await menu(tester);
    expect(before.keys, contains('New prep study'));
    expect(before.keys, isNot(contains('Unlink prep study')));

    final prepared = await saved(
      tester,
      alex.edited({'prep_file': '/studies/Prep – Alex.pgn'}),
    );
    await show(tester, prepared);
    final entries = await menu(tester);
    expect(entries['Open prep study'], isNotNull);
    expect(entries['Unlink prep study'], isNotNull);
    expect(entries['Remove player'], isNotNull);
  });

  testWidgets('one downloaded game can be deleted, but not while a delete of '
      'them is going', (tester) async {
    const download = DocumentRef('/games_library/lichess_alex.pgn');
    w.store.documents[download] = Opened(_oneGame, scriptedRevision(_oneGame));
    final alex = await saved(
      tester,
      Player.create('Alex').edited({'lichess': 'alex'}),
    );
    final saved_ = w.parts.players.saved;
    await tester.runAsync(saved_.refresh);
    expect(saved_.of(alex)!.deletable, 1);
    await show(tester, alex);
    expect(find.text('1'), findsOneWidget);
    expect((await menu(tester))['Delete saved games'], isNotNull);

    saved_.deleting.add(alex.id);
    addTearDown(() => saved_.deleting.remove(alex.id));
    await show(tester, alex);
    final entries = await menu(tester);
    expect(entries.containsKey('Delete saved games'), isTrue);
    expect(entries['Delete saved games'], isNull);
  });

  testWidgets('before the games are counted, offers no delete and no count', (
    tester,
  ) async {
    await show(tester, Player.create('Zed').edited({'lichess': 'zed'}));
    expect((await menu(tester)).keys, isNot(contains('Delete saved games')));
  });

  testWidgets('with nothing downloaded, offers no delete', (tester) async {
    final alex = await saved(tester, Player.create('Alex'));
    await tester.runAsync(w.parts.players.saved.refresh);
    await show(tester, alex);
    expect((await menu(tester)).keys, isNot(contains('Delete saved games')));
  });

  test('saved games are counted together, and where they come from is said in '
      'the singular for one', () {
    expect(savedCount(null), '');
    expect(savedCount(_summary()), '');
    expect(savedCount(_summary(downloaded: 3, linked: 2)), '5');
    expect(savedFacts(null, 0), '');
    expect(savedFacts(_summary(), 1), '1 PGN file');
    expect(
      savedFacts(_summary(downloaded: 2, at: DateTime.now()), 2),
      allOf(startsWith('Downloaded '), endsWith(' · 2 PGN files')),
    );
  });
}
