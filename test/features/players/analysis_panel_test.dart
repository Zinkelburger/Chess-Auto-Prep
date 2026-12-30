// The column of the person open in Players: the way back to the list they
// came from and the steps through a group, who they are, where their games
// stand, then the games as positions, games and findings, with the filters
// over them, and the ways to get games for a player who has none. A row opens
// its game. (What is known of them is in person_about_test.dart; the column
// inside the window, and the findings put aside, in shell_players_test.dart.)
import 'package:chess_auto_prep/chess/players/download_range.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/chess/tactics/time_class.dart';
import 'package:chess_auto_prep/features/players/analysis_filters.dart';
import 'package:chess_auto_prep/features/players/analysis_panel.dart';
import 'package:chess_auto_prep/features/players/player_analysis.dart';
import 'package:chess_auto_prep/features/players/player_games.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/players_fixture.dart';
import '../../support/scripted_store.dart';
import '../../support/window_fixture.dart';

const _games =
    '[Event "Club"]\n[White "Alex"]\n[Black "Bob"]\n[Date "2026.09.20"]\n'
    '[ECO "C44"]\n[Result "1-0"]\n\n1. e4 e5 2. Nf3 Nc6 1-0\n\n'
    '[Event "Open"]\n[White "Alex"]\n[Black "Cy"]\n[Date "2026.09.21"]\n'
    '[Result "1/2-1/2"]\n\n1. e4 c5 1/2-1/2\n\n'
    '[Event "Club"]\n[White "Dee"]\n[Black "Alex"]\n[Date "2026.09.22"]\n'
    '[Result "0-1"]\n\n1. d4 d5 0-1\n';

