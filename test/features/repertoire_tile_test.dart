// A repertoire's row and its chapters' rows: what each menu does, what it
// asks first, and which chapter the list marks as open.

import 'dart:io';

import 'package:chess_auto_prep/features/library/library_panel.dart';
import 'package:chess_auto_prep/storage/backup_history.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/recovery_gate.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/ui/status_bar.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/library_fixture.dart';
import '../support/scripted_files.dart';
import '../support/status_host.dart';

void main() {
  final kid = folder('KID', ['Classical', 'Main']);
  final opened = <ChapterRef>[];
  late LibraryFixture fixture;

  tearDown(() => fixture.dispose());

  Future<void> show(
    WidgetTester tester, {
    ChapterRef? selected,
    int? Function(ChapterRef chapter)? due,
    BackupHistory? history,
  }) async {
    opened.clear();
    fixture = await openLibrary([kid], backupHistory: history);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatusHost(
            child: LibraryPanel(
              library: fixture.library,
              selected: selected,
              dueIn: due == null ? null : (_) => 2,
              dueInChapter: due,
              onOpen: opened.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Picks [action] from the `⋯` menu of the row at [row], counting rows
  /// from the top: the repertoire, then its chapters when it is open.
  Future<void> menu(WidgetTester tester, int row, String action) async {
    await tester.tap(find.byTooltip('Actions').at(row));
    await tester.pumpAndSettle();
    await tester.tap(find.text(action));
    await tester.pumpAndSettle();
  }

  Future<void> expand(WidgetTester tester) async {
    await tester.tap(find.text('KID'));
    await tester.pumpAndSettle();
  }

  bool marked(WidgetTester tester, String chapter) => tester
      .widget<ListRow>(
        find.ancestor(of: find.text(chapter), matching: find.byType(ListRow)),
      )
      .selected;

  testWidgets('the chapter open in the workspace is the one marked', (
    tester,
  ) async {
    await show(tester, selected: ref('KID', 'Main'));
    await expand(tester);

    expect(marked(tester, 'Main'), isTrue);
    expect(marked(tester, 'Classical'), isFalse);
  });

  testWidgets('an earlier version restored from the list opens, though it '
      'takes the place of the row it came from', (tester) async {
    await show(
      tester,
      history: BackupHistory(
        RecoveryGate(
          documents: Directory('/no-such-documents'),
          support: Directory('/no-such-support'),
        ),
      ),
    );
    await expand(tester);
    await menu(tester, 1, 'Version history…');
    // The versions are looked for on disk before the dialog is there.
    for (var i = 0; i < 100 && find.byType(Dialog).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    fixture.files.listing = Repertoires([
      folder('Classical (restored)', ['Main']),
      kid,
    ]);
    Navigator.of(
      tester.element(find.textContaining('Version history ·')),
    ).pop('[Event "Old"]\n\n1. d4 d5 *\n');
    await tester.pumpAndSettle();
    expect(find.text('Classical (restored)'), findsOneWidget);
    expect(opened.map((chapter) => chapter.repertoire), [
      'Classical (restored)',
    ]);
  });

  testWidgets('what is due is on a repertoire, and on its chapters', (
    tester,
  ) async {
    await show(tester, due: (chapter) => chapter.name == 'Main' ? 2 : 0);
    expect(find.text('2 due'), findsOneWidget);
    await expand(tester);
    expect(find.text('2 due'), findsNWidgets(2));
    expect(
      find.ancestor(
        of: find.text('2 due'),
        matching: find.widgetWithText(ListRow, 'Main'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a repertoire is renamed from its row', (tester) async {
    await show(tester);
    await menu(tester, 0, 'Rename…');
    await tester.enterText(find.byType(TextField).last, "King's Indian");
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    expect(fixture.textAt("/repertoires/King's Indian/Main.pgn"), isNotNull);
    expect(fixture.textAt('/repertoires/KID/Main.pgn'), isNull);
    expect(find.byType(StatusBar), findsNothing);
  });

  testWidgets('a repertoire renamed to its own name is left alone', (
    tester,
  ) async {
    await show(tester);
    await menu(tester, 0, 'Rename…');
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    expect(fixture.textAt('/repertoires/KID/Main.pgn'), isNotNull);
    expect(find.byType(StatusBar), findsNothing, reason: 'nothing to say');
  });

  testWidgets('a chapter renamed to its own name is left alone', (
    tester,
  ) async {
    await show(tester);
    await expand(tester);
    await menu(tester, 2, 'Rename…');
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();

    expect(fixture.textAt('/repertoires/KID/Main.pgn'), isNotNull);
    expect(find.byType(StatusBar), findsNothing, reason: 'nothing to say');
  });

  testWidgets('deleting a chapter is confirmed first', (tester) async {
    await show(tester);
    await expand(tester);
    await menu(tester, 2, 'Delete…');
    expect(find.text('Delete chapter “Main”?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fixture.textAt('/repertoires/KID/Main.pgn'), isNotNull);

    await menu(tester, 2, 'Delete…');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(fixture.textAt('/repertoires/KID/Main.pgn'), isNull);
    expect(fixture.textAt('/repertoires/KID/Classical.pgn'), isNotNull);
  });
}
