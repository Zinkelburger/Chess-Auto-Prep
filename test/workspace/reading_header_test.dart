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
  }) async {
    final names = openings ?? OpeningNames(() async => const []);
    addTearDown(names.dispose);
    await tester.binding.setSurfaceSize(const Size(500, 600));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: ReadingHeader(
            session: session,
            openings: names,
            byChapter: () => byChapter,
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
    expect(find.byType(IconButton), findsNothing);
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
    expect(find.text('Carlsen, Magnus – Nakamura, Hikaru'), findsOneWidget);
    expect(find.text('1-0 · Tata Steel · 2024'), findsOneWidget);
  });

  testWidgets('a game being guessed does not say how it ended or what opening '
      'it is', (tester) async {
    final viewed = await viewerOver(threeGameFile);
    addTearDown(viewed.dispose);
    await viewed.open();
    viewed.session.showOnlyTo(const NodePath.root());
    await pump(tester, viewed.session);
    expect(find.text('Carlsen, Magnus – Nakamura, Hikaru'), findsOneWidget);
    expect(find.text('Tata Steel · 2024'), findsOneWidget);
    expect(find.textContaining('1-0'), findsNothing);
    final opening = find.byKey(const ValueKey('reading-opening'));
    expect(tester.widget<Text>(opening).data, isEmpty);
    viewed.session.showOnlyTo(null);
    await tester.pump();
    expect(find.text('1-0 · Tata Steel · 2024'), findsOneWidget);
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
    expect(find.text('Rook against pawn'), findsOneWidget);
    expect(
      find.text('Smith – Jones · 1-0 · Club championship'),
      findsOneWidget,
    );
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
