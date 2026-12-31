import 'package:chess_auto_prep/ui/pane_tabs.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';

const moves = PaneTab('moves', 'Moves', pinned: true);
const replies = PaneTab('replies', 'Replies');
const explorer = PaneTab('explorer', 'Explorer');
const graph = PaneTab('graph', 'Graph');
const all = [moves, replies, explorer, graph];

void main() {
  group('PaneTabs opening and closing', () {
    test('starts with the pinned tab and whatever else was asked open', () {
      final tabs = PaneTabs(all, open: ['graph', 'replies', 'nonsense']);
      expect(tabs.open, ['moves', 'graph', 'replies']);
      expect(tabs.selected, 'moves');
      expect(tabs.isOpen('explorer'), isFalse);
    });

    test('show opens at the right end and brings up; close goes left', () {
      final tabs = PaneTabs(all);
      var told = 0;
      tabs.addListener(() => told++);
      tabs.show('explorer');
      tabs.show('replies');
      expect(tabs.open, ['moves', 'explorer', 'replies']);
      expect(tabs.selected, 'replies');
      expect(told, 2);
      tabs.show('replies');
      expect(told, 2, reason: 'nothing changed');
      tabs.close('replies');
      expect(tabs.open, ['moves', 'explorer']);
      expect(tabs.selected, 'explorer', reason: 'the left neighbour');
      tabs.close('moves');
      expect(tabs.open, ['moves', 'explorer'], reason: 'pinned stays');
      tabs.closeCurrent();
      expect(tabs.open, ['moves']);
      expect(tabs.selected, 'moves');
    });

    test('closing a tab that is not up leaves the current one up', () {
      final tabs = PaneTabs(all, open: ['replies', 'explorer'])
        ..show('explorer')
        ..close('replies');
      expect(tabs.selected, 'explorer');
      expect(tabs.open, ['moves', 'explorer']);
    });
  });

  group('PaneTabs order', () {
    test('replace gives a tab another identity where it stands', () {
      const lines = PaneTab('lines', 'Lines');
      final tabs = PaneTabs(all, open: ['replies', 'explorer', 'graph'])
        ..show('explorer')
        ..replace('replies', lines);
      expect(tabs.open, ['moves', 'lines', 'explorer', 'graph']);
      expect(tabs.selected, 'explorer');
      tabs.replace('explorer', const PaneTab('graph', 'Search'));
      expect(tabs.open, ['moves', 'lines', 'graph']);
      expect(tabs.selected, 'graph', reason: 'the tab up stays up');
      expect(tabs.tabOf('graph').title, 'Search');
    });

    test('next and previous wrap round the open tabs', () {
      final tabs = PaneTabs(all, open: ['replies', 'graph']);
      tabs.next();
      expect(tabs.selected, 'replies');
      tabs.next();
      tabs.next();
      expect(tabs.selected, 'moves');
      tabs.previous();
      expect(tabs.selected, 'graph');
      final alone = PaneTabs(all);
      var told = 0;
      alone.addListener(() => told++);
      alone.next();
      expect(told, 0, reason: 'one tab: nowhere to go');
    });

    test('move puts a tab in front of another, never in front of the '
        'pinned one', () {
      final tabs = PaneTabs(all, open: ['replies', 'explorer', 'graph']);
      tabs.move('graph', before: 'replies');
      expect(tabs.open, ['moves', 'graph', 'replies', 'explorer']);
      tabs.move('explorer', before: 'moves');
      expect(tabs.open, ['moves', 'graph', 'replies', 'explorer']);
      tabs.move('moves', before: 'graph');
      expect(tabs.open, ['moves', 'graph', 'replies', 'explorer']);
    });
  });

  test('put adds a tab or gives one its words, and brings none up', () {
    final tabs = PaneTabs(all, open: ['replies'], selected: 'replies');
    addTearDown(tabs.dispose);
    var told = 0;
    tabs.addListener(() => told++);
    tabs.put(const PaneTab('new', 'New'));
    expect(tabs.open, ['moves', 'replies', 'new']);
    tabs.put(const PaneTab('new', 'Newer'));
    expect(tabs.tabOf('new').title, 'Newer');
    expect(tabs.selected, 'replies');
    expect(told, 2);
    tabs.put(const PaneTab('new', 'Newer'));
    expect(told, 2, reason: 'nothing changed');
  });

  group('PaneTabStrip layout', () {
    testWidgets('keeps navigation visible while one tab is open', (
      tester,
    ) async {
      final tabs = await pumpStrip(tester);
      expect(find.text('Moves'), findsOneWidget);
      tabs.show('replies');
      await tester.pumpAndSettle();
      expect(find.text('Moves'), findsOneWidget);
      expect(find.text('Replies'), findsOneWidget);
    });

    testWidgets('tabs stay compact instead of stretching across the pane', (
      tester,
    ) async {
      await pumpStrip(tester, open: ['replies', 'explorer']);
      Size sizeOf(String label) => tester.getSize(
        find
            .ancestor(of: find.text(label), matching: find.byType(InkWell))
            .first,
      );
      expect(sizeOf('Moves').width, lessThan(sizeOf('Explorer').width));
      expect(sizeOf('Explorer').width, lessThan(155));
      expect(sizeOf('Moves').height, greaterThanOrEqualTo(paneTabHeight - 8));
      await expectSameWidthUnderPointer(tester, 'Replies');
    });
  });

  group('PaneTabStrip closing', () {
    testWidgets('a click selects and a visible close button closes the tab', (
      tester,
    ) async {
      final tabs = await pumpStrip(tester, open: ['replies', 'explorer']);
      await tester.tap(find.text('Explorer'));
      await tester.pumpAndSettle();
      expect(tabs.selected, 'explorer');
      expect(find.byIcon(Icons.close), findsNWidgets(2));
      await tester.tap(find.byTooltip('Close Explorer'));
      await tester.pumpAndSettle();
      expect(tabs.open, ['moves', 'replies']);
      expect(tabs.selected, 'replies');
    });

    testWidgets('a tab comes up as the button goes down, once a click, and '
        'its close button brings nothing up', (tester) async {
      final tabs = await pumpStrip(tester, open: ['replies', 'explorer']);
      var told = 0;
      tabs.addListener(() => told++);
      final press = await tester.startGesture(
        tester.getCenter(find.text('Explorer')),
      );
      expect(tabs.selected, 'explorer');
      await press.up();
      await tester.pumpAndSettle();
      expect(told, 1);
      final close = await tester.startGesture(
        tester.getCenter(find.byTooltip('Close Replies')),
      );
      expect(tabs.selected, 'explorer');
      await close.cancel();
      await tester.pumpAndSettle();
      expect(tabs.isOpen('replies'), isTrue);
      expect(told, 1);
    });

    testWidgets('a middle click closes a tab', (tester) async {
      final tabs = await pumpStrip(tester, open: ['replies']);
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await gesture.down(tester.getCenter(find.text('Replies')));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tabs.open, ['moves']);
    });
  });

  group('PaneTabStrip dragging', () {
    testWidgets('a tab dragged onto another goes in front of it', (
      tester,
    ) async {
      final tabs = await pumpStrip(
        tester,
        open: ['replies', 'explorer', 'graph'],
      );
      final from = tester.getCenter(find.text('Graph'));
      final to = tester.getCenter(find.text('Replies'));
      final gesture = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveTo(to);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tabs.open, ['moves', 'graph', 'replies', 'explorer']);
    });

    testWidgets('dragged to the right it takes the place it is dropped on', (
      tester,
    ) async {
      final tabs = await pumpStrip(
        tester,
        open: ['replies', 'explorer', 'graph'],
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Replies')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveTo(tester.getCenter(find.text('Graph')));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tabs.open, ['moves', 'explorer', 'graph', 'replies']);
    });
  });

  test('the tab on its way is lit before it is up, while it is open', () {
    final tabs = PaneTabs(all, open: ['replies', 'graph'])..coming = 'graph';
    expect((tabs.lit, tabs.selected), ('graph', 'moves'));
    tabs.close('graph');
    expect(tabs.lit, 'moves');
    tabs
      ..show('replies')
      ..coming = null;
    expect(tabs.lit, 'replies');
  });

  test('a tab is the same tab whatever it is called', () {
    expect(const PaneTab('a', 'A'), const PaneTab('a', 'Other'));
    expect(const PaneTab('a', 'A'), isNot(const PaneTab('b', 'A')));
  });

  test('of tabs none of which is pinned, the last open one stays', () {
    final tabs = PaneTabs(
      const [replies, explorer],
      open: ['replies', 'explorer'],
    );
    addTearDown(tabs.dispose);
    tabs.close('replies');
    expect(tabs.open, ['explorer']);
    tabs.close('explorer');
    expect(tabs.open, ['explorer']);
  });

  group('PaneTabStrip around its tabs', () {
    Future<void> strip(
      WidgetTester tester,
      PaneTabs<String> tabs, {
      double width = 600,
      VoidCallback? onAdd,
      void Function(String, Offset)? onContextMenu,
      double? leastWidth,
      double? mostWidth,
      double textScale = 1,
    }) async {
      addTearDown(tabs.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: child!,
          ),
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  width: width,
                  child: PaneTabStrip(
                    tabs: tabs,
                    onAdd: onAdd,
                    onContextMenu: onContextMenu,
                    leastWidth: leastWidth,
                    mostWidth: mostWidth ?? paneTabMaxWidth,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final many = [
      for (var i = 1; i <= 8; i++)
        PaneTab('t$i', 'Tab number $i', hint: 'Viewer · Tab number $i'),
    ];
    final every = [for (var i = 1; i <= 8; i++) 't$i'];

    Finder title(int n) => find.text('Tab number $n').hitTestable();
    final left = find.byTooltip('Tabs to the left');
    final right = find.byTooltip('Tabs to the right');
    bool on(WidgetTester tester, Finder arrow) =>
        tester
            .widget<IconButton>(
              find.ancestor(of: arrow, matching: find.byType(IconButton)),
            )
            .onPressed !=
        null;

    testWidgets('tabs stand side by side with no gap, and the add button '
        'right after the last', (tester) async {
      await strip(
        tester,
        PaneTabs(many.sublist(0, 3), open: every, selected: 't2'),
        width: 700,
        onAdd: () {},
      );
      Rect at(int n) => tester.getRect(find.byKey(ValueKey('t$n')));
      expect(at(1).left, 0);
      expect(at(2).left, at(1).right);
      expect(at(3).left, at(2).right);
      expect(
        tester.getRect(find.byTooltip('New analysis board (Ctrl+T)')).left,
        closeTo(at(3).right, Space.s),
      );
      expect(left, findsNothing);
      expect(right, findsNothing);
    });

    testWidgets('a row too full for them scrolls by its arrows, each off when '
        'it can go no further', (tester) async {
      await tester.runAsync(loadAppFonts);
      final tabs = PaneTabs(many, open: every);
      await strip(tester, tabs, onAdd: () {});
      expect(title(1), findsOneWidget);
      expect(title(8), findsNothing);
      expect(on(tester, left), isFalse);
      expect(on(tester, right), isTrue);
      final place = tester.getRect(right);
      for (var i = 0; i < 4 && on(tester, right); i++) {
        await tester.tap(right);
        await tester.pumpAndSettle();
      }
      expect(title(8), findsOneWidget);
      expect(title(1), findsNothing);
      expect(on(tester, left), isTrue);
      expect(on(tester, right), isFalse);
      expect(tester.getRect(right), place);
      expect(tabs.selected, 't1', reason: 'looking at tabs picks none');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the wheel turns a full row, up and down and sideways, and so '
        'does the trackpad', (tester) async {
      await tester.runAsync(loadAppFonts);
      await strip(tester, PaneTabs(many, open: every));
      final mouse = TestPointer(1, PointerDeviceKind.mouse)
        ..hover(tester.getCenter(find.byType(PaneTabStrip<String>)));
      Future<void> wheel(Offset by) async {
        await tester.sendEventToBinding(mouse.scroll(by));
        await tester.pumpAndSettle();
      }

      await wheel(const Offset(0, 2000));
      expect(title(8), findsOneWidget);
      await wheel(const Offset(0, -2000));
      expect(title(1), findsOneWidget);
      await wheel(const Offset(2000, 0));
      expect(title(8), findsOneWidget);
      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      final at = tester.getCenter(find.byType(PaneTabStrip<String>));
      await pad.panZoomStart(at);
      await pad.panZoomUpdate(at, pan: const Offset(0, 2000));
      await pad.panZoomEnd();
      await tester.pumpAndSettle();
      expect(title(1), findsOneWidget);
    });

    testWidgets('the tab that comes up is brought into sight, and stays where '
        'the user then scrolls it', (tester) async {
      await tester.runAsync(loadAppFonts);
      final tabs = PaneTabs(many, open: every);
      await strip(tester, tabs);
      tabs.show('t8');
      await tester.pumpAndSettle();
      final row = tester.getRect(find.byKey(const ValueKey('tabs in sight')));
      final up = tester.getRect(find.byKey(const ValueKey('t8')));
      expect(up.right, lessThanOrEqualTo(row.right));
      expect(up.left, greaterThanOrEqualTo(row.left));
      await tester.tap(left);
      await tester.pumpAndSettle();
      expect(title(8), findsNothing);
      tabs.put(const PaneTab('t3', 'Renamed'));
      await tester.pumpAndSettle();
      expect(title(8), findsNothing);
      tabs.show('t1');
      await tester.pumpAndSettle();
      expect(title(1), findsOneWidget);
    });

    testWidgets('document tabs all give way before the row scrolls, and '
        'picking one moves none', (tester) async {
      await tester.runAsync(loadAppFonts);
      final tabs = PaneTabs(many.sublist(0, 4), open: every, selected: 't3');
      await strip(tester, tabs, width: 460, leastWidth: 112);
      List<Rect> places() => [
        for (var n = 1; n <= 4; n++)
          tester.getRect(find.byKey(ValueKey('t$n'))),
      ];
      final before = places();
      expect(before.last.right, lessThanOrEqualTo(460));
      expect(find.byTooltip('Viewer · Tab number 1'), findsOneWidget);
      expect(left, findsNothing);
      tabs.show('t1');
      await tester.pumpAndSettle();
      expect(places(), before);
      expect(tester.takeException(), isNull);
    });

    testWidgets('with larger text the row scrolls rather than say less of '
        'each name', (tester) async {
      await tester.runAsync(loadAppFonts);
      final tabs = PaneTabs(many.sublist(0, 4), open: every, selected: 't3');
      await strip(tester, tabs, width: 480, leastWidth: 112, textScale: 1.5);
      expect(title(3), findsOneWidget);
      expect(right, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unsaved changes are a dot until the pointer is on the tab, '
        'which then has its close button', (tester) async {
      final tabs = PaneTabs(
        const [
          PaneTab('kept', 'Kept'),
          PaneTab('held', 'Held', hint: 'Viewer · Held', unsaved: true),
        ],
        open: ['kept', 'held'],
      );
      await strip(tester, tabs);
      final width = tester.getSize(find.byKey(const ValueKey('held'))).width;
      expect(find.byIcon(Icons.close), findsOneWidget);
      expect(find.byTooltip('Viewer · Held\nUnsaved changes'), findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(find.text('Held')));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close), findsNWidgets(2));
      expect(tester.getSize(find.byKey(const ValueKey('held'))).width, width);
      await tester.tap(find.byTooltip('Close Held'));
      await tester.pumpAndSettle();
      expect(tabs.open, ['kept']);
      await mouse.removePointer();
    });

    testWidgets('a long name is cut to the widest a tab gets, and says the '
        'rest on hover', (tester) async {
      await tester.runAsync(loadAppFonts);
      const name = 'Tournament of the club, all the games of the first half';
      final tabs = PaneTabs(
        const [
          PaneTab('long', name),
          PaneTab('own', 'KID', hint: 'Repertoires · KID · Main'),
          PaneTab('page', 'Bughouse'),
        ],
        open: ['long', 'own', 'page'],
      );
      await strip(tester, tabs, mostWidth: 180);
      double widthOf(String id) =>
          tester.getSize(find.byKey(ValueKey(id))).width;
      expect(widthOf('long'), 180);
      expect(widthOf('own'), lessThan(100));
      expect(find.byTooltip(name), findsOneWidget);
      expect(find.byTooltip('Repertoires · KID · Main'), findsOneWidget);
      expect(find.byTooltip('Bughouse'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('names that start alike are cut before what tells them '
        'apart, and not at all where they fit', (tester) async {
      await tester.runAsync(loadAppFonts);
      const course = "King's Indian Defense";
      const start = course.length + ' Part '.length;
      PaneTabs<String> row() => PaneTabs(
        const [
          PaneTab('one', '$course Part 1', start: start),
          PaneTab('two', '$course Part 2', start: start),
        ],
        open: ['one', 'two'],
      );
      bool isWhole(String words) => !tester
          .renderObject<RenderParagraph>(find.text(words))
          .didExceedMaxLines;
      await strip(tester, row(), width: 300, mostWidth: 180, leastWidth: 112);
      for (final part in [' Part 1', ' Part 2']) {
        expect(isWhole(part), isTrue, reason: part);
      }
      expect(find.byTooltip('$course Part 2'), findsOneWidget);
      await strip(tester, row(), mostWidth: 400);
      expect(isWhole('$course Part 1'), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tab that cannot be closed has no button, and the middle '
        'button leaves it', (tester) async {
      final tabs = PaneTabs(
        const [PaneTab('a', 'Alone', closes: false), PaneTab('b', 'Other')],
        open: ['a', 'b'],
      );
      await strip(tester, tabs);
      expect(find.byTooltip('Close Alone'), findsNothing);
      expect(find.byTooltip('Close Other'), findsOneWidget);
      final middle = await tester.startGesture(
        tester.getCenter(find.text('Alone')),
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await middle.up();
      await tester.pumpAndSettle();
      expect(tabs.open, ['a', 'b']);
    });

    testWidgets('a new board can be asked for with every tab open, and the '
        'menu offers only the closed ones', (tester) async {
      var added = 0;
      await strip(
        tester,
        PaneTabs(all, open: ['replies', 'explorer', 'graph']),
        onAdd: () => added++,
      );
      await tester.tap(find.byTooltip('New analysis board (Ctrl+T)'));
      expect(added, 1);
      await strip(tester, PaneTabs(all, open: ['replies']));
      await tester.tap(find.byTooltip('Open tab'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MenuItemButton, 'Explorer'), findsOneWidget);
      expect(find.widgetWithText(MenuItemButton, 'Replies'), findsNothing);
    });

    testWidgets('the menu key on a focused tab opens its menu, and does '
        'nothing where there is none', (tester) async {
      final asked = <String>[];
      await strip(
        tester,
        PaneTabs(all, open: ['replies']),
        onContextMenu: (id, _) => asked.add(id),
      );
      Focus.of(tester.element(find.text('Replies'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      expect(asked, ['replies']);
      await strip(tester, PaneTabs(all, open: ['replies']));
      Focus.of(tester.element(find.text('Replies'))).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tab alone, with nobody to ask, has no close button', (
      tester,
    ) async {
      await strip(tester, PaneTabs(const [replies, explorer]));
      expect(find.byTooltip('Close Replies'), findsNothing);
      await strip(
        tester,
        PaneTabs(const [replies, explorer], open: ['replies', 'explorer']),
      );
      expect(find.byTooltip('Close Replies'), findsOneWidget);
    });
  });
}

/// A strip over tabs with [open] open, disposed when the test ends.
Future<PaneTabs<String>> pumpStrip(
  WidgetTester tester, {
  List<String> open = const [],
}) async {
  final tabs = PaneTabs(all, open: open);
  addTearDown(tabs.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      home: Scaffold(
        body: Column(children: [PaneTabStrip(tabs: tabs)]),
      ),
    ),
  );
  await tester.pump();
  return tabs;
}

/// Hovering the tab labelled [label] leaves its width as it was.
Future<void> expectSameWidthUnderPointer(
  WidgetTester tester,
  String label,
) async {
  final tab = find
      .ancestor(of: find.text(label), matching: find.byType(InkWell))
      .first;
  final away = tester.getSize(tab).width;
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer();
  await mouse.moveTo(tester.getCenter(find.text(label)));
  await tester.pumpAndSettle();
  expect(tester.getSize(tab).width, away);
  await mouse.removePointer();
  await tester.pumpAndSettle();
}
