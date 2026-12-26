import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/ui/pane_tabs.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/workspace_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/window_fixture.dart';

/// The row of tabs as the window draws it, and its keys.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  final row = find.byType(PaneTabStrip<Object>);
  Finder tab(String label) =>
      find.descendant(of: row, matching: find.text(label));
  PaneTabs<Object> tabs() => w.requests.documents.tabs;

  Future<void> go(WidgetTester tester, Mode mode) async {
    w.requests.switchTo(mode);
    await tester.pumpAndSettle();
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool shift = false,
  }) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('it is in one place in every mode', (tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    final place = tester.getRect(row);
    expect(place.width, 1400);
    expect(place.height, paneTabHeight);
    final first = tester.getRect(tab('KID'));
    for (final mode in Mode.values) {
      await go(tester, mode);
      expect(tester.getRect(row), place, reason: mode.label);
      expect(tester.getRect(tab('KID')), first, reason: mode.label);
      expect(tester.takeException(), isNull);
    }
    await go(tester, Mode.players);
    w.requests.openFromPage(Mode.players, 'jane');
    await tester.pumpAndSettle();
    expect(tester.getRect(row), place, reason: 'someone open in Players');
  });

  testWidgets('a new tab stays when the first is clicked, and a click on '
      'Bughouse’s comes back to its board', (tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('New analysis board'));
    await tester.pumpAndSettle();
    await tester.tap(tab('KID'));
    await tester.pumpAndSettle();
    expect(tab('Analysis'), findsOneWidget);

    await go(tester, Mode.bughouse);
    w.lab.play(BoardNumber.one, 'e2e4');
    await tester.pumpAndSettle();
    await tester.tap(tab('Analysis'));
    await tester.pumpAndSettle();
    expect(find.byType(WorkspaceView), findsOneWidget);
    await tester.tap(tab('Bughouse'));
    await tester.pumpAndSettle();
    expect(find.byType(WorkspaceView), findsNothing);
    expect(w.lab.line.of(BoardNumber.one).single.san, 'e4');
  });

  testWidgets('its keys work in every mode, on a page too', (tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await go(tester, Mode.bughouse);
    await go(tester, Mode.databases);
    await press(tester, LogicalKeyboardKey.tab);
    expect(tabs().selected, kidMain);
    await press(tester, LogicalKeyboardKey.tab, shift: true);
    expect(tabs().selected, Mode.databases);
    await press(tester, LogicalKeyboardKey.tab, shift: true);
    expect(tabs().selected, Mode.bughouse);
    await press(tester, LogicalKeyboardKey.keyW);
    expect(w.requests.mode, Mode.databases);
    await press(tester, LogicalKeyboardKey.keyW);
    expect(tabs().open, [kidMain]);
    expect(w.requests.mode, Mode.repertoires);
    await press(tester, LogicalKeyboardKey.keyW);
    await press(tester, LogicalKeyboardKey.keyW);
    expect(tab('Analysis'), findsOneWidget);
    expect(tabs().open, hasLength(1));
  });

  testWidgets('the middle button closes a page’s tab like a document’s', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await go(tester, Mode.bughouse);
    for (final (label, left) in [
      ('KID', 'Bughouse'),
      ('Bughouse', 'Analysis'),
    ]) {
      final middle = await tester.startGesture(
        tester.getCenter(tab(label)),
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await middle.up();
      await tester.pumpAndSettle();
      expect(tab(label), findsNothing);
      expect(tab(left), findsOneWidget);
      expect(tabs().open, hasLength(1));
    }
    expect(
      find.descendant(of: row, matching: find.byTooltip('Close Analysis')),
      findsNothing,
    );
  });

  testWidgets('many tabs leave the one that is up whole, on a page and on '
      'the board', (tester) async {
    await w.pumpShell(tester);
    for (var i = 0; i < 14; i++) {
      await w.requests.documents.newBoard();
    }
    await tester.pumpAndSettle();
    expect(tabs().open, hasLength(15));
    expect(find.byTooltip(RegExp('more tabs')), findsOneWidget);
    expect(tab('Analysis 15'), findsOneWidget);
    await go(tester, Mode.bughouse);
    expect(tab('Bughouse'), findsOneWidget);
    await tester.tap(find.byTooltip(RegExp('more tabs')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Analysis 2').first);
    await tester.pumpAndSettle();
    expect(tab('Analysis 2'), findsOneWidget);
    expect(w.requests.mode, Mode.repertoires);
    expect(tester.takeException(), isNull);
  });
}
