// The Study panel's menus: a chapter's clears each ask their own question
// and a No changes nothing; a study keeps its last chapter, and says so;
// a chapter that is not "Chapter N" keeps its name when its players are
// tagged; and the study menu offers nothing for a study not open.
import 'package:chess_auto_prep/features/study/study_chapter_list.dart';
import 'package:chess_auto_prep/features/study/study_panel.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/menu_entry.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/menus.dart';
import '../../support/scripted_store.dart';
import '../../support/status_host.dart';
import '../../support/study_fixture.dart';
import '../../support/study_menu.dart';

const _oneChapter = '''
[Event "Endgames: Rook endings"]
[Result "*"]
[StudyName "Endgames"]
[ChapterName "Rook endings"]

1. e4 {A plan} e5 (1... c5) 2. Nf3 *
''';

void main() {
  late StudyFixture study;
  tearDown(() => study.dispose());

  Future<void> show(WidgetTester tester, String text) async {
    study = await openStudy(text);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatusHost(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                child: StudyUnderMenu(
                  study: study,
                  onOpen: (_, _) {},
                  child: StudyPanel(
                    studies: study.studies,
                    session: study.session,
                    onOpen: (_, _) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> chapterAction(WidgetTester tester, String label) async {
    await chooseFromRow(tester, find.byType(ChapterRow).first, label);
  }

  /// What `Clear chapter` of the first chapter's row asks about first.
  Future<void> clear(WidgetTester tester, String what) async {
    await chapterAction(tester, 'Clear chapter');
    await tester.tap(find.text(what));
    await tester.pumpAndSettle();
  }

  testWidgets('each clear asks its own question, and No clears nothing', (
    tester,
  ) async {
    await show(tester, _oneChapter);
    await clear(tester, 'Comments, glyphs and shapes');
    expect(find.text('Clear annotations?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await clear(tester, 'Variations');
    expect(find.text('Clear variations?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await study.saver.flush();
    expect(study.onDisk, contains('{A plan}'));
    expect(study.onDisk, contains('(1... c5)'));
  });

  testWidgets('a clear confirmed clears', (tester) async {
    await show(tester, _oneChapter);
    await clear(tester, 'Comments, glyphs and shapes');
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    await study.saver.flush();
    expect(study.onDisk, isNot(contains('{A plan}')));
  });

  testWidgets('the list of studies gives way to a study opened elsewhere', (
    tester,
  ) async {
    await show(tester, twoChapterStudy);
    await tester.tap(find.byTooltip('Back to studies'));
    await tester.pumpAndSettle();
    expect(find.text('Rook endings'), findsNothing);
    final other = studyRef('Openings');
    const text =
        '[Event "Openings: Italian"]\n[StudyName "Openings"]\n'
        '[ChapterName "Italian"]\n\n1. e4 e5 *\n';
    study.store.documents[other] = Opened(text, scriptedRevision(text));
    await study.session.open(other, game: 0);
    await tester.pumpAndSettle();
    expect(find.text('Italian'), findsOneWidget);
  });

  testWidgets('a study keeps its last chapter: Delete is of the study alone', (
    tester,
  ) async {
    await show(tester, _oneChapter);
    await openRowMenu(tester, find.byType(ChapterRow).first);
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Delete chapter'), findsNothing);
    expect(find.text('Move to position'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await chooseOver(tester, 'Delete');
    expect(find.textContaining('Delete study “'), findsOneWidget);
  });

  testWidgets('the Study menu asks which of the two is renamed, and does the '
      'chapter on the board', (tester) async {
    await show(tester, twoChapterStudy);
    await study.session.open(study.ref, game: 1);
    await tester.pumpAndSettle();
    final second = study.studies.chapters[1].name;
    await chooseOver(tester, 'Rename');
    expect(find.text('Study: Endgames'), findsOneWidget);
    await tester.tap(find.text('Chapter: $second'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Lucena');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();
    expect(
      [for (final c in study.studies.chapters) c.name],
      ['Rook endings', 'Lucena'],
    );
  });

  testWidgets('a chapter faces the other side from its row or the Study menu, '
      'and moves down and up', (tester) async {
    await show(tester, twoChapterStudy);
    await chapterAction(tester, 'Face Black');
    expect(study.studies.chapters.first.orientation, Side.black);
    await chooseOver(tester, 'Face White');
    expect(study.studies.chapters.first.orientation, Side.white);
    final names = [for (final c in study.studies.chapters) c.name];
    await chapterAction(tester, 'Move down');
    expect([for (final c in study.studies.chapters) c.name], names.reversed);
    await chooseFromRow(tester, find.byType(ChapterRow).last, 'Move up');
    expect([for (final c in study.studies.chapters) c.name], names);
  });

  testWidgets('of two chapters, one can go; No keeps it', (tester) async {
    await show(tester, twoChapterStudy);
    await chapterAction(tester, 'Delete chapter');
    expect(find.text('Delete chapter “Rook endings”?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(study.session.chapter!.lines, hasLength(2));
  });

  testWidgets('a named chapter keeps its name when its players are tagged', (
    tester,
  ) async {
    await show(tester, twoChapterStudy);
    await chapterAction(tester, 'PGN tags');
    await tester.enterText(
      find.widgetWithText(TextField, 'Value').at(0),
      'Ann',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Value').at(1),
      'Bob',
    );
    await tester.tap(find.text('Save tags'));
    await tester.pumpAndSettle();
    expect(find.text('Rook endings'), findsOneWidget);
  });

  testWidgets('the study menu offers nothing for a study not open', (
    tester,
  ) async {
    await show(tester, twoChapterStudy);
    // A file of the collections on the board: no study is open.
    final other = ChapterRef.at('/collections/games.pgn');
    study.store.documents[other] = Opened(
      '[Event "Club"]\n\n1. c4 *\n',
      scriptedRevision('[Event "Club"]\n\n1. c4 *\n'),
    );
    await study.session.open(other, game: 0);
    await tester.pumpAndSettle();
    expect(study.studies.open, isNull);
    // The studies are listed, and the menus have no open one's actions.
    expect(find.text('Your studies'), findsOneWidget);
    await openMenuOver(tester);
    expect(
      [
        for (final entry in tester.widgetList<MenuEntry>(
          find.byType(MenuEntry),
        ))
          entry.label,
      ],
      ['Import chapters', 'Deleted studies'],
    );
  });
}
