import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/workspace/reading/move_tree_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

/// A menu opened with the mouse has the keys while it is open: Esc closes it
/// and nothing else, and no other key reaches the board beneath.
void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  const varied = '''
// Color: Black

[Event "Main"]
[Result "*"]

1. e4 c5 (1... e5 2. Nf3 Nc6 3. Bb5) 2. Nf3 d6 *
''';

  /// The chapter with the cursor inside its variation, a move just played
  /// there and the redo of another waiting.
  Future<void> inVariation(WidgetTester tester) async {
    w.store.documents[kidMain] = Opened(varied, scriptedRevision(varied));
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    await tester.pumpAndSettle();
    w.session.cursor.forward();
    expect(w.session.cursor.enterVariation(), isTrue);
    w.session.cursor.forward();
    w.session.playMove('d7d6');
    await tester.pumpAndSettle();
    w.session.cursor.back();
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.repertoires);
  }

  String state() =>
      '${w.session.cursor.value} ${w.session.flipped} ${w.requests.mode} '
      '${w.session.source} ${w.fullScreenAsked} '
      '${writeChapter(w.session.shown!.chapter)}';

  Future<void> key(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool control = false,
  }) async {
    if (control) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    }
    await tester.sendKeyEvent(key);
    if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  /// No key moves the window while [menu] is up, and Esc takes only that
  /// away; then the keys are the board's again. Under a box being typed in
  /// ([typing]) the keys a text field has no use for stay the window's.
  Future<void> holdsTheKeys(
    WidgetTester tester,
    Finder menu, {
    bool typing = false,
  }) async {
    await tester.pumpAndSettle();
    expect(menu, findsWidgets);
    final before = state();
    for (final (pressed, control) in [
      (LogicalKeyboardKey.keyF, false),
      (LogicalKeyboardKey.keyZ, true),
      (LogicalKeyboardKey.keyW, true),
      (LogicalKeyboardKey.keyS, true),
      if (!typing) (LogicalKeyboardKey.f11, false),
      (LogicalKeyboardKey.home, false),
      (LogicalKeyboardKey.end, false),
      (LogicalKeyboardKey.pageUp, false),
      (LogicalKeyboardKey.pageDown, false),
      (LogicalKeyboardKey.arrowLeft, false),
      (LogicalKeyboardKey.arrowRight, false),
      (LogicalKeyboardKey.arrowDown, false),
      (LogicalKeyboardKey.arrowUp, false),
    ]) {
      await key(tester, pressed, control: control);
      expect(state(), before, reason: '${control ? 'Ctrl+' : ''}$pressed');
      expect(menu, findsWidgets, reason: 'open after $pressed');
    }
    await key(tester, LogicalKeyboardKey.escape);
    expect(menu, findsNothing);
    expect(state(), before, reason: 'Esc closed the menu alone');
  }

  Future<void> thenTheBoardsAgain(WidgetTester tester) async {
    final before = w.session.cursor.value;
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(w.session.cursor.value, isNot(before));
  }

  testWidgets('the Actions menu', (tester) async {
    await inVariation(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Actions'));
    await holdsTheKeys(tester, find.byType(MenuItemButton));
    await thenTheBoardsAgain(tester);
  });

  testWidgets('closed from its own button, a menu gives the keys back', (
    tester,
  ) async {
    await inVariation(tester);
    final button = find.byTooltip('Open tools and arrange panes').first;
    for (var i = 0; i < 2; i++) {
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    expect(find.byType(MenuItemButton), findsNothing);
    await thenTheBoardsAgain(tester);
  });

  testWidgets('a submenu of the Actions menu', (tester) async {
    await inVariation(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Actions'));
    await tester.pumpAndSettle();
    final view = find.widgetWithText(SubmenuButton, 'View');
    await tester.ensureVisible(view);
    await tester.tap(view);
    await tester.pumpAndSettle();
    final before = state();
    await key(tester, LogicalKeyboardKey.keyF);
    await key(tester, LogicalKeyboardKey.keyZ, control: true);
    expect(state(), before);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byType(MenuItemButton), findsNothing);
    expect(state(), before);
    await thenTheBoardsAgain(tester);
  });

  testWidgets('the mode menu', (tester) async {
    await inVariation(tester);
    await tester.tap(
      find.widgetWithText(TextButton, w.requests.mode.label).first,
    );
    await holdsTheKeys(tester, find.byType(MenuItemButton));
    await thenTheBoardsAgain(tester);
  });

  testWidgets('a row’s menu, from its button and from a right click', (
    tester,
  ) async {
    await inVariation(tester);
    await tester.tap(find.byTooltip('Actions').hitTestable().first);
    await holdsTheKeys(tester, find.byType(MenuItemButton));
    final row = find.text('Main').hitTestable().last;
    await tester.tap(row, buttons: kSecondaryButton);
    await holdsTheKeys(tester, find.byType(MenuItemButton));
    await thenTheBoardsAgain(tester);
  });

  testWidgets('a tool pane’s menu', (tester) async {
    await inVariation(tester);
    await tester.tap(
      find.byTooltip('Open tools and arrange panes').hitTestable().first,
    );
    await holdsTheKeys(tester, find.byType(MenuItemButton));
    await thenTheBoardsAgain(tester);
  });

  testWidgets('a move’s menu', (tester) async {
    await inVariation(tester);
    await tester.tap(
      find
          .descendant(
            of: find.byType(MoveTreeView),
            matching: find.textContaining('Bb5'),
          )
          .first,
      buttons: kSecondaryButton,
    );
    await holdsTheKeys(tester, find.byType(PopupMenuItem<VoidCallback>));
    await thenTheBoardsAgain(tester);
  });

  testWidgets('the suggestions of a box', (tester) async {
    await inVariation(tester);
    await tester.tap(find.text('Expectimax'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(ChoiceField),
        matching: find.byType(TextField),
      ),
    );
    final options = find.byType(AutocompleteHighlightedOption);
    await tester.pumpAndSettle();
    final asked = w.fullScreenAsked.length;
    await key(tester, LogicalKeyboardKey.f11);
    expect(w.fullScreenAsked, hasLength(asked + 1));
    expect(options, findsWidgets, reason: 'open after F11');
    await holdsTheKeys(tester, options, typing: true);
  });
}
