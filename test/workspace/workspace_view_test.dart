import 'dart:async';

import 'package:chess_auto_prep/chess/pgn/board_shapes.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/storage/finds_store.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/pane_tabs.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/action_layout.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_jobs.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/board/move_field.dart';
import 'package:chess_auto_prep/workspace/book/gap_hunt.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_shelf.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_tree.dart';
import 'package:chess_auto_prep/workspace/book/replies.dart';
import 'package:chess_auto_prep/workspace/book/replies_pane.dart';
import 'package:chess_auto_prep/workspace/document/document_saver.dart';
import 'package:chess_auto_prep/workspace/document/document_session.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer.dart';
import 'package:chess_auto_prep/workspace/explorer/explorer_pane.dart';
import 'package:chess_auto_prep/workspace/explorer/game_fetcher.dart';
import 'package:chess_auto_prep/workspace/explorer/opening_names.dart';
import 'package:chess_auto_prep/workspace/reading/comment_field.dart';
import 'package:chess_auto_prep/workspace/reading/edit_strip.dart';
import 'package:chess_auto_prep/workspace/reading/move_note.dart';
import 'package:chess_auto_prep/workspace/reading/move_tree_view.dart';
import 'package:chess_auto_prep/workspace/reading/reading_header.dart';
import 'package:chess_auto_prep/workspace/search/fill_gaps.dart';
import 'package:chess_auto_prep/workspace/search/fill_states.dart';
import 'package:chess_auto_prep/workspace/search/finds.dart';
import 'package:chess_auto_prep/workspace/workspace.dart';
import 'package:chess_auto_prep/workspace/workspace_hooks.dart';
import 'package:chess_auto_prep/workspace/workspace_keys.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:chess_auto_prep/workspace/workspace_view.dart';
import 'package:chessground/chessground.dart' show Chessboard;
import 'package:dartchess/dartchess.dart' show Square;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/books_fixture.dart';
import '../support/fixtures.dart';
import '../support/replies_fixture.dart';
import '../support/scripted_engine.dart';
import '../support/scripted_explorer.dart';
import '../support/scripted_files.dart';
import '../support/scripted_policy.dart';
import '../support/scripted_store.dart';
import '../support/session_fixture.dart';
import '../support/viewer_fixture.dart';

