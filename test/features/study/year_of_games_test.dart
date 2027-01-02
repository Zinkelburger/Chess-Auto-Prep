// A study of one player's own games: each is called by its players, found by
// what is known of it, and added from a scoresheet or as PGN.

import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_text.dart';
import 'package:chess_auto_prep/chess/pgn/study.dart';
import 'package:chess_auto_prep/features/study/new_game_fields.dart';
import 'package:chess_auto_prep/features/study/study_panel.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/explorer/opening_names.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/status_host.dart';
import '../../support/study_fixture.dart';

const _year = '''
[Event "World Open"]
[Date "2026.07.03"]
[Round "1"]
[White "Bernal, Andrew"]
[Black "Carter, Ben"]
[Result "1-0"]

1. e4 c5 2. Nf3 1-0

[Event "World Open"]
[Date "2026.07.04"]
[Round "2"]
[White "Zhang, Wei"]
[Black "Bernal, Andrew"]
[Result "1/2-1/2"]

1. d4 d5 1/2-1/2

[Event "Fall Swiss"]
[Date "2026.10.09"]
[Round "1"]
[White "Carter, Ben"]
[Black "Bernal, Andrew"]
[Result "0-1"]

1. d4 d5 2. c4 0-1
''';

const _openings =
    'eco\tname\tpgn\n'
    'B20\tSicilian Defense\t1. e4 c5\n'
    "D06\tQueen's Gambit\t1. d4 d5 2. c4\n";

void main() {
  late StudyFixture study;
  late OpeningNames openings;

  setUp(() async {
    study = await openStudy(_year, name: 'My games 2026');
    openings = OpeningNames(() async => [_openings]);
  });
  tearDown(() {
    openings.dispose();
    study.dispose();
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(openings.load);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatusHost(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 260,
                child: StudyPanel(
                  studies: study.studies,
                  session: study.session,
                  onOpen: (_, _) {},
                  openings: openings,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String words) async {
    await tester.enterText(find.byType(TextField).first, words);
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  test('a game is called by its players before the event every round has', () {
    final chapters = studyChapters(parseChapter(name: 'x', text: _year).lines);
    expect(chapters.map((c) => c.shownName), [
      'Andrew Bernal – Ben Carter',
      'Wei Zhang – Andrew Bernal',
      'Ben Carter – Andrew Bernal',
    ]);
    expect(chapters.map((c) => c.followed), [
      (side: Side.white, opponent: 'Ben Carter'),
      (side: Side.black, opponent: 'Wei Zhang'),
      (side: Side.black, opponent: 'Ben Carter'),
    ]);
  });

  test('a chapter with a name of its own keeps it, and an event with no '
      'players is still a name', () {
    const text =
        '[Event "World Open"]\n[White "Tal"]\n[Black "Fischer"]\n'
        '[ChapterName "My best game"]\n\n1. e4 *\n\n'
        '[Event "Rook endings"]\n[White "?"]\n[Black "?"]\n\n1. e4 *\n';
    final chapters = studyChapters(parseChapter(name: 'x', text: text).lines);
    expect(chapters.map((c) => c.shownName), ['My best game', 'Rook endings']);
    expect(chapters.last.game, isNull);
  });

  testWidgets('a row has the opponent, the result, the event and the day', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Ben Carter'), findsNWidgets(2));
    expect(find.text('Wei Zhang'), findsOneWidget);
    expect(find.text('½-½'), findsOneWidget);
    expect(find.text('Jul 4'), findsOneWidget);
    expect(find.text('World Open'), findsNWidgets(2));
    expect(find.byTooltip('Had Black'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('games are found by player, event, day, result and opening, '
      'in any order', (tester) async {
    await pump(tester);
    Future<void> finds(String words, int count) async {
      await search(tester, words);
      expect(
        find.byTooltip('Had White').evaluate().length +
            find.byTooltip('Had Black').evaluate().length,
        count,
        reason: words,
      );
    }

    await finds('carter', 2);
    await finds('world carter', 1);
    await finds('jul 4', 1);
    await finds('2026.10', 1);
    await finds('1/2-1/2', 1);
    await finds('sicilian', 1);
    await finds('carter gambit', 1);
    await finds('carter petrov', 0);
  });

  testWidgets('a game is entered from its scoresheet and faces the side the '
      'study is about', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('New chapter'));
    await tester.pumpAndSettle();
    // The study is games, so a game is what is asked for, at the last event.
    expect(
      tester.widget<TextField>(field('Event')).controller!.text,
      'Fall Swiss',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect(find.text('Type both players.'), findsOneWidget);

    await tester.enterText(field('White'), 'Grace Kim');
    await tester.enterText(field('Black'), 'Andrew Bernal');
    await tester.enterText(field('Date'), '2026-10-16');
    await tester.enterText(field('Round'), '2');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    final added = study.session.chapter!.lines.last;
    expect(study.session.chapter!.lines, hasLength(4));
    expect(tagValue(added.tags, 'White'), 'Grace Kim');
    expect(tagValue(added.tags, 'Event'), 'Fall Swiss');
    expect(tagValue(added.tags, 'Black'), 'Bernal, Andrew');
    expect(tagValue(added.tags, 'Date'), '2026.10.16');
    expect(tagValue(added.tags, 'Orientation'), 'black');
    expect(added.text, startsWith('[Event '));
    // Only a game of another year than the rest would say it.
    expect(find.text('Oct 16'), findsOneWidget);
    await search(tester, 'grace');
    expect(find.text('Grace Kim'), findsOneWidget);
  });

  testWidgets('pasted games become chapters, and what is no game says so and '
      'stays typed', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('New chapter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PGN'));
    await tester.pumpAndSettle();
    final pgn = field('PGN of one or more games');
    await tester.enterText(pgn, 'not a game');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No complete games found'), findsOneWidget);
    expect(find.text('not a game'), findsOneWidget);

    await tester.enterText(
      pgn,
      '[Event "Blitz"]\n[White "Kim, Grace"]\n[Black "Bernal, Andrew"]\n'
      '[Result "1-0"]\n\n1. e4 1-0\n\n'
      '[Event "Blitz"]\n[White "Bernal, Andrew"]\n[Black "Kim, Grace"]\n'
      '[Result "0-1"]\n\n1. d4 0-1\n',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    final lines = study.session.chapter!.lines;
    expect(lines, hasLength(5));
    expect(tagValue(lines[3].tags, 'Orientation'), 'black');
    expect(tagValue(lines[4].tags, 'Orientation'), 'white');
  });

  test('a typed date is a day or a problem', () {
    final game = NewGameTags(now: DateTime(2026, 7, 3));
    addTearDown(game.dispose);
    expect(game.day, '2026.07.03');
    for (final (typed, day) in [
      ('2026-7-4', '2026.07.04'),
      ('2026/12/31', '2026.12.31'),
      ('', ''),
      ('2026.02.30', null),
      ('yesterday', null),
    ]) {
      game.date.text = typed;
      expect(game.day, day, reason: typed);
    }
  });
}
