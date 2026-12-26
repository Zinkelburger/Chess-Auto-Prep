import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/ui/workspace_sizes.dart';
import 'package:chess_auto_prep/workspace/action_layout.dart';
import 'package:chess_auto_prep/workspace/action_panes.dart';
import 'package:chess_auto_prep/workspace/board/nav_row.dart';
import 'package:chess_auto_prep/workspace/workspace_tabs.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/scripted_explorer.dart';
import '../support/session_fixture.dart';

Future<ActionLayout> pumpPanes(
  WidgetTester tester, {
  bool opensBeside = false,
}) async {
  final fixture = await openSession('[Result "*"]\n\n1. e4 *');
  final settings = SettingsStore();
  final explorer = explorerOver(fixture.session, settings: settings);
  final layout = ActionLayout(
    newWorkspaceTabs(),
    explorer,
    opensBeside: opensBeside,
  );
  addTearDown(() {
    layout.dispose();
    explorer.dispose();
    settings.dispose();
    fixture.dispose();
  });
  await tester.binding.setSurfaceSize(const Size(900, 680));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      home: Scaffold(
        body: ActionPanes(
          layout: layout,
          body: (_, index, tab) => Text('Body $index ${tab.title}'),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return layout;
}

/// Repertoires' tools with Moves on the left and Expectimax split off right.
void sideBySide(ActionLayout layout) => layout
  ..startBuilding()
  ..split(0, WorkspaceTab.search, PaneSplitDirection.right, from: 0);

Future<void> rightClick(WidgetTester tester, Finder target) async {
  await tester.tap(target, buttons: kSecondaryMouseButton);
  await tester.pumpAndSettle();
}

Finder pane(int index) => find.byKey(ValueKey('action-pane-$index'));
Finder tabIn(int index, String name) =>
    find.descendant(of: pane(index), matching: find.text(name));

void main() {
  testWidgets(
    'saved and keyboard-sized panes stay usable after window narrowing',
    (tester) async {
      final layout = await pumpPanes(tester);
      sideBySide(layout);
      layout.resize(layout.root as ActionPaneSplit, 0.1);
      final saved = layout.snapshot();
      await tester.binding.setSurfaceSize(const Size(600, 680));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(pane(0)).width,
        greaterThanOrEqualTo(toolPaneMinWidth),
      );
      expect(
        tester.getRect(pane(1)).width,
        greaterThanOrEqualTo(toolPaneMinWidth),
      );
      expect(layout.snapshot(), saved);
      layout.select(1);
      for (var i = 0; i < 12; i++) {
        layout.resizeActive(-0.05);
      }
      await tester.pumpAndSettle();
      expect(
        tester.getRect(pane(1)).width,
        greaterThanOrEqualTo(toolPaneMinWidth),
      );
      final narrowed = layout.snapshot();
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      await tester.pumpAndSettle();
      expect(layout.snapshot(), narrowed);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'nested splits preserve each leaf minimum when room is available',
    (tester) async {
      final layout = await pumpPanes(tester);
      sideBySide(layout);
      layout.split(1, WorkspaceTab.explorer, PaneSplitDirection.right);
      layout.resize(layout.root as ActionPaneSplit, 0.1);
      await tester.binding.setSurfaceSize(const Size(1000, 680));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(pane(0)).width,
        greaterThanOrEqualTo(toolPaneMinWidth),
      );
      expect(
        tester.getRect(pane(1)).width,
        greaterThanOrEqualTo(toolPaneMinWidth),
      );
      expect(
        tester.getRect(pane(2)).width,
        greaterThanOrEqualTo(toolPaneMinWidth),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('panes side by side stand one above the other in a card too '
      'narrow for both, and are side by side again in a wider one', (
    tester,
  ) async {
    final layout = await pumpPanes(tester);
    sideBySide(layout);
    final saved = layout.snapshot();
    await tester.binding.setSurfaceSize(const Size(420, 680));
    await tester.pumpAndSettle();
    final (moves, search) = (tester.getRect(pane(0)), tester.getRect(pane(1)));
    expect(moves.width, 420);
    expect(search.width, 420);
    expect(search.top, moves.bottom + paneGap);
    // The gap still drags, up and down now.
    await tester.dragFrom(
      Offset(200, moves.bottom + paneGap / 2),
      const Offset(0, 60),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(pane(0)).height, greaterThan(moves.height));
    layout.restore(saved);
    // Too low to stack as well: whichever way squeezes them less.
    await tester.binding.setSurfaceSize(const Size(320, 280));
    await tester.pumpAndSettle();
    expect(tester.getRect(pane(1)).left, tester.getRect(pane(0)).left);
    await tester.binding.setSurfaceSize(const Size(420, 200));
    await tester.pumpAndSettle();
    expect(tester.getRect(pane(1)).top, tester.getRect(pane(0)).top);
    await tester.binding.setSurfaceSize(const Size(900, 680));
    await tester.pumpAndSettle();
    expect(tester.getRect(pane(1)).top, tester.getRect(pane(0)).top);
    expect(layout.snapshot(), saved);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Repertoires starts as one pane, Moves up and Expectimax a tab '
      'beside it, with the book shut', (tester) async {
    final layout = await pumpPanes(tester, opensBeside: true);
    layout.startBuilding();
    await tester.pumpAndSettle();
    expect(layout.count, 1);
    expect(layout.openIn(0), [WorkspaceTab.moves, WorkspaceTab.search]);
    expect(find.text('Body 0 Moves'), findsOneWidget);
    expect(layout.book?.value, isFalse);
    layout.reveal(WorkspaceTab.search);
    await tester.pumpAndSettle();
    expect(find.text('Body 0 Expectimax'), findsOneWidget);
    // A tool picked is one more tab.
    layout.open(0, WorkspaceTab.replies);
    expect(layout.count, 1);
    expect(layout.openIn(0), [
      WorkspaceTab.moves,
      WorkspaceTab.search,
      WorkspaceTab.replies,
    ]);
    final now = layout.snapshot();
    layout.startBuilding();
    expect(layout.snapshot(), now, reason: 'a second call changes nothing');
  });

  testWidgets('the book button brings the moves up with the book under them '
      'when another tab has their place, and shuts a book in sight', (
    tester,
  ) async {
    final layout = await pumpPanes(tester);
    layout.turnBook();
    expect(layout.book, isNull, reason: 'offered by Repertoires alone');
    layout.startBuilding();
    layout.pane(0).show(WorkspaceTab.notes);
    expect(layout.bookInSight, isFalse);
    layout.turnBook();
    await tester.pumpAndSettle();
    expect(layout.pane(0).selected, WorkspaceTab.moves);
    expect(layout.bookInSight, isTrue);
    // Open but behind the notes again: up, not shut unseen.
    layout.pane(0).show(WorkspaceTab.notes);
    expect(layout.bookInSight, isFalse);
    layout.turnBook();
    expect(layout.pane(0).selected, WorkspaceTab.moves);
    expect(layout.book!.value, isTrue);
    layout.turnBook();
    expect(layout.book!.value, isFalse);
    expect(layout.pane(0).selected, WorkspaceTab.moves);
  });

  testWidgets(
    'right click splits the chosen tab and moves it to a named pane',
    (tester) async {
      final layout = await pumpPanes(tester);
      expect(find.byType(SegmentedButton<int>), findsNothing);
      await rightClick(tester, tabIn(0, 'Explorer'));
      await tester.tap(find.text('Split right'));
      await tester.pumpAndSettle();
      expect(layout.count, 2);
      expect(layout.pane(0).isOpen(WorkspaceTab.explorer), isFalse);
      expect(find.text('Body 1 Explorer'), findsOneWidget);
      expect(
        tester.getRect(pane(0)).right,
        lessThanOrEqualTo(tester.getRect(pane(1)).left),
      );
      await rightClick(tester, tabIn(0, 'Expectimax'));
      await tester.tap(find.text('Move to Right — Explorer'));
      await tester.pumpAndSettle();
      expect(layout.pane(0).open, [WorkspaceTab.moves]);
      expect(find.text('Body 1 Expectimax'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'right clicking an Open tab action offers split and pane destinations',
    (tester) async {
      final layout = await pumpPanes(tester);
      await tester.tap(find.byTooltip('Open tools and arrange panes'));
      await tester.pumpAndSettle();
      await rightClick(tester, find.widgetWithText(MenuItemButton, 'Replies'));
      await tester.tap(
        find.widgetWithText(PopupMenuItem<VoidCallback>, 'Split below'),
      );
      await tester.pumpAndSettle();
      expect(layout.count, 2);
      expect(layout.pane(1).selected, WorkspaceTab.replies);
      expect(
        tester.getRect(pane(0)).bottom,
        lessThanOrEqualTo(tester.getRect(pane(1)).top),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'drag reveals docking targets, snaps below, and cancels cleanly',
    (tester) async {
      final layout = await pumpPanes(tester);
      expect(find.text('Split below'), findsNothing);
      final drag = await tester.startGesture(
        tester.getCenter(tabIn(0, 'Explorer')),
      );
      await drag.moveBy(const Offset(0, 80));
      await tester.pump();
      final target = find.byKey(const ValueKey('dock-0-Split below'));
      expect(target, findsOneWidget);
      await drag.moveTo(tester.getCenter(target));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(layout.count, 2);
      expect(layout.pane(1).selected, WorkspaceTab.explorer);
      expect(find.text('Split below'), findsNothing);
      expect(
        tester.getRect(pane(0)).bottom,
        lessThanOrEqualTo(tester.getRect(pane(1)).top),
      );
      final cancel = await tester.startGesture(
        tester.getCenter(tabIn(0, 'Expectimax')),
      );
      await cancel.moveBy(const Offset(0, 80));
      await tester.pump();
      await cancel.moveTo(const Offset(-20, -20));
      await cancel.up();
      await tester.pumpAndSettle();
      expect(layout.count, 2);
      expect(layout.pane(0).isOpen(WorkspaceTab.search), isTrue);
      expect(find.text('Split below'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cross-pane tab drop moves the correct source and removes its empty pane',
    (tester) async {
      final layout = await pumpPanes(tester);
      layout.split(0, WorkspaceTab.explorer, PaneSplitDirection.right, from: 0);
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(
        tester.getCenter(tabIn(1, 'Explorer')),
      );
      await drag.moveTo(tester.getCenter(tabIn(0, 'Expectimax')));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(layout.count, 1);
      expect(layout.pane(0).open, [
        WorkspaceTab.moves,
        WorkspaceTab.explorer,
        WorkspaceTab.search,
      ]);
      expect(layout.pane(0).selected, WorkspaceTab.explorer);
      expect(find.text('Split below'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'moving a lone secondary tab collapses its pane without opening another copy',
    (tester) async {
      final layout = await pumpPanes(tester);
      layout.split(0, WorkspaceTab.explorer, PaneSplitDirection.right, from: 0);
      layout.split(0, WorkspaceTab.replies, PaneSplitDirection.below);
      layout.move(1, 2, WorkspaceTab.explorer);
      expect(layout.visible, [0, 2]);
      expect(layout.pane(0).isOpen(WorkspaceTab.explorer), isFalse);
      expect(layout.pane(2).selected, WorkspaceTab.explorer);
      layout.move(0, 2, WorkspaceTab.search);
      layout.move(0, 2, WorkspaceTab.moves);
      expect(layout.visible, [
        0,
      ], reason: 'the main pane\'s last tab leaving joins the two panes');
      expect(layout.pane(0).open, [
        WorkspaceTab.replies,
        WorkspaceTab.explorer,
        WorkspaceTab.search,
        WorkspaceTab.moves,
      ]);
      expect(layout.pane(0).selected, WorkspaceTab.moves);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the main pane\'s only tab dropped to split another pane moves there, '
    'not copied',
    (tester) async {
      final layout = await pumpPanes(tester);
      layout.split(0, WorkspaceTab.explorer, PaneSplitDirection.right, from: 0);
      for (final tab in layout.pane(0).open.toList()) {
        if (tab != WorkspaceTab.moves) layout.move(0, 1, tab);
      }
      expect(layout.pane(0).open, [WorkspaceTab.moves]);
      layout.split(1, WorkspaceTab.moves, PaneSplitDirection.right, from: 0);
      expect(layout.count, 2);
      expect(
        layout.visible.where(
          (i) => layout.openIn(i).contains(WorkspaceTab.moves),
        ),
        hasLength(1),
      );
      expect(layout.active, 0);
      expect(layout.pane(0).open, [WorkspaceTab.moves]);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'splits respect four-pane limit, preserve tools and independent explorers when joined',
    (tester) async {
      final layout = await pumpPanes(tester);
      layout.split(0, WorkspaceTab.explorer, PaneSplitDirection.right);
      layout.split(1, WorkspaceTab.moves, PaneSplitDirection.below);
      final keptExplorer = layout.explorer(2);
      layout.split(0, WorkspaceTab.replies, PaneSplitDirection.below);
      expect(layout.count, 4);
      expect(layout.canSplit(WorkspaceTab.moves), isFalse);
      expect(layout.canSplit(WorkspaceTab.analysis), isFalse);
      layout.split(0, WorkspaceTab.moves, PaneSplitDirection.below);
      expect(layout.count, 4);
      layout.closePane(1);
      expect(layout.explorer(2), same(keptExplorer));
      expect(layout.visible, contains(2));
      expect(layout.pane(0).isOpen(WorkspaceTab.explorer), isTrue);
      layout.joinAll();
      await tester.pumpAndSettle();
      expect(layout.count, 1);
      expect(layout.active, 0);
      expect(layout.pane(0).isOpen(WorkspaceTab.replies), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a closed pane takes its explorer with it', (tester) async {
    final layout = await pumpPanes(tester);
    layout.split(0, WorkspaceTab.explorer, PaneSplitDirection.right);
    await tester.pumpAndSettle();
    final index = layout.visible.last;
    final gone = layout.explorer(index);
    layout.closePane(index);
    await tester.pumpAndSettle();
    expect(
      () => gone.addListener(() {}),
      throwsFlutterError,
      reason: 'disposed, it no longer asks about the board',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tabs have no close button; right click closes one, and a pane with it',
    (tester) async {
      final layout = await pumpPanes(tester);
      expect(find.byIcon(Icons.close), findsNothing);
      layout.split(0, WorkspaceTab.replies, PaneSplitDirection.right);
      await tester.pumpAndSettle();
      await rightClick(tester, tabIn(0, 'Explorer'));
      await tester.tap(find.textContaining('Close tab'));
      await tester.pumpAndSettle();
      expect(layout.pane(0).isOpen(WorkspaceTab.explorer), isFalse);
      await rightClick(tester, tabIn(1, 'Replies'));
      await tester.tap(find.textContaining('Close tab'));
      await tester.pumpAndSettle();
      expect(layout.count, 1);
      expect(layout.pane(0).isOpen(WorkspaceTab.replies), isFalse);
      layout.pane(0).close(WorkspaceTab.search);
      expect(layout.canClose(0, WorkspaceTab.moves), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a tab dropped on the empty end of another row joins it', (
    tester,
  ) async {
    final layout = await pumpPanes(tester);
    layout.split(0, WorkspaceTab.explorer, PaneSplitDirection.right, from: 0);
    await tester.pumpAndSettle();
    final row = tester.getRect(find.byKey(const ValueKey('tab-row-1')));
    final drag = await tester.startGesture(
      tester.getCenter(tabIn(0, 'Expectimax')),
    );
    await drag.moveTo(row.centerRight - const Offset(20, 0));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(layout.pane(1).open, [WorkspaceTab.explorer, WorkspaceTab.search]);
    expect(layout.pane(0).isOpen(WorkspaceTab.search), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the divider between two panes is dragged, and the size is '
      'kept while the panes change', (tester) async {
    final layout = await pumpPanes(tester);
    sideBySide(layout);
    await tester.pumpAndSettle();
    final before = tester.getRect(pane(0)).width;
    final divider = find.byKey(const ValueKey('pane-divider-0-1'));
    await tester.drag(divider, const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(pane(0)).width, closeTo(before + 60, 1));
    final share = (layout.root as ActionPaneSplit).share;
    layout.addPane(1);
    await tester.pumpAndSettle();
    expect(layout.count, 3);
    expect((layout.root as ActionPaneSplit).share, share);
    layout.closePane(2);
    await tester.pumpAndSettle();
    await tester.drag(divider, const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(pane(0)).width,
      greaterThanOrEqualTo(paneMinWidth - 2 * Space.xs),
      reason: 'never dragged narrower than a pane can be',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tab picked from + goes under a lone tab, and joins the '
      'pane it is picked in once there are two', (tester) async {
    final layout = await pumpPanes(tester, opensBeside: true);
    layout.closeTab(0, WorkspaceTab.search);
    layout.closeTab(0, WorkspaceTab.moves);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open tools and arrange panes'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Replies'));
    await tester.pumpAndSettle();
    expect(layout.count, 2);
    expect(layout.pane(0).isOpen(WorkspaceTab.replies), isFalse);
    expect(layout.openIn(1), [WorkspaceTab.replies]);
    expect(
      tester.getRect(pane(0)).bottom,
      lessThanOrEqualTo(tester.getRect(pane(1)).top),
    );
    await tester.tap(find.byTooltip('Open tools and arrange panes').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Audit'));
    await tester.pumpAndSettle();
    expect(layout.count, 2);
    expect(layout.openIn(1), [WorkspaceTab.replies, WorkspaceTab.audit]);
    // A tab already open is brought up where it is, not opened again.
    layout.reveal(WorkspaceTab.explorer);
    expect(layout.count, 2);
    expect(layout.active, 0);
    expect(layout.pane(0).selected, WorkspaceTab.explorer);
    expect(tester.takeException(), isNull);
  });

  testWidgets('where tabs do not open beside, a picked tab joins the pane', (
    tester,
  ) async {
    final layout = await pumpPanes(tester);
    await tester.tap(find.byTooltip('Open tools and arrange panes'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Replies'));
    await tester.pumpAndSettle();
    expect(layout.count, 1);
    expect(layout.pane(0).selected, WorkspaceTab.replies);
  });

  testWidgets('New pane adds an empty pane, filled from its + or by a tab '
      'moved to it, and closed like any other', (tester) async {
    final layout = await pumpPanes(tester);
    await tester.tap(find.byTooltip('Open tools and arrange panes'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'New pane'));
    await tester.pumpAndSettle();
    expect(layout.count, 2);
    expect(layout.isEmpty(1), isTrue);
    expect(layout.openIn(1), isEmpty);
    expect(find.textContaining('Body 1'), findsNothing);
    expect(layout.isOpen(WorkspaceTab.replies), isFalse);

    await tester.tap(find.byTooltip('Open tools and arrange panes').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Replies'));
    await tester.pumpAndSettle();
    expect(layout.isEmpty(1), isFalse);
    expect(layout.openIn(1), [WorkspaceTab.replies]);
    expect(find.text('Body 1 Replies'), findsOneWidget);

    layout.addPane(1);
    await tester.pumpAndSettle();
    final empty = layout.visible.last;
    layout.move(0, empty, WorkspaceTab.search);
    await tester.pumpAndSettle();
    expect(layout.openIn(empty), [WorkspaceTab.search]);
    layout.addPane(0);
    layout.joinAll();
    await tester.pumpAndSettle();
    expect(layout.count, 1);
    expect(layout.pane(0).isOpen(WorkspaceTab.search), isTrue);
    expect(layout.pane(0).isOpen(WorkspaceTab.replies), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the main pane\'s last tab hands it the other '
      'pane\'s tabs', (tester) async {
    final layout = await pumpPanes(tester, opensBeside: true);
    layout.pane(0)
      ..close(WorkspaceTab.search)
      ..close(WorkspaceTab.explorer);
    expect(layout.canClose(0, WorkspaceTab.moves), isFalse);
    layout.open(0, WorkspaceTab.explorer);
    layout.open(1, WorkspaceTab.replies);
    await tester.pumpAndSettle();
    expect(layout.openIn(1), [WorkspaceTab.explorer, WorkspaceTab.replies]);
    expect(layout.canClose(0, WorkspaceTab.moves), isTrue);
    layout.closeTab(0, WorkspaceTab.moves);
    await tester.pumpAndSettle();
    expect(layout.count, 1);
    expect(layout.pane(0).open, [WorkspaceTab.explorer, WorkspaceTab.replies]);
    expect(layout.pane(0).selected, WorkspaceTab.replies);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the main pane takes the place of the pane whose tabs it '
      'takes: its own old place is the one that closes', (tester) async {
    final layout = await pumpPanes(tester);
    layout
      ..split(0, WorkspaceTab.search, PaneSplitDirection.right, from: 0)
      ..split(0, WorkspaceTab.moves, PaneSplitDirection.below, from: 0);
    await tester.pumpAndSettle();
    // The Explorer (the main pane) over the Moves on the left, Expectimax
    // right.
    expect(layout.pane(0).open, [WorkspaceTab.explorer]);
    final left = tester.getRect(pane(0));
    final right = tester.getRect(pane(1));
    layout.closeTab(0, WorkspaceTab.explorer);
    await tester.pumpAndSettle();
    // The pane beside it in the layout is the one whose tabs it takes: the
    // Moves under it. That place closes into the main pane, and the left
    // column is the moves alone.
    expect(layout.visible, unorderedEquals([0, 1]));
    expect(layout.pane(0).open, [WorkspaceTab.moves]);
    expect(tester.getRect(pane(0)).topLeft, left.topLeft);
    expect(tester.getRect(pane(0)).height, right.height);
    expect(layout.openIn(1), [WorkspaceTab.search]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Moves alone is a page: no tab row and no frame, the + with '
      'the arrows; a second tab brings the rows back', (tester) async {
    await tester.runAsync(loadAppFonts);
    final fixture = await openSession('[Result "*"]\n\n1. e4 *');
    final settings = SettingsStore();
    final explorer = explorerOver(fixture.session, settings: settings);
    final layout = ActionLayout(viewerTabs(), explorer, opensBeside: true);
    addTearDown(() {
      layout.dispose();
      explorer.dispose();
      settings.dispose();
      fixture.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: ActionPanes(
                  layout: layout,
                  body: (_, index, tab) => Text('Body $index ${tab.title}'),
                ),
              ),
              NavRow(
                session: fixture.session,
                tools: ({required compact}) =>
                    PaneTools(layout: layout, compact: compact),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final forward = tester.getRect(find.byTooltip('Forward (→)'));
    expect(find.text('Tools'), findsOneWidget);
    expect(
      tester
          .renderObject<RenderParagraph>(find.text('Tools'))
          .didExceedMaxLines,
      isFalse,
      reason: 'the word is whole',
    );
    expect(find.byKey(const ValueKey('tab-row-0')), findsNothing);
    expect(find.text('Moves'), findsNothing);
    expect(find.text('Body 0 Moves'), findsOneWidget);
    await tester.tap(find.byTooltip('Open tools and arrange panes'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Explorer'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tab-row-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab-row-1')), findsOneWidget);
    expect(find.text('Body 0 Moves'), findsOneWidget);
    expect(find.text('Body 1 Explorer'), findsOneWidget);
    expect(find.text('Tools'), findsNothing, reason: 'the rows have their +');
    expect(tester.getRect(find.byTooltip('Forward (→)')), forward);
    expect(
      tester.getSize(pane(1)).height,
      greaterThan(tester.getSize(pane(0)).height),
      reason: 'the moves scroll; a tool has its button to show',
    );
    // The second pane's tab dragged onto the first: one pane again.
    layout.move(1, 0, WorkspaceTab.explorer);
    await tester.pumpAndSettle();
    expect(layout.count, 1);
    expect(layout.pane(0).open, [WorkspaceTab.moves, WorkspaceTab.explorer]);
    expect(tester.takeException(), isNull);
  });
}