void main() {
  late WindowFixture w;
  late Player alex;
  const ref = DocumentRef('/collections/alex.pgn');

  final opened = <(int, PlayerPosition?)>[];
  final steps = <Player>[], studies = <Player>[];
  PlayerDownloadRange? downloaded;
  var imports = 0, backs = 0, masterGames = 0, abouts = 0;

  setUp(() async {
    opened.clear();
    steps.clear();
    studies.clear();
    downloaded = null;
    imports = backs = masterGames = abouts = 0;
    w = WindowFixture();
    w.store.documents[ref] = Opened(_games, scriptedRevision(_games));
    alex = Player.create('Alex').edited({
      'lichess': 'alexk',
      'pgn_files': [ref.path],
    });
  });
  tearDown(() => w.dispose());

  PlayerAnalysis analysis() => w.parts.players.analysis;

  Future<void> save(WidgetTester tester, Player player) =>
      tester.runAsync(() => w.parts.players.directory.save(player));

  Future<void> choose(WidgetTester tester, Player player) async {
    await tester.runAsync(() => analysis().select(player));
    await tester.pump();
  }

  Future<void> show(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: AnalysisPanel(
            players: w.parts.players.directory,
            analysis: analysis(),
            hunt: w.parts.players.hunt,
            person: personActions(w, onStudy: studies.add),
            onOpen: (game, at) => opened.add((game, at)),
            onStep: steps.add,
            onImport: () => imports++,
            onMasterGames: (_) => masterGames++,
            onDownload: (range) => downloaded = range,
            onBack: () => backs++,
            onAbout: () => abouts++,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('who is open', () {
    testWidgets('until the directory is read, says so, and a read that '
        'failed is tried again from here', (tester) async {
      await show(tester);
      expect(find.text('Reading players…'), findsOneWidget);
      final directory = w.parts.players.directory;
      directory.error = 'Could not load players: disk';
      directory.changed();
      await tester.pump();
      expect(find.text('Reading players…'), findsNothing);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Try again'));
      await tester.pumpAndSettle();
      expect(directory.error, isNull);
      expect(directory.loaded, isTrue);
    });

    testWidgets('names the list they came from and goes back to it', (
      tester,
    ) async {
      await save(tester, alex);
      await choose(tester, alex);
      await show(tester);
      expect(find.text('All players'), findsOneWidget);
      expect(find.byTooltip('Previous player'), findsNothing);
      await tester.tap(find.byTooltip('Back to all players'));
      expect(backs, 1);
    });

    testWidgets('steps through the group in its list’s order, stopping at '
        'its ends', (tester) async {
      final bob = Player.create('bob'), cy = Player.create('Cy');
      for (final player in [cy, alex, bob]) {
        await save(tester, player);
      }
      final group = PlayerGroup.create(
        'Club Open',
      ).member(cy.id).member(bob.id).member(alex.id);
      final directory = w.parts.players.directory;
      await tester.runAsync(() => directory.saveGroup(group));
      directory.showGroup(group.id);
      // The search of the list narrows the list, not the group.
      directory.search('alex');
      await choose(tester, alex);
      await show(tester);
      expect(find.byTooltip('Back to Club Open'), findsOneWidget);
      expect(find.text('1 of 3'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous player'));
      expect(steps, isEmpty);
      await tester.tap(find.byTooltip('Next player: bob'));
      expect(steps.single.name, 'bob');

      await choose(tester, cy);
      expect(find.text('3 of 3'), findsOneWidget);
      expect(find.byTooltip('Previous player: bob'), findsOneWidget);
    });

    testWidgets('is their name and rating, with the way to edit them', (
      tester,
    ) async {
      final rated = alex.edited({'rating': 1850});
      await save(tester, rated);
      await choose(tester, rated);
      await show(tester);
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('1850'), findsOneWidget);
      await tester.tap(find.byTooltip('Edit player'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('their prep study is one click away, in the same words with '
        'a study and without', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      await show(tester);
      await tester.tap(find.text('Prep study'));
      expect(studies.single.id, alex.id);

      final prepared = alex.edited({'prep_file': '/studies/Prep – Alex.pgn'});
      await save(tester, prepared);
      await choose(tester, prepared);
      await tester.tap(find.text('Prep study'));
      expect(studies, hasLength(2));
      expect(find.textContaining('Unlink'), findsNothing);
    });

    testWidgets('a problem with the directory is said here', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      await show(tester);
      final directory = w.parts.players.directory;
      directory.error = 'Could not save. The disk is full.';
      directory.changed();
      await tester.pump();
      expect(find.text('Could not save. The disk is full.'), findsOneWidget);
    });
  });

  group('a player chosen', () {
    testWidgets('counts their games once, and a position or game row of the '
        'colour opens its game', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      await show(tester);
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('3 games'), findsOneWidget);
      expect(find.text('Starting position'), findsNothing);
      await tester.tap(find.text('1.e4 c5'));
      expect(opened.single.$1, 1);
      expect(opened.single.$2!.label, '1. e4 c5');

      await tester.tap(find.text('Black'));
      await tester.pump();
      expect(analysis().side, Side.black);
      expect(find.text('3 games'), findsOneWidget, reason: 'nothing hides');
      expect(find.byTooltip('1 game'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(SegmentedButton<PlayerList>),
          matching: find.text('Games'),
        ),
      );
      await tester.pump();
      expect(find.text('Dee'), findsOneWidget);
      expect(find.text('0-1'), findsOneWidget);
      expect(find.byTooltip('Dee\n2026.09.22 · Club'), findsOneWidget);
      opened.clear();
      await tester.tap(find.text('Dee'));
      expect(opened.single, (0, null), reason: 'the newest game is first');
    });

    testWidgets('a game row names the opponent and the opening, with when and '
        'where on hover', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      analysis().configure(list: PlayerList.games);
      await show(tester);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('1-0'), findsOneWidget);
      expect(find.text('C44'), findsOneWidget);
      expect(find.byTooltip('Bob\n2026.09.20 · Club'), findsOneWidget);
      expect(find.text('Cy'), findsOneWidget);
      expect(find.text('Alex'), findsOneWidget);
    });

    testWidgets('a search that leaves no game says so, and choosing another '
        'player empties the search box', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      analysis().configure(list: PlayerList.games);
      await show(tester);
      await tester.enterText(find.byType(TextField), 'nobody');
      await tester.pump();
      expect(find.text('0 of 2 games'), findsOneWidget);
      expect(
        find.text(
          'No games match. Try the other colour or loosen the filters.',
        ),
        findsOneWidget,
      );
      final bob = Player.create('Bob').edited({
        'pgn_files': [ref.path],
      });
      await save(tester, bob);
      await choose(tester, bob);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    });

    testWidgets('sorted by evaluation with none, says so and offers the '
        'engine', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      analysis().configure(order: PositionOrder.badEval);
      await show(tester);
      expect(
        find.text('No position has an engine evaluation yet.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Analyze with engine'));
      await tester.pump();
      expect(analysis().list, PlayerList.weaknesses);
    });

    testWidgets('positions none of the games reach say so', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      analysis().configure(minGames: 5);
      await show(tester);
      expect(
        find.text(
          'No positions match. Try the other colour or loosen the filters.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the filters narrow by dates and time controls, and are '
        'counted', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      await show(tester);
      await tester.tap(find.byTooltip('Filters'));
      await tester.pump();
      tester.widget<ChoiceField>(find.byType(ChoiceField)).onSubmitted!(
        'Last 90 days',
      );
      await tester.pump();
      expect(analysis().recentDays, 90);
      tester.widget<ChoiceField>(find.byType(ChoiceField)).onSubmitted!(
        'Last week',
      );
      expect(analysis().recentDays, 90);
      await tester.tap(find.text(TimeClass.blitz.label));
      await tester.pump();
      expect(analysis().speeds, {TimeClass.blitz});
      expect(find.byTooltip('Filters (2)'), findsOneWidget);
      await tester.tap(find.text(TimeClass.blitz.label));
      await tester.pump();
      expect(analysis().speeds, isEmpty);
      tester.widget<ChoiceField>(find.byType(ChoiceField)).onSubmitted!(
        'All dates',
      );
      await tester.pump();
      expect(analysis().recentDays, isNull);
      expect(find.byTooltip('Filters'), findsOneWidget);
    });
  });

  testWidgets('Clear filters undoes them all at once, and is off with none', (
    tester,
  ) async {
    await save(tester, alex);
    await choose(tester, alex);
    analysis().speeds = {TimeClass.blitz};
    analysis().configure(minGames: 2);
    await show(tester);
    await tester.tap(find.byTooltip('Filters (2)'));
    await tester.pump();
    final clear = find.widgetWithText(TextButton, 'Clear filters');
    await tester.tap(clear);
    await tester.pump();
    expect(AnalysisFilters.active(analysis()), 0);
    expect(tester.widget<TextButton>(clear).onPressed, isNull);
  });

  testWidgets('games that name nobody of that name ask who they are, and '
      'the answer is kept and the games read again', (tester) async {
    final kim = Player.create('Alexandra').edited({
      'pgn_files': [ref.path],
    });
    await save(tester, kim);
    await choose(tester, kim);
    await show(tester);
    expect(find.text('0 of 3 games'), findsOneWidget);
    expect(find.text('Who is Alexandra in these games?'), findsOneWidget);
    // In every game, so first.
    expect(
      tester.getTopLeft(find.text('Alex')).dy,
      lessThan(tester.getTopLeft(find.text('Bob')).dy),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Alex'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    final kept = w.parts.players.directory.withId(kim.id)!;
    expect(kept.strings('aliases'), ['Alex']);
    await choose(tester, kept);
    expect(find.text('3 games'), findsOneWidget);
    expect(find.textContaining('Who is'), findsNothing);
  });

  testWidgets('None of them unlinks the file that is not of them', (
    tester,
  ) async {
    final kim = Player.create('Alexandra').edited({
      'pgn_files': [ref.path],
    });
    await save(tester, kim);
    await choose(tester, kim);
    await show(tester);
    await tester.runAsync(() async {
      await tester.tap(find.text('None of them'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    final kept = w.parts.players.directory.withId(kim.id)!;
    expect(kept.files, isEmpty);
    expect(w.store.documents[ref], isNotNull, reason: 'the file stays');
  });

  test('each filter that narrows is counted once', () {
    final owner = w.parts.players.analysis;
    expect(AnalysisFilters.active(owner), 0);
    owner.minGames = 2;
    owner.minPly = 2;
    owner.recentDays = 30;
    owner.speeds = {TimeClass.rapid};
    expect(AnalysisFilters.active(owner), 4);
  });

  group('a player with no games', () {
    testWidgets('with an account, gets games or adds a PGN', (tester) async {
      const empty = DocumentRef('/collections/none.pgn');
      w.store.documents[empty] = Opened('', scriptedRevision(''));
      final player = Player.create('Zed').edited({
        'lichess': 'zed',
        'pgn_files': [empty.path],
      });
      await save(tester, player);
      await choose(tester, player);
      await show(tester);
      expect(find.text('No games yet'), findsOneWidget);
      await tester.tap(find.text('Add PGN'));
      expect(imports, 1);
      await tester.tap(find.widgetWithText(FilledButton, 'Get games'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Get games').last);
      await tester.pumpAndSettle();
      expect(downloaded, isNotNull);
    });

    /// Zed as [fields] know them, with nothing in the one file linked.
    Future<void> zed(WidgetTester tester, Map<String, Object?> fields) async {
      const empty = DocumentRef('/collections/none.pgn');
      w.store.documents[empty] = Opened('', scriptedRevision(''));
      final player = Player.create('Zed').edited({
        'pgn_files': [empty.path],
        ...fields,
      });
      await save(tester, player);
      await choose(tester, player);
      await show(tester);
      expect(find.text('Get games'), findsNothing);
      expect(find.byType(FilledButton), findsOneWidget);
    }

    testWidgets('without one, adds it, a PGN or master games', (tester) async {
      await zed(tester, {});
      await tester.tap(find.text('Add PGN'));
      expect(imports, 1);
      await tester.tap(find.text('Add master games'));
      expect(masterGames, 1);
      await tester.tap(find.widgetWithText(FilledButton, 'Add account'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('with accounts found for them, looks at those first', (
      tester,
    ) async {
      await zed(tester, {
        'lookup': {
          'candidates': [
            {'site': 'lichess', 'username': 'zed64'},
          ],
        },
      });
      await tester.tap(find.widgetWithText(FilledButton, 'Suggested accounts'));
      expect(abouts, 1);
    });

    testWidgets('with a FIDE ID and no account, looks in the master games '
        'first', (tester) async {
      await zed(tester, {'fide_id': 1503014});
      await tester.tap(find.widgetWithText(FilledButton, 'Add master games'));
      expect(masterGames, 1);
    });
  });
}
