// A new study the disk would not take: the way out is beside the sentence
// that says so, whatever the column lists.
import 'package:chess_auto_prep/features/study/studies_state.dart';
import 'package:chess_auto_prep/features/study/study_panel.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/study_files.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/menus.dart';
import '../../support/status_host.dart';
import '../../support/study_fixture.dart';
import '../../support/study_menu.dart';

void main() {
  late StudyFixture study;
  late List<ChapterRef> opened;

  setUp(() async {
    study = await openStudy(twoChapterStudy);
    opened = [];
  });
  tearDown(() => study.dispose());

  Future<void> pump(WidgetTester tester, {bool shown = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatusHost(
            child: !shown
                ? const SizedBox()
                : StudyUnderMenu(
                    study: study,
                    onOpen: (ref, _) => opened.add(ref),
                    child: StudyPanel(
                      studies: study.studies,
                      session: study.session,
                      onOpen: (ref, _) => opened.add(ref),
                    ),
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> create(WidgetTester tester, String name) async {
    await tester.tap(find.text('New study'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, name);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  /// No study at all, and one asked for whose file was not written.
  Future<void> failed(WidgetTester tester) async {
    study.files.listing = const StudiesListed([]);
    study.session.closed();
    await tester.runAsync(study.studies.refresh);
    await pump(tester);
    study.store.creates.add(const IoFailure('disk full'));
    await create(tester, 'Mine');
    expect(find.textContaining('disk full'), findsOneWidget);
  }

  final retry = find.widgetWithText(TextButton, 'Retry save');

  testWidgets('is saved by the button beside the problem', (tester) async {
    await failed(tester);
    // Still full: said again, with the same way out.
    study.store.creates.add(const IoFailure('Permission was denied.'));
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Could not save the study: Permission was denied. Retry save to '
        'finish.',
      ),
      findsOneWidget,
    );
    expect(opened, isEmpty);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(opened, [studyRef('Mine')]);
    expect(study.store.documents, contains(studyRef('Mine')));
    expect(retry, findsNothing);
  });

  testWidgets('does not keep another from being made', (tester) async {
    await failed(tester);
    await create(tester, 'Second');
    expect(find.textContaining('“Mine” is not saved yet'), findsOneWidget);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(study.store.documents, contains(studyRef('Mine')));
    expect(study.store.documents, contains(studyRef('Second')));
    expect(opened, [studyRef('Second')]);
  });

  testWidgets('is still offered again once the panel has gone', (tester) async {
    await failed(tester);
    await pump(tester, shown: false);
    study.store.creates.add(const IoFailure('disk still full'));
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.textContaining('disk still full'), findsOneWidget);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(study.store.documents, contains(studyRef('Mine')));
    expect(opened, isEmpty);
  });

  testWidgets('an import that was not written is retried in its dialog', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Back to studies'));
    await tester.pumpAndSettle();
    await openMenuOver(tester);
    await tester.tap(find.text('Import chapters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste PGN'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'PGN'),
      '[Event "Added"]\n\n1. c4 e5 *\n',
    );
    await tester.tap(find.text('Preview chapters'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('New study'));
    await tester.tap(find.text('New study'));
    await tester.pumpAndSettle();
    study.store.creates.add(const IoFailure('disk full'));
    await tester.tap(find.text('Import study'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(opened, hasLength(1));
    expect(study.store.documents, contains(opened.single));
  });

  test('a rename not confirmed can be tried again from its answer', () async {
    study.store.moves.add(const IoFailure('lost'));
    final result = await study.studies.rename(study.ref, 'Other');
    final again = (result as StudyProblem).retry;
    expect(await again!(), isA<StudyDone>());
    expect(study.session.source, studyRef('Other'));
  });

  testWidgets('a study left by the back arrow lists its chapters when it '
      'comes back by its tab', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Back to studies'));
    await tester.pumpAndSettle();
    expect(find.text('Rook endings'), findsNothing);
    final other = studyRef('Other');
    study.store.documents[other] = study.store.documents[study.ref]!;
    await study.session.open(other, game: 0);
    await tester.pumpAndSettle();
    await study.session.open(study.ref, game: 0);
    await tester.pumpAndSettle();
    expect(find.text('Rook endings'), findsOneWidget);
  });
}
