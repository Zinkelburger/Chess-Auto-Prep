import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/features/library/library_panel.dart';
import 'package:chess_auto_prep/features/library/outline_panel.dart';
import 'package:chess_auto_prep/features/trainer/lesson_view.dart';
import 'package:chess_auto_prep/ui/navigation_pages.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/ui/workspace_sizes.dart';
import 'package:chess_auto_prep/workspace/action_layout.dart';
import 'package:chess_auto_prep/workspace/action_panes.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/repertoire_sides.dart';
import '../support/window_fixture.dart';

Finder _pane(int index) => find.byKey(ValueKey('action-pane-$index'));

ActionLayout _layoutOf(WidgetTester tester) =>
    tester.widget<ActionPanes>(find.byType(ActionPanes)).layout;

/// Expectimax split off to the right of Moves, as its tab's menu does it.
Future<ActionLayout> _sideBySide(WidgetTester tester) async {
  final layout = _layoutOf(tester)
    ..split(0, WorkspaceTab.search, PaneSplitDirection.right, from: 0);
  await tester.pumpAndSettle();
  return layout;
}

void main() {
  late WindowFixture w;
  setUpAll(loadAppFonts);
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  Future<void> open(WidgetTester tester, Mode mode, Size window) async {
    await w.pumpShell(tester);
    await tester.binding.setSurfaceSize(window);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    unawaited(w.requests.open(kidMain));
    await tester.pumpAndSettle();
    w.requests.switchTo(mode);
    await tester.pumpAndSettle();
  }

  testWidgets('larger text and extreme board resizing keep controls readable', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, Mode.repertoires, const Size(1280, 720));
    final divider = find.byKey(const ValueKey('board-card-divider'));
    await tester.drag(divider, const Offset(-600, 0));
    await tester.pumpAndSettle();
    final board = tester.getRect(find.byKey(const ValueKey('board-area')));
    expect(board.width, greaterThanOrEqualTo(boardPaneMinWidth));
    await tester.drag(divider, const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    w.requests.toTrain();
    await tester.pumpAndSettle();
    w.lineTrainer.learn();
    await tester.pumpAndSettle();
    expect(find.text('Stop for now'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragging the list wide leaves the board and its card', (
    tester,
  ) async {
    await open(tester, Mode.repertoires, const Size(1280, 720));
    Rect board() => tester.getRect(find.byKey(const ValueKey('board-area')));
    // The edge between the list and the board, a pixel wide.
    await tester.dragFrom(
      Offset(board().left - 1, 360),
      const Offset(900, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(board().left, greaterThan(listColumnWidth + 100), reason: 'dragged');
    expect(1280 - board().left, greaterThanOrEqualTo(workspaceMinWidth));
    await tester.binding.setSurfaceSize(const Size(960, 720));
    await tester.pumpAndSettle();
    expect(960 - board().left, greaterThanOrEqualTo(workspaceMinWidth));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact navigation preserves searches and split preferences '
      'through wide windows, hiding, positions and reset', (tester) async {
    await open(tester, Mode.repertoires, const Size(1280, 720));
    final navigation = find.byType(NavigationPages);
    final chapters = find
        .descendant(of: navigation, matching: find.text('Chapters'))
        .first;
    final chapterSearch = find.descendant(
      of: find.byType(OutlinePanel),
      matching: find.byType(TextField),
    );
    await tester.enterText(chapterSearch, 'Main');
    final layout = await _sideBySide(tester);
    layout.resize(layout.root as ActionPaneSplit, 0.6);
    final snapshot = layout.snapshot();
    await tester.binding.setSurfaceSize(const Size(1680, 1000));
    await tester.pumpAndSettle();
    expect(navigation, findsNothing);
    expect(tester.widget<TextField>(chapterSearch).controller!.text, 'Main');
    expect(layout.snapshot(), snapshot);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationPages),
        matching: find.text('Repertoires'),
      ),
    );
    await tester.pumpAndSettle();
    final librarySearch = find.descendant(
      of: find.byType(LibraryPanel),
      matching: find.byType(TextField),
    );
    await tester.enterText(librarySearch, 'KID');
    await tester.binding.setSurfaceSize(const Size(1680, 1000));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(librarySearch).controller!.text, 'KID');
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(librarySearch).controller!.text, 'KID');
    await tester.tap(chapters);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(chapterSearch).controller!.text, 'Main');
    expect(layout.snapshot(), snapshot);
    await tester.tap(find.byTooltip('Hide the list'));
    await tester.pumpAndSettle();
    expect(navigation, findsNothing);
    expect(find.byType(OutlinePanel), findsNothing);
    await tester.tap(find.byTooltip('Show the list'));
    await tester.pumpAndSettle();
    expect(navigation, findsOneWidget);
    await choosePanel(tester, 'Positions');
    expect(tester.widget<NavigationPages>(navigation).selected, 0);
    expect(find.text('Positions'), findsWidgets);
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    final layoutMenu = find.widgetWithText(SubmenuButton, 'View');
    await tester.ensureVisible(layoutMenu);
    await tester.tap(layoutMenu);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Reset workspace layout'));
    await tester.tap(find.text('Reset workspace layout'));
    await tester.pumpAndSettle();
    expect(tester.widget<NavigationPages>(navigation).selected, 1);
    expect(layout.boardFraction, isNull);
    expect(layout.count, 1, reason: 'one pane with tabs');
    expect(tester.takeException(), isNull);
  });

  testWidgets('130% text retains both builder tools and usable navigation', (
    tester,
  ) async {
    await tester.runAsync(loadAppFonts);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, Mode.repertoires, const Size(1280, 720));
    expect(find.byType(NavigationPages), findsOneWidget);
    await _sideBySide(tester);
    // There is no room for both side by side, so each has the whole width.
    final (moves, search) = (
      tester.getRect(_pane(0)),
      tester.getRect(_pane(1)),
    );
    expect(moves.width, greaterThan(400));
    expect(search.width, moves.width);
    expect(search.top, greaterThan(moves.bottom));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationPages),
        matching: find.text('Repertoires'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LibraryPanel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Side by side at 1280 a pane has its least width: every tool has to work
  // in it, with no part cropped and no bar under the pane to look for.
  for (final mode in [
    Mode.repertoires,
    Mode.pgnViewer,
    Mode.study,
    Mode.myGames,
  ]) {
    testWidgets('every tool of ${mode.label} fits the least width of a pane', (
      tester,
    ) async {
      await tester.runAsync(loadAppFonts);
      await open(tester, mode, const Size(1280, 720));
      final layout = _layoutOf(tester)..joinAll();
      for (final tab in layout.pane(0).tabs) {
        if (tab.id == WorkspaceTab.moves || !layout.canSplit(tab.id)) continue;
        layout.split(0, tab.id, PaneSplitDirection.right);
        layout.resize(layout.root as ActionPaneSplit, 0.9);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab.title);
        final fresh = layout.visible.last;
        final pane = tester.getRect(_pane(fresh));
        expect(pane.top, tester.getRect(_pane(0)).top, reason: 'side by side');
        expect(pane.width, closeTo(toolPaneMinWidth, 1));
        for (final button
            in find
                .descendant(
                  of: _pane(fresh),
                  matching: find.bySubtype<ButtonStyleButton>(),
                )
                .evaluate()) {
          final box = button.renderObject! as RenderBox;
          final right = box.localToGlobal(Offset(box.size.width, 0)).dx;
          expect(right, lessThanOrEqualTo(pane.right), reason: '$button');
        }
        layout.joinAll();
        layout.closeTab(0, tab.id);
        await tester.pumpAndSettle();
      }
    });
  }

  // The default window, and the height the release notes quote.
  for (final window in [const Size(1280, 720), const Size(1280, 800)]) {
    final name = '${window.width.round()}×${window.height.round()}';

    testWidgets('at $name Repertoires with a chapter open has Moves and '
        'Expectimax in one pane as wide as the card; split, each has '
        'readable room', (tester) async {
      await open(tester, Mode.repertoires, window);
      expect(find.byType(OutlinePanel), findsOneWidget);
      final layout = _layoutOf(tester);
      expect(layout.count, 1);
      expect(layout.openIn(0), [WorkspaceTab.moves, WorkspaceTab.search]);
      expect(tester.getRect(_pane(0)).width, greaterThan(400));
      await _sideBySide(tester);
      final moves = tester.getRect(_pane(0));
      final search = tester.getRect(_pane(1));
      expect(find.byType(NavigationPages), findsOneWidget);
      expect(moves.width, greaterThanOrEqualTo(toolPaneMinWidth));
      expect(
        search.width,
        greaterThanOrEqualTo(toolPaneMinWidth),
        reason: 'narrower, the Expectimax pane would scroll sideways',
      );
      expect(search.right, lessThanOrEqualTo(window.width));
      expect(tester.takeException(), isNull);
    });

    testWidgets('at $name a tool opened on Train goes under the '
        'lesson, which keeps its control and way out in view', (tester) async {
      await open(tester, Mode.repertoires, window);
      w.requests.train(true);
      await tester.pumpAndSettle();
      w.lineTrainer.learn();
      await tester.pumpAndSettle();
      expect(find.byType(LessonView), findsOneWidget);
      await tester.tap(find.byTooltip('Open tools and arrange panes'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'Explorer'));
      await tester.pumpAndSettle();
      final lesson = tester.getRect(_pane(0));
      expect(tester.getRect(_pane(1)).top, greaterThanOrEqualTo(lesson.bottom));
      expect(find.byType(LessonView), findsOneWidget);
      for (final control in [
        find.widgetWithText(FilledButton, 'Next'),
        find.text('Stop for now'),
      ]) {
        final rect = tester.getRect(control);
        expect(
          lesson.contains(rect.topLeft) && lesson.contains(rect.bottomRight),
          isTrue,
          reason: '$control at $rect is outside the lesson pane $lesson',
        );
      }
      expect(tester.takeException(), isNull);
    });
  }
}