void main() {
  late SessionFixture fixture;
  late DocumentSession session;
  late DocumentSaver saver;
  late EngineAnalysis analysis;
  late Replies replies;
  late GapHunt gaps;
  late GameFetcher games;
  late Explorer explorer;
  late FillGaps fill;
  late ValueNotifier<bool> editing;
  late MoveEntry moves;
  late PaneTabs<WorkspaceTab> tabs;
  late SettingsStore settings;

  /// The comment's box; the move field under the board is always there.
  final comment = find.descendant(
    of: find.byType(CommentField),
    matching: find.byType(TextField),
  );

  /// The engine stays off; its pane has its own test.
  void startAnalysis() {
    analysis = EngineAnalysis(
      session,
      () async => const StartFailed('no engine in this test'),
    );
    final owners = RepliesFixture(
      session,
      policy: const NoOpinion(),
      settings: settings,
    );
    (replies, gaps) = (owners.replies, owners.gaps);
    addTearDown(owners.dispose);
    explorer = Explorer(
      session: session,
      settings: settings,
      databases: ExplorerDatabases(
        lichess: ScriptedExplorerApi(),
        book: ScriptedBook(),
        thisFile: ScriptedLocalGames(),
        myGames: ScriptedLocalGames(),
      ),
      debounce: Duration.zero,
    );
    addTearDown(explorer.dispose);
    games = gamesOver(fixture.store);
    addTearDown(games.dispose);
    fill = FillGaps(
      session: session,
      jobs: EngineJobs(analysis),
      documents: ScriptedDocumentStore(),
      tools: (_) async => const FillUnavailable('no engine in this test'),
    );
    addTearDown(fill.dispose);
  }

  Workspace workspace() {
    final shelf = RepertoireShelf(
      files: ScriptedFiles(),
      documents: fixture.store,
    );
    final books = booksWith();
    final tree = RepertoireTree(session: session, shelf: shelf, books: books);
    addTearDown(tree.dispose);
    return Workspace(
      session: session,
      saver: saver,
      settings: settings,
      analysis: analysis,
      explorer: explorer,
      games: games,
      replies: replies,
      gaps: gaps,
      shelf: shelf,
      books: books,
      tree: tree,
      fill: fill,
      finds: Finds(store: FindsStore.inMemory),
      myGamesTree: ScriptedLocalGames(),
      openings: OpeningNames(() async => const []),
      coresAvailable: 4,
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    ActionLayout? layout,
    WorkspaceHooks hooks = const WorkspaceHooks(),
  }) async {
    await tester.binding.setSurfaceSize(const Size(1200, 820));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        // The keys belong above every column that edits the document, which
        // is where the shell puts them; here the workspace is the only one.
        home: Scaffold(
          body: WorkspaceKeys(
            session: session,
            editing: editing,
            tabs: tabs,
            child: WorkspaceView(
              workspace: workspace(),
              tabs: layout?.tabs ?? tabs,
              layout: layout,
              editing: editing,
              moves: moves,
              hooks: hooks,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  setUp(() async {
    fixture = await openSession(blackChapter);
    session = fixture.session;
    saver = fixture.saver;
    editing = ValueNotifier(false);
    moves = MoveEntry();
    tabs = newWorkspaceTabs()..show(WorkspaceTab.moves);
    settings = SettingsStore();
    startAnalysis();
  });

  tearDown(() {
    settings.dispose();
    tabs.dispose();
    editing.dispose();
    moves.dispose();
    analysis.dispose();
    fixture.dispose();
  });

  testWidgets('shows the chapter, its lines and its variations, and the '
      'navigation row', (tester) async {
    await pump(tester);
    expect(find.text('Main'), findsOneWidget);
    expect(
      find.text('Black · 2 lines, 1 from another position'),
      findsOneWidget,
    );
    Finder inMoves(Finder finder) =>
        find.descendant(of: find.byType(MoveTreeView), matching: finder);
    expect(inMoves(find.textContaining('c5')), findsOneWidget);
    expect(inMoves(find.textContaining('Nc3')), findsOneWidget);
    expect(inMoves(find.text('The Sicilian')), findsOneWidget);
    expect(find.textContaining('[%eval'), findsNothing);
    // The note under the board already names the first move.
    expect(find.byTooltip('Play c5 (→)'), findsOneWidget);
    expect(find.byTooltip('Forward (→)'), findsOneWidget);
    expect(find.byTooltip('End (End)'), findsOneWidget);
  });

  testWidgets('reading shows no comment field, no save line and no undo', (
    tester,
  ) async {
    await pump(tester);
    expect(comment, findsNothing);
    expect(find.text('Saved'), findsNothing);
    expect(find.byTooltip('Undo (Ctrl+Z)'), findsNothing);
    expect(find.text('Engine'), findsOneWidget, reason: 'off keeps the switch');
  });

  testWidgets('the edit strip opens and Done closes it', (tester) async {
    await pump(tester);
    editing.value = true;
    await tester.pumpAndSettle();
    expect(editing.value, isTrue);
    expect(comment, findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(comment, findsNothing);
  });

  testWidgets('a right-drag on the board draws an arrow into the comment of '
      'the move under the cursor, the board shows it, and only drawing it '
      'again takes it out', (tester) async {
    await pump(tester);
    session.cursor.goTo(NodePath.of(const [0]));
    await tester.pump();
    final board = find.byType(Chessboard);
    final corner = tester.getTopLeft(board);
    final side = tester.getSize(board).width / 8;
    // Black's chapter: the board has Black below, so files run h to a.
    Offset at(int file, int rank) =>
        corner + Offset((7 - file + 0.5) * side, (rank + 0.5) * side);
    Future<void> draw() async {
      final gesture = await tester.startGesture(
        at(6, 0),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await gesture.moveTo(at(5, 2));
      await gesture.up();
      await tester.pump();
    }

    await draw();
    expect(
      session.commentAt(session.cursor.value),
      'The Sicilian [%eval 0.30] [%cal Gg1f3]',
    );
    expect(
      tester.widget<BoardArrows>(find.byType(BoardArrows)).arrows,
      contains(const BoardShape(Square.g1, Square.f3, ShapeColour.green)),
    );
    expect(find.textContaining('[%cal'), findsNothing);
    await tester.tapAt(at(4, 4));
    await tester.pump();
    expect(
      session.commentAt(session.cursor.value),
      'The Sicilian [%eval 0.30] [%cal Gg1f3]',
      reason: 'a left click changes no words',
    );
    await draw();
    expect(
      session.commentAt(session.cursor.value),
      'The Sicilian [%eval 0.30]',
    );
    expect(
      tester.widget<BoardArrows>(find.byType(BoardArrows)).arrows,
      isEmpty,
    );
  });

  testWidgets('clicking a variation move puts the cursor on it', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.textContaining('Nc3'));
    await tester.pump();
    expect(session.cursor.value, NodePath.of([0, 1]));
    expect(session.cursor.currentMove?.san, 'Nc3');
    // Two moves render as "2... Nc6"; walk on instead of picking one.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(session.cursor.value, NodePath.of([0, 1, 0]));
    await tester.tap(find.textContaining('cxd4'));
    await tester.pump();
    expect(session.cursor.value, NodePath.of([0, 0, 0, 0, 0]));
  });

  testWidgets('the arrows walk the line; Home and End are its ends', (
    tester,
  ) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(session.cursor.currentMove?.san, 'Nf3');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(session.cursor.currentMove?.san, 'c5');
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(session.cursor.currentMove?.san, 'cxd4');
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(session.cursor.value.isRoot, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    expect(session.cursor.currentMove?.san, 'cxd4');
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    expect(session.cursor.value.isRoot, isTrue);
  });

  testWidgets('four real Explorer panes and Expectimax fit the workspace', (
    tester,
  ) async {
    final layout = ActionLayout(newWorkspaceTabs(), explorer)..arrange(4);
    addTearDown(layout.dispose);
    for (var index = 0; index < 4; index++) {
      layout.pane(index).show(WorkspaceTab.explorer);
    }
    await pump(tester, layout: layout);
    await tester.pumpAndSettle();
    expect(find.byType(ExplorerPane), findsNWidgets(4));
    expect(tester.takeException(), isNull);
    layout.pane(0).show(WorkspaceTab.search);
    await tester.pumpAndSettle();
    expect(find.byType(ExplorerPane), findsNWidgets(3));
    expect(find.widgetWithText(TextField, 'Depth'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the game is headed at the top of its moves, and nowhere over '
      'the other tabs', (tester) async {
    await pump(tester);
    tabs.show(WorkspaceTab.moves);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(MoveTreeView),
        matching: find.byType(ReadingHeader),
      ),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.byType(ReadingHeader)).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.byType(PaneTabStrip<WorkspaceTab>)).dy,
      ),
    );
    for (final tab in [WorkspaceTab.replies, WorkspaceTab.explorer]) {
      tabs.show(tab);
      await tester.pumpAndSettle();
      expect(find.byType(ReadingHeader), findsNothing);
    }
  });

  testWidgets('a quiet board has the engine row and the move field only '
      'while they are used', (tester) async {
    await pump(tester, hooks: const WorkspaceHooks(quietBoard: true));
    await tester.pumpAndSettle();
    expect(find.text('Engine').hitTestable(), findsNothing);
    final field = find.byType(MoveField);
    expect(
      tester
          .widget<Opacity>(
            find.ancestor(of: field, matching: find.byType(Opacity)).first,
          )
          .opacity,
      0,
    );
    moves.focus.requestFocus();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Opacity>(
            find.ancestor(of: field, matching: find.byType(Opacity)).first,
          )
          .opacity,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  /// The board's place and size, and where the move field under it is.
  (Rect, Offset) boardAndField(WidgetTester tester) => (
    tester.getRect(find.byType(BoardView)),
    tester.getTopLeft(find.byType(MoveField)),
  );

  /// A window short enough that the board's size is set by its height,
  /// where any room taken under it would shrink it.
  Future<void> short(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 600));
    await tester.pumpAndSettle();
  }

  testWidgets('the engine on, off and paused keeps the board\'s size and '
      'the move field\'s place', (tester) async {
    analysis.dispose();
    final engine = ScriptedEngine();
    analysis = EngineAnalysis(session, () async => Started(engine));
    await pump(tester);
    await short(tester);
    final off = boardAndField(tester);
    expect(
      off.$1.width,
      lessThan(560),
      reason: 'the board is held by the window\'s height',
    );
    await tester.tap(find.byTooltip('Turn engine on'));
    await tester.pumpAndSettle();
    expect(analysis.enabled, isTrue);
    expect(boardAndField(tester), off);
    await tester.tap(find.byTooltip('Turn engine off'));
    await tester.pumpAndSettle();
    expect(boardAndField(tester), off);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the engine gear swaps its rows for the settings in place', (
    tester,
  ) async {
    await pump(tester);
    await short(tester);
    final closed = boardAndField(tester);
    await tester.tap(find.byTooltip('Engine settings'));
    await tester.pumpAndSettle();
    expect(find.text('CPU cores'), findsOneWidget);
    expect(boardAndField(tester), closed);
    await tester.tap(find.byTooltip('Show lines'));
    await tester.pumpAndSettle();
    expect(find.text('CPU cores'), findsNothing);
    expect(boardAndField(tester), closed);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a quiet board large enough keeps its size as the engine comes '
      'on; a small one has the engine\'s room until then', (tester) async {
    analysis.dispose();
    analysis = EngineAnalysis(session, () async => Started(ScriptedEngine()));
    await pump(tester, hooks: const WorkspaceHooks(quietBoard: true));
    Future<(Rect, Rect)> offThenOn(Size size) async {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpAndSettle();
      expect(find.text('Engine'), findsNothing);
      final off = tester.getRect(find.byType(BoardView));
      unawaited(analysis.enable());
      await tester.pumpAndSettle();
      expect(find.text('Engine'), findsOneWidget);
      final on = tester.getRect(find.byType(BoardView));
      unawaited(analysis.disable());
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(BoardView)), off);
      expect(tester.takeException(), isNull);
      return (off, on);
    }

    final (large, largeOn) = await offThenOn(const Size(1800, 900));
    expect(large.width, greaterThan(boardComfortSide));
    expect(largeOn, large);
    final (small, smallOn) = await offThenOn(const Size(1400, 600));
    expect(small.width, greaterThan(smallOn.width));
    expect(small.width, lessThanOrEqualTo(boardComfortSide));
  });

  testWidgets('a mode to read in starts with the largest board its height '
      'takes, never more than half the room, until the divider is dragged', (
    tester,
  ) async {
    final layout = ActionLayout(viewerTabs(), explorer);
    addTearDown(layout.dispose);
    double side() =>
        tester.getSize(find.byKey(const ValueKey('board-area'))).width;
    await pump(tester, layout: layout);
    await tester.binding.setSurfaceSize(const Size(1400, 820));
    await tester.pumpAndSettle();
    final plain = side();
    await pump(
      tester,
      layout: layout,
      hooks: const WorkspaceHooks(largeBoard: true),
    );
    await tester.binding.setSurfaceSize(const Size(1400, 820));
    await tester.pumpAndSettle();
    final large = side();
    expect(large, greaterThan(plain));
    expect(large, lessThanOrEqualTo(700));
    layout.resizeBoard(0.3);
    await tester.pumpAndSettle();
    expect(side(), closeTo(1399 * 0.3, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a viewed file\'s game counter fits beside the move field on '
      'a board held small by the window', (tester) async {
    final viewed = await viewerOver(threeGameFile);
    addTearDown(viewed.dispose);
    await viewed.open();
    session = viewed.session;
    saver = viewed.saver;
    analysis.dispose();
    startAnalysis();
    await pump(tester);
    await tester.binding.setSurfaceSize(const Size(1280, 480));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(BoardView)).width, lessThan(281));
    expect(find.text('of 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('in Repertoires the note is written under the board where it '
      'fits, and in the edit strip in a window too short for it', (
    tester,
  ) async {
    editing.value = true;
    const builder = WorkspaceHooks(builder: true, noteEditing: true);
    final inStrip = find.descendant(
      of: find.byType(EditStrip),
      matching: find.byType(CommentField),
    );
    await pump(tester, hooks: builder);
    expect(find.byType(MoveNote), findsOneWidget);
    expect(inStrip, findsNothing, reason: 'the note under the board');

    await tester.binding.setSurfaceSize(const Size(1280, 600));
    await tester.pumpAndSettle();
    expect(find.byType(MoveNote), findsNothing, reason: 'no room for it');
    expect(inStrip, findsOneWidget, reason: 'the strip writes it');

    await tester.binding.setSurfaceSize(const Size(1200, 820));
    await tester.pumpAndSettle();
    expect(find.byType(MoveNote), findsOneWidget);
    expect(inStrip, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('F turns the board over', (tester) async {
    await pump(tester);
    expect(session.orientation.name, 'black');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    expect(session.orientation.name, 'white');
  });

  testWidgets('up and down walk the games of a viewed file, under the '
      'board too', (tester) async {
    final viewed = await viewerOver(threeGameFile);
    addTearDown(viewed.dispose);
    await viewed.open();
    session = viewed.session;
    saver = viewed.saver;
    analysis.dispose();
    startAnalysis();
    await pump(tester);
    expect(find.text('of 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(session.game, 1);
    expect(find.text('Ding, Liren – Giri, Anish'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(session.game, 0);
    await tester.tap(find.byTooltip('Next game (↓)'));
    await tester.pump();
    expect(session.game, 1);
  });

  testWidgets('a merged chapter has no games to walk and no counter', (
    tester,
  ) async {
    await pump(tester);
    expect(find.textContaining('of '), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(session.game, isNull);
  });

  testWidgets('typing in the comment keeps the arrows and Ctrl+Z', (
    tester,
  ) async {
    final sicilian = NodePath.of([0]);
    editing.value = true;
    await pump(tester);
    session.cursor.goTo(sicilian);
    session.setComment(sicilian, 'Mine'); // one edit there is to take back
    await tester.pumpAndSettle();
    final field = comment;
    await tester.tap(field);
    await tester.enterText(field, 'Mine words');
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(session.cursor.value, sicilian, reason: 'the arrow moved the caret');
    final editable = tester.widget<EditableText>(
      find.descendant(of: comment, matching: find.byType(EditableText)),
    );
    expect(editable.controller.selection.baseOffset, 'Mine words'.length - 1);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(
      session.commentAt(sicilian),
      contains('Mine'),
      reason: 'Ctrl+Z belongs to the field, not the document',
    );
    expect(saver.canUndo, isTrue);

    // Redo is the field's too: a saved edit taken back stays taken back.
    await tester.runAsync(session.undo);
    await tester.pumpAndSettle();
    await tester.tap(field);
    await tester.pump();
    expect(session.canRedo, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyY);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(session.canRedo, isTrue);
  });

  testWidgets('Ctrl+Tab walks the tabs, Ctrl+W closes the one that is up '
      'and the strip goes with it', (tester) async {
    tabs = PaneTabs(
      tabs.tabs,
      open: const [
        WorkspaceTab.moves,
        WorkspaceTab.notes,
        WorkspaceTab.replies,
        WorkspaceTab.explorer,
        WorkspaceTab.search,
      ],
    );
    await pump(tester);
    expect(find.text('Moves'), findsOneWidget);
    expect(find.text('Replies'), findsOneWidget);
    expect(find.byType(MoveTreeView), findsOneWidget);
    expect(find.byType(RepliesPane), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(tabs.selected, WorkspaceTab.notes);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pumpAndSettle();
    expect(tabs.selected, WorkspaceTab.moves);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(tabs.selected, WorkspaceTab.replies);
    expect(find.byType(RepliesPane), findsOneWidget);
    expect(find.text('Next gap'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.pumpAndSettle();
    expect(tabs.open, [
      WorkspaceTab.moves,
      WorkspaceTab.explorer,
      WorkspaceTab.search,
    ]);
    expect(find.byType(MoveTreeView), findsOneWidget);
    expect(find.text('Next gap'), findsNothing);
    // The explorer is the third tab, its databases along its top.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(tabs.selected, WorkspaceTab.explorer);
    expect(find.byType(ExplorerPane), findsOneWidget);
    expect(find.text('Masters'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(tabs.open, [WorkspaceTab.moves, WorkspaceTab.search]);
    tabs.close(WorkspaceTab.search);
    await tester.pumpAndSettle();
    expect(tabs.open, [WorkspaceTab.moves]);
    expect(find.text('Moves'), findsOneWidget, reason: 'stable tab strip');
    tabs.show(WorkspaceTab.replies);
    await tester.pumpAndSettle();
    expect(find.byType(RepliesPane), findsOneWidget);
  });

  testWidgets('with nothing open it is the analysis board', (tester) async {
    final empty = ScriptedDocumentStore();
    saver = DocumentSaver(empty, delay: Duration.zero);
    session = DocumentSession(empty, saver);
    analysis.dispose();
    startAnalysis();
    await pump(tester);
    expect(find.text('Analysis'), findsNothing);
    expect(find.text('Temporary analysis'), findsNothing);
    expect(find.text('No moves'), findsOneWidget);
  });
}
