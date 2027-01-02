// Make chapters: a chapter for each of the moves left ticked.

import 'package:chess_auto_prep/features/library/make_chapters.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/library_fixture.dart';
import '../../support/scripted_files.dart';
import '../../support/scripted_store.dart';
import '../../support/status_host.dart';

const _cozio = ['e4', 'e5', 'Nf3', 'Nc6', 'Bb5', 'Nge7'];

void main() {
  late LibraryFixture fixture;

  Future<void> split(
    WidgetTester tester, {
    List<String> there = const [],
    List<String> moves = _cozio,
    List<ChapterMove> options = const [
      ChapterMove(san: 'O-O', share: 0.52, likely: true),
      ChapterMove(san: 'd4', share: 0.2, likely: true),
      ChapterMove(san: 'a3', share: 0.003, likely: false),
    ],
  }) async {
    final chapter = ref('Ruy Lopez', 'Cozio');
    fixture = await openLibrary([
      folder('Ruy Lopez', ['Main', 'Cozio', ...there]),
    ], text: '// Cozio\n// Color: Black\n// Root: 1. e4 e5 2. Nf3\n\n');
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatusHost(
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () => makeChapters(
                  context,
                  fixture.library,
                  fixture.library.repertoires.single,
                  chapter,
                  moves: moves,
                  options: options,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  String? made(String name) =>
      fixture.textAt('/repertoires/Ruy Lopez/Cozio/$name.pgn');

  testWidgets('the likely moves are ticked and become chapters that start '
      'after them', (tester) async {
    await split(tester);
    expect(find.text('52%'), findsOneWidget);
    expect(find.text('<1%'), findsOneWidget);
    await tester.tap(find.text('Create 2 chapters'));
    await tester.pumpAndSettle();
    expect(
      made('4. O-O'),
      allOf(
        contains('// Color: Black'),
        contains('// Root: 1. e4 e5 2. Nf3 Nc6 3. Bb5 Nge7 4. O-O'),
      ),
    );
    expect(made('4. d4'), isNotNull);
    expect(made('4. a3'), isNull);
  });

  testWidgets('what is ticked is what is made, and nothing ticked makes '
      'nothing', (tester) async {
    await split(tester);
    await tester.tap(find.text('4. O-O'));
    await tester.tap(find.text('4. d4'));
    await tester.pumpAndSettle();
    final none = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(none.onPressed, isNull);
    await tester.tap(find.text('4. a3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create 1 chapter'));
    await tester.pumpAndSettle();
    expect(made('4. a3'), isNotNull);
    expect(made('4. O-O'), isNull);
  });

  testWidgets('a move that another position has a chapter of is named with the '
      'move before it', (tester) async {
    await split(tester, there: ['Cozio/4. d4']);
    expect(find.text('3... Nge7 4. d4'), findsOneWidget);
    await tester.tap(find.text('Create 2 chapters'));
    await tester.pumpAndSettle();
    expect(made('4. O-O'), isNotNull);
    expect(
      made('3... Nge7 4. d4'),
      contains('// Root: 1. e4 e5 2. Nf3 Nc6 3. Bb5 Nge7 4. d4'),
    );
  });

  testWidgets('a pawn and a bishop that take on one square get names no disk '
      'takes for the same', (tester) async {
    await split(
      tester,
      moves: const ['d4', 'Nf6', 'c4', 'e6', 'Nc3', 'Bb4', 'Bd2', 'Bxc3'],
      options: const [
        ChapterMove(san: 'bxc3', share: 0.9, likely: true),
        ChapterMove(san: 'Bxc3', share: 0.1, likely: true),
      ],
    );
    expect(find.text('5. bxc3'), findsOneWidget);
    expect(find.text('4... Bxc3 5. Bxc3'), findsOneWidget);
  });

  testWidgets('where one is refused the ones made are not said to have been '
      'there', (tester) async {
    await split(tester);
    const there = DocumentRef('/repertoires/Ruy Lopez/Cozio/4. d4.pgn');
    fixture.store.documents[there] = Opened('', scriptedRevision(''));
    await tester.tap(find.text('Create 2 chapters'));
    await tester.pumpAndSettle();
    expect(made('4. O-O'), isNotNull);
    expect(find.text('Could not create every chapter.'), findsOneWidget);
  });
}
