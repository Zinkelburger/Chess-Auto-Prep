import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/explorer/opening_names.dart';
import 'package:chess_auto_prep/workspace/reading/reading_header.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/session_fixture.dart';
import '../support/study_fixture.dart';
import '../support/viewer_fixture.dart';

/// Two games from 1. e4, the second stopping at a move nobody can play.
const _partial =
    '// Color: White\n'
    '\n'
    '[Event "A"]\n'
    '[Result "*"]\n'
    '\n'
    '1. e4 e5 *\n'
    '\n'
    '[Event "B"]\n'
    '[Result "*"]\n'
    '\n'
    '1. e4 e5 2. Ke3 Nf6 *\n';

void main() {
  late SessionFixture fixture;

  setUp(() async => fixture = await openSession(blackChapter));

  tearDown(() => fixture.dispose());

  Future<void> pump(
    WidgetTester tester,
    DocumentSession session, {
    OpeningNames? openings,
    bool byChapter = false,
    bool folds = true,
    double width = 500,
  }) async {
    final names = openings ?? OpeningNames(() async => const []);
    addTearDown(names.dispose);
    await tester.binding.setSurfaceSize(Size(width, 600));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Column(
            children: [
              ReadingHeader(
                session: session,
                openings: names,
                byChapter: () => byChapter,
                folds: folds,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('names the chapter, its side and its lines, with nothing to '
      'switch and nothing about saving', (tester) async {
    await pump(tester, fixture.session);
    expect(find.text('Main'), findsOneWidget);
    expect(
      find.text('Black · 2 lines, 1 from another position'),
      findsOneWidget,
    );
    expect(find.byType(SegmentedButton<Side>), findsNothing);
    expect(find.text('Saved'), findsNothing);
    expect(find.byType(IconButton), findsOneWidget, reason: 'folds the lines');
  });

  testWidgets('says how many lines cannot be edited here', (tester) async {
    // The second game stops at a move that is not legal, so it keeps its
    // own bytes; the user hears that before they try to edit it.
    final other = await openSession(_partial);
    addTearDown(other.dispose);
    await pump(tester, other.session);
    expect(
      find.text('White · 2 lines, 1 cannot be edited here'),
      findsOneWidget,
    );
  });

  testWidgets('says when a game could not be read at all', (tester) async {
    final other = await openSession(unreadableGameChapter);
    addTearDown(other.dispose);
    await pump(tester, other.session);
    expect(find.text('White · 1 line, 1 could not be read'), findsOneWidget);
  });

  testWidgets('a study chapter is not offered a repertoire playing side', (
    tester,
  ) async {
    final study = await openStudy(twoChapterStudy);
    addTearDown(study.dispose);
    await pump(tester, study.session);
    // Its board faces the way its own Orientation tag says, which the study
    // list changes; the `// Color:` buttons belong to a repertoire chapter.
    expect(find.text('White'), findsNothing);
    expect(find.text('Black'), findsNothing);
  });

  testWidgets('a viewed game is headed by its players, then where', (
    tester,
  ) async {
    final viewed = await viewerOver(threeGameFile);
    addTearDown(viewed.dispose);
    await viewed.open();
    await pump(tester, viewed.session);
    // The test's letters are wide: the full names do not fit on its line.
    expect(find.text('Carlsen – Nakamura  1-0'), findsOneWidget);
    expect(find.byTooltip('Magnus Carlsen – Hikaru Nakamura'), findsOneWidget);
    expect(find.text('Tata Steel · 2024'), findsOneWidget);
    await pump(tester, viewed.session, width: 900);
    expect(find.text('Magnus Carlsen – Hikaru Nakamura  1-0'), findsOneWidget);
  });

  testWidgets("a course's line is headed by its title, over its chapter, in "
      'two lines', (tester) async {
    final viewed = await viewerOver(
      [
        for (final n in [1, 2])
          '[Event "Quickstarter"]\n[Site "?"]\n[White "5.Be2 6.Be3 #$n"]\n'
              '[Black "?"]\n[Result "*"]\n\n1. d4 *\n\n',
        '[Event "Next"]\n[White "7.d5"]\n[Black "?"]\n[Result "*"]\n\n'
            '1. d4 *\n',
      ].join(),
    );
    addTearDown(viewed.dispose);
    await viewed.open();
    await pump(tester, viewed.session);
    expect(find.text('5.Be2 6.Be3 #1'), findsOneWidget);
    expect(find.text('Quickstarter'), findsOneWidget);
    expect(find.textContaining('?'), findsNothing);
    expect(
      tester.getSize(find.byType(ReadingHeader)).height,
      lessThan(80),
      reason: 'the page is for the moves',
    );
  });

  testWidgets('its button leaves the main line alone, and opens every line '
      "again; none where the moves are not the session's", (tester) async {
    final viewed = await viewerOver('[Event "E"]\n\n1. e4 (1. d4 d5) e5 *\n');
    addTearDown(viewed.dispose);
    await viewed.open();
    await pump(tester, viewed.session);
    final folds = viewed.session.cursor.folds;
    expect(folds.allFolded, isFalse);
    await tester.tap(find.byTooltip('Collapse all side lines'));
    await tester.pump();
    expect(folds.allFolded, isTrue);
    await tester.tap(find.byTooltip('Expand all side lines'));
    await tester.pump();
    expect(folds.isFolded(NodePath.of([1])), isFalse);
    await pump(tester, viewed.session, folds: false);
    expect(find.byTooltip('Collapse all side lines'), findsNothing);
  });

  testWidgets('a first variation moves nothing under the heading', (
    tester,
  ) async {
    final heights = <double>{};
    for (final moves in ['1. e4 e5', '1. e4 (1. d4 d5) e5']) {
      final viewed = await viewerOver('[Event "E"]\n\n$moves *\n');
      addTearDown(viewed.dispose);
      await viewed.open();
      await pump(tester, viewed.session);
      heights.add(tester.getSize(find.byType(ReadingHeader)).height);
    }
    expect(heights, hasLength(1));
  });

  testWidgets("a course's title with a comma in it is no player's name", (
    tester,
  ) async {
    final study = await openStudy(
      '[Event "Endings: Najdorf"]\n[StudyName "Endings"]\n'
      '[ChapterName "Najdorf"]\n[White "Sicilian, Najdorf"]\n[Black "Me"]\n'
      '[Result "*"]\n\n1. e4 *\n',
    );
    addTearDown(study.dispose);
    await pump(tester, study.session);
    expect(find.text('Sicilian, Najdorf – Me'), findsOneWidget);
  });

  testWidgets('a game being guessed does not say how it ended or what opening '
      'it is', (tester) async {
    final viewed = await viewerOver(threeGameFile);
    addTearDown(viewed.dispose);
    await viewed.open();
    viewed.session.showOnlyTo(const NodePath.root());
    await pump(tester, viewed.session);
    expect(find.text('Carlsen – Nakamura'), findsOneWidget);
    expect(find.text('Tata Steel · 2024'), findsOneWidget);
    expect(find.textContaining('1-0'), findsNothing);
    final opening = find.byKey(const ValueKey('reading-opening'));
    expect(tester.widget<Text>(opening).data, isEmpty);
    viewed.session.showOnlyTo(null);
    await tester.pump();
    expect(find.textContaining('1-0'), findsOneWidget);
  });

  testWidgets('Study heads a chapter by the name its list gives it, not its '
      'event', (tester) async {
    final study = await openStudy(
      '[Event "Club championship"]\n[StudyName "Endings"]\n'
      '[ChapterName "Rook against pawn"]\n[White "Smith"]\n[Black "Jones"]\n'
      '[Result "1-0"]\n\n1. e4 e5 1-0\n\n'
      '[Event "Endings: Lucena"]\n[StudyName "Endings"]\n'
      '[ChapterName "Lucena"]\n[Result "*"]\n\n1. d4 *\n',
    );
    addTearDown(study.dispose);
    await pump(tester, study.session, byChapter: true);
    expect(find.text('Rook against pawn  1-0'), findsOneWidget);
    expect(find.text('Smith – Jones · Club championship'), findsOneWidget);
    study.session.showGame(1);
    await tester.pump();
    expect(find.text('Lucena'), findsOneWidget);
  });

  testWidgets('a viewed game names its opening: the main line\'s before a '
      'named position is reached, then the one the board is in', (
    tester,
  ) async {
    final openings = OpeningNames(
      () async => [
        'eco\tname\tpgn\n'
            'C20\tKing\'s Pawn Game\t1. e4 e5\n'
            'C60\tRuy Lopez\t1. e4 e5 2. Nf3 Nc6 3. Bb5\n',
      ],
    );
    await tester.runAsync(openings.load);
    final viewed = await viewerOver(threeGameFile);
    addTearDown(viewed.dispose);
    await viewed.open();
    await pump(tester, viewed.session, openings: openings);
    final line = find.byKey(const ValueKey('reading-opening'));
    String shown() => tester.widget<Text>(line).data!;
    final height = tester.getSize(find.byType(ReadingHeader)).height;
    expect(shown(), 'C60 Ruy Lopez');
    viewed.session
      ..cursor.forward()
      ..cursor.forward();
    await tester.pump();
    expect(shown(), "C20 King's Pawn Game");
    viewed.session.nextGame();
    await tester.pumpAndSettle();
    expect(shown(), '');
    expect(tester.getSize(find.byType(ReadingHeader)).height, height);
  });

  testWidgets('a game\'s own Opening tags name it before the book does', (
    tester,
  ) async {
    final viewed = await viewerOver(
      '[Event "E"]\n[ECO "B90"]\n[Opening "Sicilian"]\n'
      '[Variation "Najdorf"]\n[Result "*"]\n\n1. e4 c5 *\n',
    );
    addTearDown(viewed.dispose);
    await viewed.open();
    await pump(tester, viewed.session);
    expect(find.text('B90 Sicilian, Najdorf'), findsOneWidget);
  });
}

/// A chapter of two games, the first of which names a position nothing can
/// read.
const unreadableGameChapter = '''
// Color: White

[Event "Broken"]
[FEN "not a fen"]
[Result "*"]

1. e4 *

[Event "Good"]
[Result "*"]

1. d4 d5 *
''';
