import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/bughouse/table.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/app_icons.dart';
import 'package:chess_auto_prep/ui/pane_tabs.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/reading/comment_field.dart';
import 'package:chess_auto_prep/workspace/workspace_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/viewer_fixture.dart';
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
    await tester.tap(find.byTooltip('New analysis board (Ctrl+T)'));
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

  testWidgets('Ctrl+T opens a tab, Ctrl+1 to 9 go to one, and Ctrl+Shift+T '
      'brings back the ones closed', (tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.keyT);
    expect(tabs().open, hasLength(2));
    expect(tab('Analysis'), findsOneWidget);
    await go(tester, Mode.databases);
    await press(tester, LogicalKeyboardKey.digit1);
    expect(tabs().selected, kidMain);
    await press(tester, LogicalKeyboardKey.digit7);
    expect(tabs().selected, kidMain, reason: 'there is no seventh');
    await press(tester, LogicalKeyboardKey.digit9);
    expect(tabs().selected, Mode.databases);
    await press(tester, LogicalKeyboardKey.pageUp);
    expect(tabs().selected, tabs().open[1]);

    await press(tester, LogicalKeyboardKey.digit1);
    await press(tester, LogicalKeyboardKey.keyW);
    await press(tester, LogicalKeyboardKey.digit9);
    await press(tester, LogicalKeyboardKey.keyW);
    expect(tabs().open, hasLength(1));
    await press(tester, LogicalKeyboardKey.keyT, shift: true);
    expect(tabs().selected, Mode.databases);
    await press(tester, LogicalKeyboardKey.keyT, shift: true);
    expect(tabs().open.first, kidMain);
    expect(tabs().selected, kidMain);
    expect(w.session.source, kidMain);
    await press(tester, LogicalKeyboardKey.keyT, shift: true);
    expect(tabs().open, hasLength(3), reason: 'none is left to bring back');
  });

  testWidgets('they work while typing too, and what was typed is kept', (
    tester,
  ) async {
    final file = collectionRef('review');
    w.store.documents[file] = Opened(
      threeGameFile,
      scriptedRevision(threeGameFile),
    );
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    final note = find.descendant(
      of: find.byType(CommentField),
      matching: find.byType(TextField),
    );
    await w.requests.openFile(file);
    await tester.pumpAndSettle();
    await tester.tap(tab('KID'));
    await tester.pumpAndSettle();
    await tester.enterText(note, 'Typed and left');
    await press(tester, LogicalKeyboardKey.keyW);
    expect(tabs().open, [file]);
    expect(
      (w.store.documents[kidMain] as Opened).text,
      contains('Typed and left'),
    );

    await go(tester, Mode.databases);
    await go(tester, Mode.players);
    await tester.tap(find.byType(TextField).first);
    await press(tester, LogicalKeyboardKey.keyW);
    expect(tabs().open, [file, Mode.databases]);
  });

  testWidgets('closed from the keyboard, the keys go on working', (
    tester,
  ) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    await go(tester, Mode.bughouse);
    await go(tester, Mode.databases);
    for (final (closed, next) in [
      ('Databases', Mode.bughouse),
      ('Bughouse', kidMain),
    ]) {
      final icon = find.descendant(
        of: find.byWidgetPredicate(
          (it) => it is IconButton && it.tooltip == 'Close $closed',
        ),
        matching: find.byIcon(AppIcons.close),
      );
      Focus.of(tester.element(icon)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tabs().selected, next);
      expect(tabs().open, hasLength(closed == 'Databases' ? 2 : 1));
      await press(tester, LogicalKeyboardKey.tab);
      expect(tabs().selected, isNot(tabs().open.length > 1 ? next : null));
      await press(tester, LogicalKeyboardKey.tab, shift: true);
      expect(tabs().selected, next);
    }
    final at = w.session.cursor.value;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(w.session.cursor.value, isNot(at));
  });

  testWidgets('a tab dragged to the place of another stays there, on a page '
      'too', (tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await w.requests.open(benkoMain);
    await tester.pumpAndSettle();
    await go(tester, Mode.bughouse);
    expect(tabs().open, [kidMain, benkoMain, Mode.bughouse]);
    Future<void> drag(String what, String onto) async {
      final gesture = await tester.startGesture(tester.getCenter(tab(what)));
      await gesture.moveBy(const Offset(20, 0));
      await gesture.moveTo(tester.getCenter(tab(onto)));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await drag('Bughouse', 'KID');
    expect(tabs().open, [Mode.bughouse, kidMain, benkoMain]);
    expect(tabs().selected, Mode.bughouse);
    await drag('KID', 'benko');
    expect(tabs().open, [Mode.bughouse, benkoMain, kidMain]);
    expect(tabs().selected, kidMain, reason: 'pressed, as in a browser');
    expect(w.requests.mode, Mode.repertoires);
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

  testWidgets('a tab says it holds unsaved changes, up or not, until they are '
      'kept', (tester) async {
    await w.pumpShell(tester);
    final file = collectionRef('Games');
    w.store.documents[file] = Opened(
      threeGameFile,
      scriptedRevision(threeGameFile),
    );
    await w.requests.openFile(file);
    await tester.pumpAndSettle();
    bool said() => tabs().tabOf(file).unsaved;
    expect(said(), isFalse);
    w.session.setComment(const NodePath.root(), 'Mine');
    await tester.pumpAndSettle();
    expect(said(), isTrue);
    expect(find.byTooltip(RegExp('Unsaved changes')), findsOneWidget);
    await w.requests.documents.newBoard();
    await tester.pumpAndSettle();
    expect(tabs().selected, isNot(file));
    expect(said(), isTrue);
    w.session.setComment(const NodePath.root(), 'On a board of no file');
    await tester.pumpAndSettle();
    expect(tabs().tabOf(tabs().selected).unsaved, isFalse);
    await w.requests.documents.select(file);
    await tester.pumpAndSettle();
    expect(said(), isTrue);
    w.session.discardHeld();
    await tester.pumpAndSettle();
    expect(said(), isFalse);
    expect(find.byTooltip(RegExp('Unsaved changes')), findsNothing);
  });

  testWidgets('words a save could not put in the file are unsaved too', (
    tester,
  ) async {
    await w.requests.open(kidMain);
    await w.pumpShell(tester);
    expect(tabs().tabOf(kidMain).unsaved, isFalse);
    w.store.saves.add(const IoFailure('disk full'));
    w.session.setComment(const NodePath.root(), 'A note');
    await w.saver.flush();
    await tester.pumpAndSettle();
    expect(tabs().tabOf(kidMain).unsaved, isTrue);
    unawaited(w.session.retrySave());
    await tester.pumpAndSettle();
    await w.saver.flush();
    await tester.pumpAndSettle();
    expect(tabs().tabOf(kidMain).unsaved, isFalse);
  });

  testWidgets('many tabs scroll, the one that is up in sight, on a page and on '
      'the board', (tester) async {
    await w.pumpShell(tester);
    for (var i = 0; i < 14; i++) {
      await w.requests.documents.newBoard();
    }
    await tester.pumpAndSettle();
    expect(tabs().open, hasLength(15));
    expect(tab('Analysis 15').hitTestable(), findsOneWidget);
    expect(tab('Analysis 2').hitTestable(), findsNothing);
    await go(tester, Mode.bughouse);
    expect(tab('Bughouse').hitTestable(), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('Tabs to the left'));
      await tester.pumpAndSettle();
    }
    await tester.tap(tab('Analysis 2').hitTestable());
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.repertoires);
    expect(tester.takeException(), isNull);
  });
}
