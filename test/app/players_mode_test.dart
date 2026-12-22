// The two levels of Players in the window: the page of everyone, and the
// board of the person opened from it. Going back finds the list as it was
// left, a group is gone through without it, and Back, tabs and a person
// removed all land on the right level.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/players/player.dart';
import 'package:chess_auto_prep/features/players/analysis_panel.dart';
import 'package:chess_auto_prep/features/players/players_screen.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

const _games =
    '[Event "Club"]\n[White "Player 00"]\n[Black "Bob"]\n'
    '[Date "2026.09.20"]\n[Result "1-0"]\n\n1. e4 e5 2. Nf3 Nc6 1-0\n\n'
    '[Event "Club"]\n[White "Player 00"]\n[Black "Carl"]\n'
    '[Date "2026.09.21"]\n[Result "0-1"]\n\n1. d4 d5 0-1';
const _file = DocumentRef('/collections/player.pgn');

void main() {
  late WindowFixture w;
  late List<Player> people;
  late PlayerGroup club;

  setUpAll(loadAppFonts);
  setUp(() async {
    w = WindowFixture();
    w.store.documents[_file] = Opened(_games, scriptedRevision(_games));
    final directory = w.parts.players.directory;
    people = [
      for (var i = 0; i < 30; i++)
        Player.create('Player ${'$i'.padLeft(2, '0')}').edited({
          if (i == 0) 'pgn_files': [_file.path],
          if (i == 1) 'notes': 'Long notes on what they play. ' * 12,
        }),
    ];
    for (final person in people) {
      await directory.save(person);
    }
    club = people
        .take(25)
        .fold(PlayerGroup.create('Club'), (g, person) => g.member(person.id));
    await directory.saveGroup(club);
  });
  tearDown(() => w.dispose());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
  }

  Future<void> show(WidgetTester tester) async {
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.players);
    await settle(tester);
  }

  Future<void> open(WidgetTester tester, int person) async {
    final row = find.text(people[person].name);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await settle(tester);
  }

  Future<void> goBack(WidgetTester tester, String to) async {
    await tester.tap(find.byTooltip('Back to $to'));
    await settle(tester);
  }

  double scrolled(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      )
      .position
      .pixels;

  /// Who is open, by the window; the games read are theirs too.
  String? openNow() {
    final id = w.requests.opened(Mode.players);
    if (w.requests.mode == Mode.players && id != null) {
      expect(w.parts.players.analysis.player?.id, id);
    }
    return people.where((person) => person.id == id).firstOrNull?.name;
  }

  testWidgets('the way back finds the list as it was left: its search, '
      'its group and its place', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'player 2');
    await settle(tester);
    await open(tester, 21);
    expect(find.byType(PlayersScreen), findsNothing);
    expect(find.byType(AnalysisPanel), findsOneWidget);
    expect(openNow(), 'Player 21');
    await goBack(tester, 'all players');
    expect(find.text('Player 21'), findsOneWidget);
    expect(find.text('Player 03'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'player 2',
    );

    w.parts.players.directory.showGroup(club.id);
    await settle(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await settle(tester);
    await tester.ensureVisible(find.text('Player 20'));
    await settle(tester);
    final at = scrolled(tester);
    expect(at, greaterThan(0));
    await tester.tap(find.text('Player 20'));
    await settle(tester);
    await goBack(tester, 'Club');
    expect(scrolled(tester), at);
    expect(find.text('Player 20'), findsOneWidget);
    // Someone not in the group is not among them.
    expect(w.parts.players.directory.visible, hasLength(25));
  });

  testWidgets('a group is gone through person by person, the column and the '
      'header staying put', (tester) async {
    await show(tester);
    w.parts.players.directory.showGroup(club.id);
    await settle(tester);
    await open(tester, 0);
    final prep = find.text('New prep study');
    final at = tester.getTopLeft(prep);
    for (final to in [1, 2]) {
      await tester.tap(find.byTooltip('Next player: ${people[to].name}'));
      await settle(tester);
      expect(openNow(), people[to].name);
      expect(find.text('${to + 1} of 25'), findsOneWidget);
    }
    expect(tester.getTopLeft(prep), at);
    await tester.tap(find.byTooltip('Previous player: ${people[1].name}'));
    await settle(tester);
    expect(openNow(), 'Player 01');
  });

  testWidgets('reading someone’s games moves nothing in the column', (
    tester,
  ) async {
    await show(tester);
    w.store.hold = true;
    await tester.tap(find.text('Player 00'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final colour = find.text('As White');
    final name = find.text('Player 00');
    final before = (tester.getTopLeft(colour), tester.getTopLeft(name));
    w.store.hold = false;
    w.store.releaseAll();
    await settle(tester);
    expect(find.text('2 games'), findsWidgets);
    expect((tester.getTopLeft(colour), tester.getTopLeft(name)), before);
  });

  testWidgets('Back and Forward go between the list and the people opened, '
      'and name them', (tester) async {
    await show(tester);
    await open(tester, 3);
    w.parts.players.choose(people[4]);
    await settle(tester);
    expect(w.requests.backTo?.label, 'Players · Player 03');
    await w.requests.back();
    await settle(tester);
    expect(openNow(), 'Player 03');
    await w.requests.back();
    await settle(tester);
    expect(w.requests.onPage, isTrue);
    expect(find.byType(PlayersScreen), findsOneWidget);
    expect(w.requests.forwardTo?.label, 'Players · Player 03');
    await w.requests.forward();
    await w.requests.forward();
    await settle(tester);
    expect(openNow(), 'Player 04');
  });

  testWidgets('Back to someone removed since comes to the list', (
    tester,
  ) async {
    await show(tester);
    await open(tester, 5);
    await goBack(tester, 'all players');
    await tester.runAsync(() => w.parts.players.directory.remove(people[5]));
    await settle(tester);
    await w.requests.back();
    await settle(tester);
    expect(w.requests.mode, Mode.players);
    expect(w.requests.onPage, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('removing the person open goes to the list', (tester) async {
    await show(tester);
    await open(tester, 6);
    await tester.tap(find.byTooltip('Player actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove player…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await settle(tester);
    expect(find.byType(PlayersScreen), findsOneWidget);
    expect(find.text('Player 06'), findsNothing);
    expect(find.text('Player 07'), findsOneWidget);
  });

  testWidgets('going to another mode and back finds the same level', (
    tester,
  ) async {
    await show(tester);
    await open(tester, 2);
    w.requests.switchTo(Mode.databases);
    await settle(tester);
    w.requests.switchTo(Mode.players);
    await settle(tester);
    expect(openNow(), 'Player 02');
    await goBack(tester, 'all players');
    w.requests.switchTo(Mode.repertoires);
    await settle(tester);
    w.requests.switchTo(Mode.players);
    await settle(tester);
    expect(find.byType(PlayersScreen), findsOneWidget);
  });

  testWidgets('the tab of someone’s game opens them again from the list', (
    tester,
  ) async {
    await show(tester);
    await open(tester, 0);
    expect(find.text('2 games'), findsWidgets);
    await w.requests.openGame(
      ChapterRef.at(_file.path),
      game: 1,
      ply: 0,
      side: Side.white,
    );
    await settle(tester);
    final tab = w.requests.documents.tabs.selected;
    expect(w.session.source?.path, _file.path);
    await goBack(tester, 'all players');
    w.requests.switchTo(Mode.repertoires);
    await settle(tester);
    expect(w.session.source, isNull);
    await tester.runAsync(() => w.requests.documents.select(tab));
    await settle(tester);
    expect(openNow(), 'Player 00');
    expect(w.session.source?.path, _file.path);
    expect(w.session.game, 1);
  });

  testWidgets('no one else’s game is taken for theirs: a game open before '
      'stays in its own mode', (tester) async {
    await w.pumpShell(tester);
    await tester.runAsync(() => w.requests.open(kidMain));
    w.requests.switchTo(Mode.players);
    await settle(tester);
    expect(w.session.source, kidMain);
    await open(tester, 0);
    expect(w.session.source, isNull);
    await tester.runAsync(w.requests.back);
    await tester.runAsync(w.requests.back);
    await settle(tester);
    expect(w.requests.mode, Mode.repertoires);
    expect(w.session.source, kidMain);
  });

  for (final (size, scale) in const [
    (Size(800, 600), 1.0),
    (Size(960, 600), 2.0),
    (Size(1280, 720), 2.0),
  ]) {
    testWidgets('both levels fit ${size.width.toInt()} wide with text at '
        '${(scale * 100).toInt()}%', (tester) async {
      await show(tester);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await settle(tester);
      expect(tester.takeException(), isNull);
      w.parts.players.directory.showGroup(club.id);
      await settle(tester);
      expect(tester.takeException(), isNull);
      for (final person in [people[0], people[1]]) {
        w.parts.players.choose(person);
        await settle(tester);
        expect(tester.takeException(), isNull, reason: person.name);
      }
      expect(find.byTooltip('Back to Club'), findsOneWidget);
    });
  }
}
