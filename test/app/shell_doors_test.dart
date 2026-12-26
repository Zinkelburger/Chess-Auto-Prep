import 'package:chess_auto_prep/chess/pgn/chapter_heading.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/features/library/library_panel.dart';
import 'package:chess_auto_prep/features/pgn_viewer/pgn_viewer_panel.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/document_ref.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/pane_tabs.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer_pane.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_explorer.dart';
import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

/// The window's doors to a document from outside the lists: a file from the
/// desktop, the clipboard, a game the explorer lists.
void main() {
  final kid = kidMain;

  Finder inLibrary(Finder row) =>
      find.descendant(of: find.byType(LibraryPanel), matching: row);
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());
  Future<void> pump(WidgetTester tester) => w.pumpShell(tester);

  /// The window with a chapter open: while the analysis board is up, Ctrl+V
  /// pastes onto it instead of importing.
  Future<void> pumpWithChapter(WidgetTester tester) async {
    await pump(tester);
    await tester.tap(inLibrary(find.text('Main')).last);
    await tester.pumpAndSettle();
  }

  const pasted = '[Event "x"]\n[Result "*"]\n\n1. e4 e5 (1... c5) *\n';

  /// What the clipboard answers when the shell asks for text.
  void clipboardHolds(WidgetTester tester, String? text) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.getData' => text == null ? null : {'text': text},
        'Clipboard.hasStrings' => {'value': text != null},
        _ => null,
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

  Future<void> pressCtrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('Repertoires offers Open PGN file and Paste PGN, the viewer '
      'Open and Close file', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    expect(find.text('Open PGN file…'), findsOneWidget);
    expect(find.text('Paste PGN as repertoire'), findsOneWidget);
    expect(find.text('Paste PGN or FEN'), findsOneWidget);
    expect(find.text('Edit position…'), findsOneWidget);
    expect(find.text('Ctrl+V'), findsOneWidget);
    expect(find.text('Close file'), findsNothing);
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repertoires').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('PGN Viewer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    // The viewer's own empty list offers the file dialog too.
    expect(
      find.widgetWithText(MenuItemButton, 'Open PGN file…'),
      findsOneWidget,
    );
    expect(find.text('Paste PGN as repertoire'), findsNothing);
    expect(
      tester
          .widget<MenuItemButton>(
            find.widgetWithText(MenuItemButton, 'Close file'),
          )
          .onPressed,
      isNull,
      reason: 'no file is open to close',
    );
  });

  testWidgets('Ctrl+V in Repertoires makes a repertoire of the clipboard and '
      'opens it, asking which side it is for', (tester) async {
    await pumpWithChapter(tester);
    clipboardHolds(tester, pasted);
    await pressCtrl(tester, LogicalKeyboardKey.keyV);
    expect(w.session.source?.path, '/repertoires/Pasted repertoire/Main.pgn');
    expect(w.session.chapter?.gameCount, 2, reason: 'the variation is a line');
    expect(
      w.store.documents.keys.map((ref) => ref.path),
      contains('/repertoires/Pasted repertoire/Main.pgn'),
    );
    expect(find.text('Which side is Main for?'), findsOneWidget);
  });

  testWidgets('Paste PGN as repertoire in the Actions menu does the same', (
    tester,
  ) async {
    await pump(tester);
    clipboardHolds(tester, pasted);
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste PGN as repertoire'));
    await tester.pumpAndSettle();
    expect(w.session.source?.path, '/repertoires/Pasted repertoire/Main.pgn');
  });

  testWidgets('an empty clipboard says so and writes nothing', (tester) async {
    await pumpWithChapter(tester);
    clipboardHolds(tester, null);
    await pressCtrl(tester, LogicalKeyboardKey.keyV);
    expect(
      find.text('Nothing to paste: copy a PGN or FEN first.'),
      findsOneWidget,
    );
    expect(w.session.source, kid);
  });

  testWidgets('Ctrl+V on the analysis board puts the game on it, and Save to '
      'repertoire is offered', (tester) async {
    await pump(tester);
    clipboardHolds(tester, pasted);
    await pressCtrl(tester, LogicalKeyboardKey.keyV);
    expect(w.session.isScratch, isTrue);
    expect(w.session.cursor.currentMove?.san, 'e5');
    expect(w.store.creates, isEmpty);
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    expect(find.text('Save to repertoire…'), findsOneWidget);
    expect(find.text('Add game to study…'), findsNothing);
    expect(find.text('Paste PGN or FEN'), findsOneWidget);
  });

  testWidgets('Save to repertoire offers a new repertoire, which holds the '
      'board\'s line and opens', (tester) async {
    await pump(tester);
    clipboardHolds(tester, pasted);
    await pressCtrl(tester, LogicalKeyboardKey.keyV);
    expect(w.session.isScratch, isTrue);
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save to repertoire…'));
    await tester.tap(find.text('Save to repertoire…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New repertoire…').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Repertoire name'),
      'Italian',
    );
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(w.session.isScratch, isFalse);
    expect(w.session.source?.path, '/repertoires/Italian/Main.pgn');
    expect(
      w.session.chapter?.tree.children.first.san,
      'e4',
      reason: 'the line explored on the board came along',
    );
  });

  testWidgets('a name typed into Save to repertoire is a new repertoire by '
      'that name, with no second question', (tester) async {
    await pump(tester);
    clipboardHolds(tester, pasted);
    await pressCtrl(tester, LogicalKeyboardKey.keyV);
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save to repertoire…'));
    await tester.tap(find.text('Save to repertoire…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Italian',
    );
    await tester.pump();
    expect(find.textContaining('Nothing matches'), findsNothing);
    await tester.tap(find.text('New repertoire “Italian”'));
    await tester.pumpAndSettle();
    expect(find.text('Create repertoire'), findsNothing);
    expect(w.session.source?.path, '/repertoires/Italian/Main.pgn');
    expect(w.session.chapter?.tree.children.first.san, 'e4');
  });

  testWidgets('a draft on the board gives all its lines to the chapter it '
      'was made for in one step, and goes', (tester) async {
    const proposed =
        '// Color: Black\n// Draft\n\n'
        '[Event "A"]\n[Result "*"]\n'
        '[FEN "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"]\n'
        '[SetUp "1"]\n\n1... e5 2. Nf3 Nc6 *\n\n'
        '[Event "B"]\n[Result "*"]\n'
        '[FEN "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"]\n'
        '[SetUp "1"]\n\n1... e6 2. d4 d5 *\n';
    final draft = ChapterRef.at(
      '/repertoires/KID/Main (draft).pgn',
      heading: const ChapterHeading(draft: true),
    );
    w.store.documents[draft] = Opened(proposed, scriptedRevision(proposed));
    w.chapterFiles.listing = Repertoires([
      folder('benko', ['Main']),
      RepertoireFolder(
        name: 'KID',
        path: '/repertoires/KID',
        modified: DateTime(2026),
        chapters: [kid, draft],
      ),
    ]);
    await pump(tester);
    await w.library.refresh();
    await tester.tap(inLibrary(find.text('Main')).last);
    await tester.pumpAndSettle();
    final before = w.session.chapter!.lines.length;
    expect(find.textContaining('proposed'), findsNothing);
    await w.requests.readInRepertoires(draft, const ['e6']);
    await tester.pumpAndSettle();
    expect(w.session.source?.path, draft.path);
    // The menu has it on either tab, the Expectimax tab on its foot.
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, 'Add to Main'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Expectimax'));
    await tester.pumpAndSettle();
    expect(find.text('2 lines proposed'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Add to Main'));
    await tester.pumpAndSettle();
    expect(w.session.source, kid);
    expect(w.session.chapter?.lines.length, before + 2);
    expect(
      w.session.cursor.currentMove?.san,
      'e6',
      reason: 'the chapter opens where the draft was being read',
    );
    expect(find.text('2 lines added to Main'), findsOneWidget);
    expect(w.store.documents.containsKey(draft), isFalse);
    expect(
      w.requests.documents.tabs.open.whereType<ChapterRef>().map(
        (ref) => ref.path,
      ),
      isNot(contains(draft.path)),
      reason: 'the draft\'s tab went with it',
    );
    expect(find.textContaining('Add to'), findsNothing);
  });

  testWidgets('Ctrl+N makes a new analysis board from the chapter line', (
    tester,
  ) async {
    await pumpWithChapter(tester);
    w.session.cursor.forward();
    await pressCtrl(tester, LogicalKeyboardKey.keyN);
    expect(w.session.source, kidMain);
    expect(w.parts.workspace.inspection!.active, isTrue);
    expect(w.parts.workspace.inspection!.session.cursor.currentMove?.san, 'c5');
    expect(find.text('Analysis'), findsWidgets);
    expect(find.text('Temporary analysis'), findsNothing);
  });

  testWidgets(
    'inner analysis leaves file tabs intact and closes back to source',
    (tester) async {
      await pumpWithChapter(tester);
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();
      w.session.setComment(const NodePath.root(), 'Unwritten source note');
      final original = w.session.chapter;
      final fileTabs = List.of(w.requests.documents.tabs.open);
      await pressCtrl(tester, LogicalKeyboardKey.keyN);
      final inspection = w.parts.workspace.inspection!;
      expect(w.requests.documents.tabs.open, fileTabs);
      expect(w.session.chapter, same(original));
      final inner = tester.widget<PaneTabStrip<WorkspaceTab>>(
        find.byType(PaneTabStrip<WorkspaceTab>),
      );
      expect(inner.connected, isTrue);
      expect(inner.tabs.selected, WorkspaceTab.analysis);
      final outer = tester.widget<PaneTabStrip<Object>>(
        find.byType(PaneTabStrip<Object>),
      );
      expect(outer.connected, isFalse);
      await pressCtrl(tester, LogicalKeyboardKey.keyS);
      expect(
        w.session.hasHeldEdits,
        isTrue,
        reason: 'Save in scratch must not save the source',
      );
      expect(w.store.requestedSaves, isEmpty);
      clipboardHolds(tester, pasted);
      await pressCtrl(tester, LogicalKeyboardKey.keyV);
      expect(inspection.session.tree!.children.single.san, 'e4');
      expect(w.session.chapter, same(original));
      await tester.tap(find.byTooltip('Close Analysis').last);
      await tester.pumpAndSettle();
      expect(inspection.active, isFalse);
      expect(w.session.chapter, same(original));
      await pressCtrl(tester, LogicalKeyboardKey.keyN);
      expect(inspection.session.tree!.children.single.san, 'e4');
      expect(w.requests.documents.tabs.open, fileTabs);
    },
  );

  testWidgets('a clipboard with no moves is refused in plain English', (
    tester,
  ) async {
    await pumpWithChapter(tester);
    clipboardHolds(tester, 'just words');
    await pressCtrl(tester, LogicalKeyboardKey.keyV);
    expect(find.text('That PGN has no moves to train.'), findsOneWidget);
    expect(
      w.store.documents.keys.map((ref) => ref.path),
      isNot(contains(contains('Pasted'))),
    );
  });

  testWidgets('Ctrl+O in Repertoires imports the chosen file as a repertoire', (
    tester,
  ) async {
    await pump(tester);
    w.libraryPicker.answer = '/downloads/Italian.pgn';
    w.store.documents[const DocumentRef('/downloads/Italian.pgn')] = Opened(
      pasted,
      scriptedRevision(pasted),
      readOnly: 'outside Documents',
    );
    await pressCtrl(tester, LogicalKeyboardKey.keyO);
    expect(w.session.source?.path, '/repertoires/Italian/Main.pgn');
  });

  testWidgets('a file that cannot be read is said in a sentence', (
    tester,
  ) async {
    await pump(tester);
    w.libraryPicker.answer = '/downloads/gone.pgn';
    await pressCtrl(tester, LogicalKeyboardKey.keyO);
    expect(find.text('Could not read that file.'), findsOneWidget);
  });

  testWidgets('a game the explorer lists opens in the PGN Viewer at the '
      'ply the explorer was showing', (tester) async {
    await pump(tester);
    await tester.tap(inLibrary(find.text('Main')).last); // KID
    await tester.pumpAndSettle();
    w.session.cursor.forward();
    final ply = w.explorer.ply;
    expect(ply, greaterThan(0));
    // Repertoires' book starts shut: its button shows the explorer under
    // the moves.
    expect(find.byType(ExplorerPane), findsNothing);
    await tester.tap(find.byTooltip('Show the opening book under the moves'));
    await tester.pumpAndSettle();
    expect(find.byType(ExplorerPane), findsOneWidget);
    await tester.ensureVisible(find.textContaining('Carlsen, M'));
    await tester.tap(find.textContaining('Carlsen, M'));
    await tester.pumpAndSettle();

    final opened = w.session.source!;
    expect(opened.path, startsWith('$explorerCollections/explorer games/'));
    expect(opened.path, contains('abcd1234'));
    expect(w.session.game, 0);
    expect(
      w.session.cursor.value,
      NodePath.of(List.filled(ply, 0)),
      reason: 'at the ply the explorer was showing',
    );
    expect(find.byType(PgnViewerPanel), findsOneWidget);
    expect(find.byType(LibraryPanel), findsNothing);
    expect(w.recent.saved.last.first, opened.path, reason: 'remembered');
  });

  testWidgets('an explorer game that cannot be fetched is said in the bar '
      'and nothing moves', (tester) async {
    await pump(tester);
    await tester.tap(inLibrary(find.text('Main')).last); // KID
    await tester.pumpAndSettle();
    w.lichess.pgn = null;
    // Repertoires' book starts shut: its button shows the explorer under
    // the moves.
    expect(find.byType(ExplorerPane), findsNothing);
    await tester.tap(find.byTooltip('Show the opening book under the moves'));
    await tester.pumpAndSettle();
    expect(find.byType(ExplorerPane), findsOneWidget);
    await tester.ensureVisible(find.textContaining('Carlsen, M'));
    await tester.tap(find.textContaining('Carlsen, M'));
    await tester.pumpAndSettle();
    expect(find.text('Could not fetch that game.'), findsOneWidget);
    expect(w.session.source, kid);
    expect(find.byType(LibraryPanel, skipOffstage: false), findsOneWidget);
  });
}
