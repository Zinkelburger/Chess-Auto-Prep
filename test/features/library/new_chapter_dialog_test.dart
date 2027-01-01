// Repertoires’ New chapter: where it can start, what it is called, and what
// the dialog answers.

import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/library/chapter_start.dart';
import 'package:chess_auto_prep/features/library/new_chapter_dialog.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chessground/chessground.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Chapter _chapter(String text) => parseChapter(name: 'Main', text: text);

const _kingsGambit =
    '// Main\n// Color: White\n\n[Event "Main"]\n\n1. e4 e5 2. f4 exf4 *\n';

void main() {
  group('the moves offered from the board', () {
    test('are the line from the start to the cursor', () {
      expect(
        rootMovesFromBoard(_chapter(_kingsGambit), NodePath.of([0, 0, 0])),
        ['e4', 'e5', 'f4'],
      );
    });

    test('are none at the start of a chapter from the start', () {
      expect(
        rootMovesFromBoard(_chapter(_kingsGambit), const NodePath.root()),
        isNull,
      );
    });

    test('begin with the root line of a chapter that starts later', () {
      final rooted = _chapter('// Main\n// Root: 1. e4 e5\n\n');
      expect(rootMovesFromBoard(rooted, const NodePath.root()), ['e4', 'e5']);
    });

    test('are none for a chapter from a position no line reaches', () {
      final bare = _chapter(
        '// Main\n\n[Event "Rook"]\n[SetUp "1"]\n'
        '[FEN "8/8/4k3/8/8/4K3/4R3/8 w - - 0 1"]\n\n1. Re1+ *\n',
      );
      expect(rootMovesFromBoard(bare, NodePath.of([0])), isNull);
    });
  });

  test('a chapter in another is named after the moves between them', () {
    const cozio = ['e4', 'e5', 'Nf3', 'Nc6', 'Bb5', 'Nge7'];
    expect(chapterNameFrom(cozio, [...cozio, 'd4']), '4. d4');
    expect(chapterNameFrom(cozio, [...cozio, 'd4', 'exd4']), '4. d4 exd4');
    expect(chapterNameFrom(cozio, cozio), '');
    // Its chapter starts at the start: the last move says it.
    expect(chapterNameFrom(const [], [...cozio, 'd4']), '4. d4');
    expect(chapterNameFrom(const [], cozio), '3... Nge7');
  });

  group('the dialog', () {
    late NewChapter? answered;
    const gambit = (label: 'Board position', moves: ['e4', 'e5', 'f4']);
    const initial = (label: 'Initial position', moves: <String>[]);

    Future<void> ask(
      WidgetTester tester, {
      required List<StartChoice> starts,
      List<String>? inside,
    }) async {
      answered = null;
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answered = await showNewChapterDialog(
                context,
                starts: starts,
                inside: inside,
              ),
              child: const Text('Ask'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
    }

    Finder field(String label) => find.widgetWithText(TextField, label);

    Future<void> create(WidgetTester tester) async {
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
    }

    String shown(WidgetTester tester) => tester
        .widget<StaticChessboard>(find.byType(StaticChessboard))
        .fen
        .split(' ')
        .first;

    testWidgets('starts from the board unless told otherwise, and shows '
        'where', (tester) async {
      await ask(tester, starts: const [gambit, initial]);
      expect(find.text('1.e4 e5 2.f4'), findsOneWidget);
      expect(shown(tester), startsWith('rnbqkbnr/pppp1ppp/8/4p3/4PP2'));
      await tester.enterText(field('Chapter name'), "King's Gambit");
      await create(tester);
      expect(answered?.name, "King's Gambit");
      expect(answered?.rootMoves, gambit.moves);
    });

    testWidgets('goes back to the initial position with one press', (
      tester,
    ) async {
      await ask(tester, starts: const [gambit, initial]);
      await tester.tap(find.text('Initial position'));
      await tester.pumpAndSettle();
      expect(shown(tester), startsWith('rnbqkbnr/pppppppp/8/8'));
      await tester.enterText(field('Chapter name'), 'Open games');
      await create(tester);
      expect(answered?.rootMoves, isEmpty);
    });

    testWidgets('takes moves typed, and waits while one cannot be played', (
      tester,
    ) async {
      await ask(tester, starts: const [initial]);
      await tester.enterText(field('Chapter name'), 'Benoni');
      await tester.enterText(field('After the moves'), '1. d4 Nf6 2. c5');
      await tester.pumpAndSettle();
      expect(find.text('c5 cannot be played there.'), findsOneWidget);
      await create(tester);
      expect(answered, isNull);
      expect(find.text('Create'), findsOneWidget);

      await tester.enterText(field('After the moves'), '1. d4 Nf6 2. c4 c5');
      await tester.pumpAndSettle();
      await create(tester);
      expect(answered?.rootMoves, ['d4', 'Nf6', 'c4', 'c5']);
    });

    testWidgets('in a chapter, its name follows the moves until one is '
        'typed', (tester) async {
      await ask(
        tester,
        starts: const [
          gambit,
          (label: 'Outer chapter', moves: ['e4', 'e5']),
        ],
        inside: const ['e4', 'e5'],
      );
      expect(find.widgetWithText(TextField, '2. f4'), findsOneWidget);
      await tester.enterText(field('After the moves'), 'e4 e5 Nf3');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '2. Nf3'), findsOneWidget);
      await tester.enterText(field('Chapter name'), 'Knight');
      await tester.enterText(field('After the moves'), 'e4 e5 Nc3');
      await tester.pumpAndSettle();
      await create(tester);
      expect(answered?.name, 'Knight');
      expect(answered?.rootMoves, ['e4', 'e5', 'Nc3']);
    });

    testWidgets('in a chapter, a name that is its next moves starts it after '
        'them', (tester) async {
      await ask(
        tester,
        starts: const [
          (label: 'Outer chapter', moves: ['e4', 'e5']),
          initial,
        ],
        inside: const ['e4', 'e5'],
      );
      await tester.enterText(field('Chapter name'), '2. f4 exf4');
      await tester.pumpAndSettle();
      expect(shown(tester), 'rnbqkbnr/pppp1ppp/8/8/4Pp2/8/PPPP2PP/RNBQKBNR');
      await tester.enterText(field('Chapter name'), 'Gambits');
      await tester.pumpAndSettle();
      expect(find.text('1.e4 e5'), findsOneWidget);
      await tester.enterText(field('Chapter name'), '2. f4');
      await tester.pumpAndSettle();
      await create(tester);
      expect(answered?.name, '2. f4');
      expect(answered?.rootMoves, ['e4', 'e5', 'f4']);
    });
  });
}
