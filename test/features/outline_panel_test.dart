import 'dart:async';

// The outline column itself: what a user sees in it and what their clicks
// do. The owners are scripted, so no file is read or written.
import 'package:chess_auto_prep/chess/pgn/chapter_heading.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart' show NodePath;
import 'package:chess_auto_prep/features/library/chapter_outline.dart';
import 'package:chess_auto_prep/features/library/outline_panel.dart';
import 'package:chess_auto_prep/features/library/outline_rows.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart'
    show IoFailure, Opened;
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/library_fixture.dart';
import '../support/menus.dart';
import '../support/scripted_files.dart';
import '../support/scripted_store.dart';

const twoLines = '''
// Book
// Color: White

[Event "Queen's"]
[Result "*"]

1. d4 d5 2. c4 e6 *

[Event "Indian"]
[Result "*"]

1. d4 Nf6 *
''';

void main() {
  late LibraryFixture fixture;
  late ChapterOutline outline;
  late List<ChapterRef> opened;
  final main = ref('KID', 'Main');
  int? Function(ChapterRef chapter)? due;
  ValueChanged<ChapterRef>? host;
  setUp(() {
    due = null;
    host = null;
  });

  Future<void> show(WidgetTester tester, {String text = twoLines}) async {
    fixture = await openLibrary(
      [
        folder('KID', ['Main', 'Sidelines']),
      ],
      text: text,
      open: main,
    );
    outline = ChapterOutline(
      library: fixture.library,
      session: fixture.session,
      debounce: Duration.zero,
    );
    opened = [];
    addTearDown(() {
      outline.dispose();
      fixture.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: listColumnWidth,
            child: OutlinePanel(
              outline: outline,
              library: fixture.library,
              session: fixture.session,
              onOpen: host ?? opened.add,
              dueIn: due,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// A line's row, the first or the last.
  Finder lineRow({bool first = false}) =>
      first ? find.byType(LineRow).first : find.byType(LineRow).last;

  testWidgets('a chapter that starts after some moves says so under its '
      'name, and a draft says Proposed', (tester) async {
    fixture = await openLibrary(
      [
        RepertoireFolder(
          name: 'KID',
          path: '/repertoires/KID',
          modified: DateTime.now(),
          chapters: [
            main,
            const ChapterRef(
              repertoire: 'KID',
              name: 'Gambit',
              path: '/repertoires/KID/Gambit.pgn',
              heading: ChapterHeading(
                rootMoves: ['e4', 'e5', 'f4'],
                draft: true,
              ),
            ),
          ],
        ),
      ],
      text: twoLines,
      open: main,
    );
    outline = ChapterOutline(
      library: fixture.library,
      session: fixture.session,
      debounce: Duration.zero,
    );
    addTearDown(() {
      outline.dispose();
      fixture.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: listColumnWidth,
            child: OutlinePanel(
              outline: outline,
              library: fixture.library,
              session: fixture.session,
              onOpen: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1.e4 e5 2.f4'), findsOneWidget);
    expect(find.text('Proposed'), findsOneWidget);
    expect(
      tester
          .getSize(
            find
                .ancestor(
                  of: find.text('Gambit'),
                  matching: find.byType(InkWell),
                )
                .first,
          )
          .height,
      outlineRowHeight + outlineRootHeight,
    );
  });

  testWidgets('rooted chapter rows grow with text and reveal their full name', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const name = "King's Indian Defence — Classical main line with 9.Ne1";
    const chapter = ChapterRef(
      repertoire: 'KID',
      name: name,
      path: '/repertoires/KID/long.pgn',
      heading: ChapterHeading(rootMoves: ['d4', 'Nf6', 'c4', 'g6']),
    );
    ChapterRef? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: listColumnWidth,
              child: ChapterRow(
                chapter: const OutlineChapter(
                  ref: chapter,
                  open: true,
                  start: '1.d4 Nf6 2.c4 g6',
                ),
                onOpen: (ref) => picked = ref,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final row = tester.getRect(find.byType(ChapterRow));
    final root = tester.getRect(find.text(chapter.heading.rootText));
    expect(row.bottom, greaterThanOrEqualTo(root.bottom));
    expect(row.height, greaterThan(outlineRowHeight + outlineRootHeight));
    await tester.longPress(find.text(name));
    await tester.pumpAndSettle();
    expect(find.text(name), findsNWidgets(2));
    await tester.tap(find.byType(ChapterRow));
    expect(picked, chapter);
  });

  testWidgets('line names and moves are available beyond a compact rail', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const name = "Queen's Gambit Declined — exchange variation development";
    await show(tester, text: twoLines.replaceFirst("Queen's", name));
    final line = find.ancestor(
      of: find.text(name),
      matching: find.byType(LineRow),
    );
    expect(line, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.longPress(find.text(name));
    await tester.pumpAndSettle();
    expect(find.text('$name\n1.d4 d5 2.c4 e6'), findsOneWidget);
  });

  testWidgets('its menu moves a line to a chapter picked by name', (
    tester,
  ) async {
    await show(tester);
    await openRowMenu(tester, lineRow());
    await tester.tap(find.text('Move to chapter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sidelines').last);
    await tester.pumpAndSettle();
    await fixture.saver.flush();
    expect(
      fixture.textAt('/repertoires/KID/Main.pgn'),
      isNot(contains('Indian')),
    );
    expect(
      fixture.textAt('/repertoires/KID/Sidelines.pgn'),
      contains('[Event "Indian"]'),
    );
  });

  testWidgets('a line move that keeps failing can be discarded', (
    tester,
  ) async {
    await show(tester);
    fixture.store.saves.add(const IoFailure('read-only disk'));
    await openRowMenu(tester, lineRow());
    await tester.tap(find.text('Move to chapter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sidelines').last);
    await tester.pumpAndSettle();
    expect(find.text('Retry save'), findsOneWidget);

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Retry save'), findsNothing);
    expect(fixture.library.hasPendingLineMove, isFalse);
  });

  testWidgets('its menu moves a line to a new chapter named there', (
    tester,
  ) async {
    await show(tester);
    await openRowMenu(tester, lineRow());
    await tester.tap(find.text('Move to chapter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New chapter'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Indian');
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    await fixture.saver.flush();
    expect(
      fixture.textAt('/repertoires/KID/Main.pgn'),
      isNot(contains('Indian"]')),
    );
    expect(
      fixture.textAt('/repertoires/KID/Indian.pgn'),
      contains('1. d4 Nf6 *'),
    );
  });

  testWidgets('a name no file can have makes no chapter for the line', (
    tester,
  ) async {
    await show(tester);
    final before = {...fixture.store.documents.keys};
    await openRowMenu(tester, lineRow());
    await tester.tap(find.text('Move to chapter'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Najdorf/Poisoned');
    await tester.pumpAndSettle();
    await tester.tap(find.text('New chapter “Najdorf/Poisoned”'));
    await tester.pumpAndSettle();
    await fixture.saver.flush();
    expect(fixture.store.documents.keys.toSet(), before);
    expect(
      fixture.textAt('/repertoires/KID/Main.pgn'),
      contains('[Event "Indian"]'),
    );
  });

  testWidgets('At this position lists only the lines through the board', (
    tester,
  ) async {
    await show(tester);
    fixture.session.cursor.goTo(outline.lines.first.at);
    await tester.tap(
      find.byTooltip('Show only lines through the board position'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Indian'), findsNothing);
    expect(find.text("Queen's"), findsOneWidget);
    fixture.session.cursor.toStart();
    await tester.pumpAndSettle();
    expect(find.text('Indian'), findsOneWidget);
    expect(find.text("Queen's"), findsOneWidget);
    await tester.tap(find.byTooltip('Show every line'));
    await tester.pumpAndSettle();
    expect(find.text('Indian'), findsOneWidget);
  });

  group('typing over a name', () {
    Future<void> doubleClick(WidgetTester tester, Finder what) async {
      await tester.tap(what);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    final field = find.descendant(
      of: find.byType(ListRow),
      matching: find.byType(TextField),
    );

    testWidgets('a double click on a line edits it where it stands', (
      tester,
    ) async {
      await show(tester);
      await doubleClick(tester, find.text('Indian'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(fixture.session.cursor.currentMove?.san, 'Nf6', reason: 'gone to');
      expect(tester.widget<TextField>(field).controller!.text, 'Indian');
      await tester.enterText(field, 'Old Indian');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(find.text('Old Indian'), findsOneWidget);
    });

    testWidgets('Esc leaves the name, and a click elsewhere keeps what was '
        'typed', (tester) async {
      await show(tester);
      await doubleClick(tester, find.text('Indian'));
      await tester.enterText(field, 'Nonsense');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Indian'), findsOneWidget);

      await doubleClick(tester, find.text('Indian'));
      await tester.enterText(field, 'Old Indian');
      await tester.tap(find.text("Queen's"));
      await tester.pumpAndSettle();
      expect(find.text('Old Indian'), findsOneWidget);
    });

    testWidgets('a chapter not open is renamed where it was clicked, though '
        'its opening moves the rows', (tester) async {
      host = (ref) => unawaited(fixture.session.open(ref));
      await show(tester);
      final row = find.widgetWithText(ChapterRow, 'Sidelines');
      final at = tester.getCenter(row);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.getRect(row).contains(at), isFalse);
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'Sidelines');
      expect(
        fixture.session.cursor.currentMove,
        isNull,
        reason: 'the line now under the pointer was not clicked',
      );
      await tester.enterText(field, 'Classical');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(fixture.textAt('/repertoires/KID/Classical.pgn'), isNotNull);
    });

    testWidgets('a name being typed stays through the rows moving', (
      tester,
    ) async {
      await show(tester);
      await doubleClick(tester, find.text('Sidelines'));
      await tester.enterText(field, 'Classical');
      await fixture.session.open(ref('KID', 'Sidelines'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'Classical');
    });

    testWidgets('two slow clicks only go to the line', (tester) async {
      await show(tester);
      await tester.tap(find.text('Indian'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Indian'));
      await tester.pumpAndSettle();
      expect(field, findsNothing);
    });

    testWidgets('the open chapter is renamed the same way, and a name no '
        'file can have stays in the field', (tester) async {
      await show(tester);
      await doubleClick(tester, find.text('Main'));
      await tester.enterText(field, 'a/b');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      await tester.enterText(field, 'Classical');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(fixture.textAt('/repertoires/KID/Classical.pgn'), isNotNull);
    });
  });

  group('the order of the chapters', () {
    List<String> names(WidgetTester tester) => [
      for (final row in tester.widgetList<ChapterRow>(find.byType(ChapterRow)))
        row.chapter.name,
    ];

    testWidgets('is changed by dragging one, to where the line shows', (
      tester,
    ) async {
      await show(tester);
      expect(names(tester), ['Main', 'Sidelines']);
      final onto = tester.getRect(find.byType(ChapterRow).first);
      final drag = await tester.startGesture(
        tester.getCenter(find.text('Sidelines')),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(0, -20));
      await drag.moveTo(onto.topCenter + const Offset(0, 4));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(names(tester), ['Sidelines', 'Main']);
      expect(fixture.session.source, main, reason: 'and it stays open');
    });

    testWidgets('is changed from the right-click menu, as far as it goes', (
      tester,
    ) async {
      await show(tester);
      await openRowMenu(tester, find.text('Main'));
      expect(
        tester
            .widget<MenuItemButton>(
              find.widgetWithText(MenuItemButton, 'Move up'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Move down'));
      await tester.pumpAndSettle();
      expect(names(tester), ['Sidelines', 'Main']);
    });
  });

  testWidgets('a line dragged onto another chapter moves there', (
    tester,
  ) async {
    await show(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Indian')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(tester.getCenter(find.text('Sidelines')));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();
    await fixture.saver.flush();
    expect(
      fixture.textAt('/repertoires/KID/Main.pgn'),
      isNot(contains('Indian')),
    );
    expect(
      fixture.textAt('/repertoires/KID/Sidelines.pgn'),
      contains('[Event "Indian"]'),
    );
  });

  testWidgets('a line dragged onto another line folds into it', (tester) async {
    await show(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Indian')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(tester.getCenter(find.text("Queen's")));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();
    await fixture.saver.flush();
    expect(
      fixture.textAt('/repertoires/KID/Main.pgn'),
      contains('1. d4 d5 (1... Nf6) 2. c4 e6 *'),
    );
  });

  testWidgets('shows the chapters and the open chapter’s lines', (
    tester,
  ) async {
    await show(tester);

    expect(find.text('Main'), findsOneWidget);
    expect(find.text('Sidelines'), findsOneWidget);
    expect(find.byTooltip('Main\n2 lines'), findsOneWidget);
    expect(find.text("Queen's"), findsOneWidget);
    expect(find.text('Indian'), findsOneWidget);
    // The moves of a line with a name of its own are on hover.
    expect(find.textContaining('1...Nf6'), findsNothing);
    expect(find.byTooltip('Indian\n…1...Nf6'), findsOneWidget);
  });

  testWidgets('a chapter says how many of its lines are due', (tester) async {
    due = (chapter) => chapter == main ? 1 : 0;
    await show(tester);
    expect(find.text('1 due'), findsOneWidget);
  });

  testWidgets('a long name keeps the ending that tells it from the next', (
    tester,
  ) async {
    const long = '4.Nf3 d6 5.Bc4 Nf6 6.d3 Be7 7.O-O O-O 8.Re1';
    await show(
      tester,
      text:
          '[Event "$long #7"]\n\n1. e4 *\n\n'
          '[Event "$long #8"]\n\n1. d4 *\n',
    );
    final panel = tester.getRect(find.byType(OutlinePanel));
    for (final ending in [' #7', ' #8']) {
      final shown = tester.getRect(find.text(ending));
      expect(shown.right, lessThanOrEqualTo(panel.right - Space.m));
      expect(shown.width, greaterThan(10));
    }
  });

  testWidgets('clicking a chapter asks the host to open it', (tester) async {
    await show(tester);

    await tester.tap(find.text('Sidelines'));

    expect(opened.single.name, 'Sidelines');
  });

  testWidgets('clicking a line puts the cursor on its last move', (
    tester,
  ) async {
    await show(tester);

    await tester.tap(find.text('Indian'));
    await tester.pump();

    expect(fixture.session.cursor.currentMove!.san, 'Nf6');
  });

  testWidgets('renaming a line from its menu writes the new name', (
    tester,
  ) async {
    await show(tester);

    await openRowMenu(tester, lineRow(first: true));
    await tester.tap(find.text('Rename line'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Exchange');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();

    expect(find.text('Exchange'), findsOneWidget);
    expect(fixture.textAt(main.path), contains('[Event "Exchange"]'));
  });

  testWidgets('deleting a line says nothing and undo puts it back', (
    tester,
  ) async {
    await show(tester);

    await openRowMenu(tester, lineRow());
    await tester.tap(find.text('Delete line'));
    await tester.pumpAndSettle();

    expect(find.text('Indian'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);

    await fixture.session.undo();
    await tester.pumpAndSettle();

    expect(find.text('Indian'), findsOneWidget);
    expect(fixture.textAt(main.path), twoLines);
  });

  testWidgets('lines picked with Ctrl are forgotten once a line above them '
      'is deleted', (tester) async {
    await show(
      tester,
      text: '$twoLines\n[Event "Slav"]\n[Result "*"]\n\n1. d4 d5 2. c4 c6 *\n',
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('Indian'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    bool anyPicked() => tester
        .widgetList<LineRow>(find.byType(LineRow))
        .any((row) => row.selected);
    expect(anyPicked(), isTrue);

    await openRowMenu(tester, lineRow(first: true));
    await tester.tap(find.text('Delete line'));
    await tester.pumpAndSettle();

    expect(find.text('Queen\'s'), findsNothing);
    expect(
      anyPicked(),
      isFalse,
      reason: 'game 1 is now the Slav, and nobody picked it',
    );
  });

  testWidgets('lines picked with Ctrl stay picked through a comment, and go '
      'once a line is deleted', (tester) async {
    await show(
      tester,
      text: '$twoLines\n[Event "Slav"]\n[Result "*"]\n\n1. d4 d5 2. c4 c6 *\n',
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('Indian'));
    await tester.tap(find.text('Slav'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    Iterable<LineRow> rows() =>
        tester.widgetList<LineRow>(find.byType(LineRow));
    Set<String> picked() => {
      for (final row in rows())
        if (row.selected) row.line.name,
    };
    expect(picked(), {'Indian', 'Slav'});

    fixture.session.setComment(NodePath.of(const [0]), 'Queen pawn.');
    await tester.pumpAndSettle();

    expect(picked(), {'Indian', 'Slav'});
    final dragged = rows().firstWhere((row) => row.line.name == 'Slav').drag;
    expect(dragged!.games, {1, 2});

    deleteLine(fixture.session, 0);
    await tester.pumpAndSettle();

    expect(find.text('Queen\'s'), findsNothing);
    expect(picked(), isEmpty);
  });

  group('lines picked with Ctrl below the first, among headers all alike,', () {
    // The first game carries the chapter's `//` block, so only the games
    // after it have nothing in their headers to tell them apart.
    String alike(List<String> lines) => [
      '// Book\n// Color: White\n',
      for (final moves in lines) '[Event "Line"]\n[Result "*"]\n\n$moves *\n',
    ].join('\n');
    Iterable<LineRow> rows(WidgetTester tester) =>
        tester.widgetList<LineRow>(find.byType(LineRow));
    Set<int> picked(WidgetTester tester) => {
      for (final row in rows(tester))
        if (row.selected) row.line.game,
    };
    Future<void> pick(WidgetTester tester, int row) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.byType(LineRow).at(row));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('go when a deleted line is put back above them', (
      tester,
    ) async {
      await show(tester, text: alike(['1. e4 e5', '1. d4 d5', '1. d4 Nf6']));
      deleteLine(fixture.session, 1);
      await tester.pumpAndSettle();
      await pick(tester, 1);
      expect(picked(tester), {1});

      await fixture.session.undo();
      await tester.pumpAndSettle();

      expect(rows(tester).elementAt(1).line.moves, contains('d5'));
      expect(
        picked(tester),
        isEmpty,
        reason: 'game 1 is the line put back, and nobody picked it',
      );
    });

    testWidgets('go when the file comes back with its lines in another '
        'order', (tester) async {
      await show(tester, text: alike(['1. e4 e5', '1. d4 d5', '1. d4 Nf6']));
      await pick(tester, 1);
      expect(picked(tester), {1});

      // Another program put the last two lines the other way round; their
      // headers say nothing of it.
      final swapped = alike(['1. e4 e5', '1. d4 Nf6', '1. d4 d5']);
      fixture.store.documents[main] = Opened(
        swapped,
        scriptedRevision(swapped),
      );
      await fixture.session.reloadFromDisk();
      await tester.pumpAndSettle();

      expect(rows(tester).elementAt(1).line.moves, contains('Nf6'));
      expect(picked(tester), isEmpty, reason: 'game 1 is now the Nf6 line');
    });
  });

  testWidgets('a delete that was refused leaves the line', (tester) async {
    await show(tester);
    fixture.store.documents[main] = Opened(
      twoLines,
      scriptedRevision(twoLines),
      readOnly: 'it is not UTF-8',
    );
    await fixture.session.open(main);
    await tester.pumpAndSettle();

    await openRowMenu(tester, lineRow());
    await tester.tap(find.text('Delete line'));
    await tester.pumpAndSettle();

    expect(find.text('Indian'), findsOneWidget);
  });

  testWidgets('the search narrows the rows and says when nothing matches', (
    tester,
  ) async {
    await show(tester);

    await tester.enterText(find.byType(TextField), 'indian');
    await tester.pumpAndSettle();
    expect(find.text("Queen's"), findsNothing);
    expect(find.text('Indian'), findsNWidgets(2));

    await tester.enterText(find.byType(TextField), 'benoni');
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches "benoni".'), findsOneWidget);
  });

  testWidgets('a chapter with no lines says so', (tester) async {
    await show(tester, text: '// Book\n// Color: White\n\n');

    expect(find.text('No lines yet.'), findsOneWidget);
  });

  testWidgets('a new chapter can be made from the column', (tester) async {
    await show(tester);

    await tester.tap(find.byTooltip('New chapter'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Chapter name'),
      'Advance',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    expect(fixture.textAt('/repertoires/KID/Advance.pgn'), isNotNull);
    expect(opened.map((chapter) => chapter.path), [
      '/repertoires/KID/Advance.pgn',
    ], reason: 'the new chapter opens, so the next move goes into it');
  });

  group('chapters in chapters', () {
    const start = ['e4', 'e5', 'Nf3', 'Nc6', 'Bb5', 'Nge7'];
    ChapterRef at(String path, List<String> moves) => ChapterRef.at(
      '/repertoires/Ruy/$path.pgn',
      heading: ChapterHeading(rootMoves: moves),
    );
    final cozio = at('Cozio', start);
    final d4 = at('Cozio/4. d4', [...start, 'd4']);
    final c3 = at('Cozio/Quiet lines', [...start, 'c3']);

    Future<void> showNested(WidgetTester tester) async {
      fixture = await openLibrary(
        [
          RepertoireFolder(
            name: 'Ruy',
            path: '/repertoires/Ruy',
            modified: DateTime.now(),
            chapters: [cozio, d4, c3, at('Berlin', const [])],
          ),
        ],
        text: '// Root: 1. e4 e5 2. Nf3 Nc6 3. Bb5 Nge7\n\n',
        open: cozio,
      );
      outline = ChapterOutline(
        library: fixture.library,
        session: fixture.session,
        debounce: Duration.zero,
      );
      opened = [];
      addTearDown(() {
        outline.dispose();
        fixture.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: listColumnWidth,
                child: OutlinePanel(
                  outline: outline,
                  library: fixture.library,
                  session: fixture.session,
                  onOpen: opened.add,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('stand in from the one they are in, and say only the moves '
        'past its start', (tester) async {
      await showNested(tester);
      final outer = tester.getTopLeft(find.text('Cozio')).dx;
      expect(tester.getTopLeft(find.text('4. d4')).dx, greaterThan(outer));
      expect(tester.getTopLeft(find.text('Berlin')).dx, outer);
      expect(find.text('1.e4 e5 2.Nf3 Nc6 3.Bb5 Nge7'), findsOneWidget);
      expect(find.text('4.c3'), findsOneWidget);
      // Its name says it.
      expect(find.text('4.d4'), findsNothing);
      // A chapter that holds others misses no lines.
      expect(find.text('No lines yet.'), findsNothing);
    });

    testWidgets('say they have no lines as far in as the lines would be', (
      tester,
    ) async {
      await showNested(tester);
      await fixture.session.open(d4);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('No lines yet.')).dx,
        greaterThan(tester.getTopLeft(find.text('4. d4')).dx),
      );
    });

    testWidgets('fold away, and come back for the one that opens', (
      tester,
    ) async {
      await showNested(tester);
      await tester.tap(find.byTooltip('Hide its chapters'));
      await tester.pumpAndSettle();
      expect(find.text('4. d4'), findsNothing);
      expect(find.text('Berlin'), findsOneWidget);
      await fixture.session.open(d4);
      await tester.pumpAndSettle();
      expect(find.text('4. d4'), findsOneWidget);
    });

    testWidgets('are made from a right click on the chapter', (tester) async {
      await showNested(tester);
      await chooseFromRow(tester, find.text('Cozio'), 'New chapter inside');
      expect(find.text('New chapter in Cozio'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'After the moves'),
        '1. e4 e5 2. Nf3 Nc6 3. Bb5 Nge7 4. Nc3',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(opened.single.path, '/repertoires/Ruy/Cozio/4. Nc3.pgn');
      expect(
        fixture.textAt('/repertoires/Ruy/Cozio/4. Nc3.pgn'),
        contains('// Root: 1. e4 e5 2. Nf3 Nc6 3. Bb5 Nge7 4. Nc3\n'),
      );
    });

    testWidgets('dropped on the middle of a chapter go into it, on its edge '
        'beside it', (tester) async {
      await showNested(tester);
      Future<void> drag(String name, String onto, double down) async {
        final row = find.ancestor(
          of: find.text(onto),
          matching: find.byType(ListRow),
        );
        final box = tester.getRect(row);
        final held = await tester.startGesture(
          tester.getCenter(find.text(name)),
        );
        await held.moveBy(const Offset(0, 20));
        await held.moveTo(Offset(box.center.dx, box.top + box.height * down));
        await tester.pump();
        await held.up();
        await tester.pumpAndSettle();
      }

      await drag('Berlin', 'Cozio', 0.5);
      expect(fixture.textAt('/repertoires/Ruy/Cozio/Berlin.pgn'), isNotNull);
      expect(fixture.textAt('/repertoires/Ruy/Berlin.pgn'), isNull);

      await drag('4. d4', 'Cozio', 0.05);
      expect(fixture.textAt('/repertoires/Ruy/4. d4.pgn'), isNotNull);
    });
  });
}
