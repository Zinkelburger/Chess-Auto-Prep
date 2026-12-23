// The column of the person open in Players: the way back to the list they
// came from and the steps through a group, what is known of them, then their
// games as positions, games and findings, with the filters over them, and
// the ways to get games for a player who has none. A row opens its game. (The
// column inside the window, and the findings put aside, are in
// shell_players_test.dart.)
import 'package:chess_auto_prep/chess/players/download_range.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/chess/tactics/game_ids.dart';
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
  var imports = 0, backs = 0, masterGames = 0;

  setUp(() async {
    opened.clear();
    steps.clear();
    studies.clear();
    downloaded = null;
    imports = backs = masterGames = 0;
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
            trailing: const SizedBox.shrink(),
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
        'its ends, and ticks each as prepared', (tester) async {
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

      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(directory.group!.prepared(alex.id), isTrue);
      expect(directory.group!.prepared(bob.id), isFalse);

      await choose(tester, cy);
      expect(find.text('3 of 3'), findsOneWidget);
      expect(find.byTooltip('Previous player: bob'), findsOneWidget);
    });

    testWidgets('says what is known of them on one line, and opens to their '
        'groups and studies', (tester) async {
      final known = alex.edited({
        'notes': 'Plays the French',
        'rating': 1850,
        'fide_id': 1503014,
        'studies': [
          {'path': '/studies/najdorf.pgn', 'chapter': 'Main line'},
        ],
      });
      await save(tester, known);
      final directory = w.parts.players.directory;
      final club = PlayerGroup.create('Club Open').member(alex.id);
      final spring = PlayerGroup.create('Spring');
      await tester.runAsync(() async {
        await directory.saveGroup(club);
        await directory.saveGroup(spring);
      });
      await choose(tester, known);
      await show(tester);
      expect(find.text('1850'), findsOneWidget);
      final line = find.text('Plays the French · Lichess alexk');
      expect(find.text('Club Open'), findsNothing);
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(line, findsNothing);
      expect(find.text('Plays the French'), findsOneWidget);
      expect(find.text('FIDE 1503014'), findsOneWidget);
      expect(find.text('Main line'), findsOneWidget);
      expect(find.text('Link study…'), findsOneWidget);

      // Its group, clicked, is the one stepped through from here.
      await tester.tap(find.text('Club Open'));
      await tester.pumpAndSettle();
      expect(directory.groupId, club.id);
      expect(find.byTooltip('Back to Club Open'), findsOneWidget);

      await tester.tap(find.text('Add to group…'));
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      expect(
        find.descendant(of: dialog, matching: find.text('Club Open')),
        findsNothing,
      );
      await tester.tap(
        find.descendant(of: dialog, matching: find.text('Spring')),
      );
      await tester.pumpAndSettle();
      expect(directory.groups.where((g) => g.contains(alex.id)), hasLength(2));
      expect(find.text('Add to group…'), findsNothing);

      await tester.tap(find.byTooltip('Remove from Spring…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(
        directory.groups.where((g) => g.contains(alex.id)).single.name,
        'Club Open',
      );
    });

    testWidgets('their prep study is one click away', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      await show(tester);
      await tester.tap(find.text('New prep study'));
      expect(studies.single.id, alex.id);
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
    testWidgets('counts the games of the colour, and a position or game '
        'row opens its game', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      await show(tester);
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('2 games'), findsOneWidget);
      await tester.tap(find.text('1.\u00A0e4 c5'));
      expect(opened.single.$1, 1);
      expect(opened.single.$2!.label, '1. e4 c5');

      await tester.tap(find.text('As Black'));
      await tester.pump();
      expect(analysis().side, Side.black);
      expect(find.text('1 game'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(SegmentedButton<PlayerList>),
          matching: find.text('Games'),
        ),
      );
      await tester.pump();
      expect(find.text('Dee'), findsOneWidget);
      expect(find.text('0-1'), findsOneWidget);
      expect(find.text('2026.09.22 · Club'), findsOneWidget);
      opened.clear();
      await tester.tap(find.text('Dee'));
      expect(opened.single, (0, null), reason: 'the newest game is first');
    });

    testWidgets('a game row names the opponent of either colour, and when, '
        'in which opening and where', (tester) async {
      await save(tester, alex);
      await choose(tester, alex);
      analysis().configure(list: PlayerList.games);
      await show(tester);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('1-0'), findsOneWidget);
      expect(find.text('2026.09.20 · C44 · Club'), findsOneWidget);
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
      expect(find.text('0 games'), findsOneWidget);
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
      await tester.tap(find.text('Run engine analysis to rank evaluations'));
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
      expect(find.text('Filters'), findsOneWidget);
      await tester.tap(find.text('Filters'));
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
      expect(find.text('Filters (2)'), findsOneWidget);
      await tester.tap(find.text(TimeClass.blitz.label));
      await tester.pump();
      expect(analysis().speeds, isEmpty);
      tester.widget<ChoiceField>(find.byType(ChoiceField)).onSubmitted!(
        'All dates',
      );
      await tester.pump();
      expect(analysis().recentDays, isNull);
      expect(find.text('Filters'), findsOneWidget);
    });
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
      await tester.tap(find.text('Add PGN…'));
      expect(imports, 1);
      await tester.tap(find.widgetWithText(FilledButton, 'Get games…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Get games'));
      await tester.pumpAndSettle();
      expect(downloaded, isNotNull);
    });

    testWidgets('without one, adds a PGN or master games', (tester) async {
      const empty = DocumentRef('/collections/none.pgn');
      w.store.documents[empty] = Opened('', scriptedRevision(''));
      final player = Player.create('Zed').edited({
        'pgn_files': [empty.path],
      });
      await save(tester, player);
      await choose(tester, player);
      await show(tester);
      expect(find.text('Get games…'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Add PGN…'));
      expect(imports, 1);
      await tester.tap(find.text('Add master games…'));
      expect(masterGames, 1);
    });
  });
}
