// What the window's menus do for the mode on screen: a copy kept
// beside a file this app may write and in the collections folder for one it
// may not, and said either way; the Train tab's gear showing the Training
// settings alone; and what is in each menu
// of each mode, none too long for the window.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/game_review.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/settings/setting_rows.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:chess_auto_prep/workspace/workspace_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/repertoire_sides.dart';
import '../support/scripted_engine.dart';
import '../support/scripted_store.dart';
import '../support/study_fixture.dart';
import '../support/viewer_fixture.dart';
import '../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  /// File ▸ Save a copy…, named [name].
  Future<void> saveCopy(WidgetTester tester, String name) async {
    await chooseAction(tester, TopMenu.file, 'Save a copy');
    await tester.enterText(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      name,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save a copy'));
    await tester.pumpAndSettle();
  }

  Iterable<String> paths() => w.store.documents.keys.map((ref) => ref.path);

  testWidgets('a copy of a chapter goes beside it, and is said', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await saveCopy(tester, 'Spare');
    expect(paths(), contains('/repertoires/KID/Spare.pgn'));
    expect(w.requests.status.text, isNotNull);
    expect(w.requests.status.isProblem, isFalse);
  });

  testWidgets('a copy of a file it may not write goes in the collections', (
    tester,
  ) async {
    final ref = collectionRef('outside');
    w.store.documents[ref] = Opened(
      threeGameFile,
      scriptedRevision(threeGameFile),
      readOnly: 'outside Documents',
    );
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.repertoires);
    await w.requests.open(ref);
    await tester.pumpAndSettle();
    expect(w.session.readOnly, isNotNull);
    await saveCopy(tester, 'Spare');
    final collections = w.parts.documents.viewer.collections;
    expect(paths(), contains('$collections/Spare.pgn'));
  });

  testWidgets('a review written into the open file while the copy is named '
      'still gives a copy, with the review in it', (tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await chooseAction(tester, TopMenu.file, 'Save a copy');
    await tester.enterText(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      'Spare',
    );
    // A review of every game writes each into the file as it ends, and it
    // goes on while the dialog is up.
    expect(
      w.session.apply(
        (now) =>
            annotateGame(now, const [ReviewValue(15, '0.15', [])], game: 1),
      ),
      isNull,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save a copy'));
    await tester.pumpAndSettle();
    final copy = w.store.documents.entries
        .where((e) => e.key.path == '/repertoires/KID/Spare.pgn')
        .firstOrNull
        ?.value;
    expect(copy, isA<Opened>());
    expect((copy! as Opened).text, contains('[%eval 0.15]'));
  });

  testWidgets('a pending copy cannot write a newly opened chapter', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await chooseAction(tester, TopMenu.file, 'Save a copy');
    await tester.enterText(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      'KID notes',
    );
    await w.requests.open(benkoMain);
    expect(w.session.source, benkoMain);
    await tester.tap(find.widgetWithText(FilledButton, 'Save a copy'));
    await tester.pumpAndSettle();
    expect(paths(), isNot(contains('/repertoires/benko/KID notes.pgn')));
  });

  testWidgets('cancelling Discard keeps both games’ edits '
      'and undo history', (tester) async {
    final ref = collectionRef('games');
    w.store.documents[ref] = Opened(
      threeGameFile,
      scriptedRevision(threeGameFile),
    );
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.pgnViewer);
    await w.requests.openFile(ref, game: 0);
    await tester.pumpAndSettle();

    final session = w.session;
    final move = NodePath.of([0]);
    session.setComment(move, 'First game note');
    w.viewer.showGame(1);
    session.setComment(move, 'Second game note');
    await tester.pumpAndSettle();
    expect(session.hasHeldEdits, isTrue);

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(session.hasHeldEdits, isTrue);
    final cancel = find.widgetWithText(TextButton, 'Cancel');
    expect(cancel, findsOneWidget);
    await tester.tap(cancel);
    await tester.pumpAndSettle();

    expect(session.chapter!.lines[0].text, contains('First game note'));
    expect(session.chapter!.lines[1].text, contains('Second game note'));
    await session.undo();
    expect(session.chapter!.lines[0].text, contains('First game note'));
    expect(session.chapter!.lines[1].text, isNot(contains('Second game note')));
    await session.undo();
    expect(session.chapter!.lines[0].text, isNot(contains('First game note')));
    expect(session.hasHeldEdits, isFalse);
  });

  testWidgets("the Train tab's gear shows the Training settings alone", (
    tester,
  ) async {
    w.dispose();
    w = WindowFixture(
      settingRows: () => const [
        SettingGroup('Look', []),
        SettingGroup('Training', []),
      ],
    );
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    w.requests.toTrain();
    await tester.pumpAndSettle();
    if (find.byTooltip('Training options').evaluate().isEmpty) {
      await tester.tap(find.text('Train'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Training options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Training settings'));
    await tester.pumpAndSettle();
    expect(find.text('Training'), findsWidgets);
    expect(find.text('Look'), findsNothing);
  });

  Future<ChapterRef> openWithHeldMove(WidgetTester tester) async {
    final ref = collectionRef('games');
    w.store.documents[ref] = Opened(
      threeGameFile,
      scriptedRevision(threeGameFile),
    );
    await w.pumpShell(tester);
    await w.requests.openFile(ref);
    await tester.pumpAndSettle();
    tester.widget<BoardView>(find.byType(BoardView)).onMove('b2b3');
    await tester.pumpAndSettle();
    return ref;
  }

  testWidgets('editing the scratch board keeps the source PGN in Read '
      'with its move unsaved', (tester) async {
    final ref = await openWithHeldMove(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(w.parts.workspace.inspection!.active, isTrue);
    expect(w.session.hasHeldEdits, isTrue);

    await chooseAction(tester, TopMenu.board, 'Edit moves');
    await w.saver.flush();
    expect((w.store.documents[ref] as Opened).text, threeGameFile);
    expect(w.session.hasHeldEdits, isTrue);
    expect(find.text('Done'), findsOneWidget);

    await tester.tap(find.byTooltip('Close Analysis').last);
    await tester.pumpAndSettle();
    final readEdit = tester.widget<SegmentedButton<CardSide>>(
      find.byType(SegmentedButton<CardSide>),
    );
    expect(readEdit.selected, {CardSide.read});
  });

  /// Every menu on the row, by its name, with the rows it holds.
  Future<Map<String, List<String>>> menus(WidgetTester tester) async {
    final found = <String, List<String>>{};
    for (final menu in TopMenu.values) {
      if (find.byKey(ValueKey(menu)).evaluate().isEmpty) continue;
      await openMenu(tester, menu);
      final rows = find.byType(MenuItemButton);
      found[menu.label] = [
        for (final row in rows.evaluate())
          ((row.widget as MenuItemButton).child! as Text).data!,
      ];
      final where = '${w.requests.mode.label} ▸ ${menu.label}';
      expect(found[menu.label], isNotEmpty, reason: where);
      expect(found[menu.label]!.length, lessThanOrEqualTo(8), reason: where);
      expect(
        Scrollable.of(tester.element(rows.last)).position.maxScrollExtent,
        0,
        reason: '$where scrolls',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(rows, findsNothing, reason: where);
    }
    return found;
  }

  for (final (window, scale) in [
    (const Size(1280, 720), 1.0),
    (const Size(1440, 900), 1.5),
  ]) {
    testWidgets('in every mode each menu has something in it and is seen '
        'whole, $window at ${scale}x', (tester) async {
      await tester.runAsync(loadAppFonts);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final study = studyRef('Endgames');
      w.store.documents[study] = Opened(
        twoChapterStudy,
        scriptedRevision(twoChapterStudy),
      );
      await w.pumpShell(tester);
      await tester.binding.setSurfaceSize(window);
      final names = <Mode, List<String>>{};
      for (final mode in Mode.values) {
        w.requests.switchTo(mode);
        await tester.pumpAndSettle();
        names[mode] = [...(await menus(tester)).keys];
      }
      expect(names, {
        Mode.repertoires: ['File', 'Board', 'Repertoire', 'View'],
        Mode.pgnViewer: ['File', 'Board', 'Game', 'View'],
        Mode.study: ['File', 'Board', 'Study', 'View'],
        Mode.players: ['File', 'View'],
        Mode.myGames: ['File', 'Board', 'View'],
        // Empty here, so there is no board on it.
        Mode.databases: ['File', 'View'],
        Mode.engineTournament: ['View'],
        Mode.bughouse: ['File', 'Board', 'View'],
      });

      // With a document open, which adds what is done to one.
      await w.requests.open(kidMain);
      await tester.pumpAndSettle();
      await menus(tester);
      await w.requests.openStudy(study);
      await tester.pumpAndSettle();
      final ofStudy = await menus(tester);
      expect(ofStudy['File'], [
        'New study',
        'Open PGN file',
        'Import chapters',
        'Export study PGN',
        'Copy study PGN',
        'Deleted studies',
        'Open in PGN Viewer',
      ]);
      expect(ofStudy['Study'], [
        'Analyze game',
        'Rename',
        'PGN tags',
        'Set starting position',
        'Face Black',
        'Move chapter',
        'Clear chapter',
        'Delete',
      ]);
      await w.requests.readInViewer(study, game: 0);
      await tester.pumpAndSettle();
      expect((await menus(tester))['File'], [
        'Open PGN file',
        'Export games',
        'Add games to study',
        'Open in Study',
        'Close file',
      ]);
    });
  }

  testWidgets('the Analysis tab keeps the mode’s File menu, has a Board menu '
      'of its own and puts the rest away', (tester) async {
    await openWithHeldMove(tester);
    final before = await menus(tester);
    expect(before.keys, contains('Game'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(w.parts.workspace.inspection!.active, isTrue);
    final now = await menus(tester);
    expect(now.keys, ['File', 'Board', 'View']);
    expect(now['File'], before['File']);
    expect(now['Board'], contains('Edit moves'));
  });

  testWidgets('the Analysis tab in Repertoires: Ctrl+V is its Board menu’s '
      'alone, and the board out of sight is not offered to be saved', (
    tester,
  ) async {
    await w.pumpShell(tester);
    expect(w.session.isScratch, isTrue);
    expect((await menus(tester))['File'], contains('Save to repertoire'));
    for (final chapter in [false, true]) {
      if (chapter) await w.requests.open(kidMain);
      await tester.pumpAndSettle();
      tester
          .widget<WorkspaceView>(find.byType(WorkspaceView))
          .layout!
          .open(0, WorkspaceTab.analysis);
      await tester.pumpAndSettle();
      expect(w.parts.workspace.inspection!.active, isTrue);
      expect(
        (await menus(tester))['File'],
        isNot(contains('Save to repertoire')),
      );
      await openMenu(tester, TopMenu.file);
      expect(find.text('Paste PGN as repertoire'), findsOneWidget);
      expect(find.text('Ctrl+V'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await openMenu(tester, TopMenu.board);
      expect(find.text('Ctrl+V'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('the engine turned on from a `+` is turned off from it', (
    tester,
  ) async {
    w.dispose();
    w = WindowFixture(
      launchEngine: ({required cores, required memoryMb}) async =>
          Started(ScriptedEngine()),
    );
    await openWithHeldMove(tester);
    await openTool(tester, 'Engine on');
    expect(w.analysis.enabled, isTrue);
    await openTool(tester, 'Engine off');
    expect(w.analysis.enabled, isFalse);
  });

  testWidgets('Undo is in the Board menu whether the strip that has it is out '
      'or not', (tester) async {
    await openWithHeldMove(tester);
    expect((await menus(tester))['Board'], contains('Undo'));
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect((await menus(tester))['Board'], contains('Undo'));
    expect(find.byTooltip('Undo (Ctrl+Z)'), findsOneWidget);
  });

  testWidgets('My games with only the game’s tab open can bring the others '
      'back', (tester) async {
    await w.pumpShell(tester);
    w.requests.switchTo(Mode.myGames);
    await tester.pumpAndSettle();
    final layout = tester
        .widget<WorkspaceView>(find.byType(WorkspaceView))
        .layout!;
    for (final tab in [...layout.tabs.open]) {
      if (tab != WorkspaceTab.moves) layout.tabs.close(tab);
    }
    await tester.pumpAndSettle();
    await openTool(tester, 'Book');
    expect(layout.isOpen(WorkspaceTab.book), isTrue);
  });
}
