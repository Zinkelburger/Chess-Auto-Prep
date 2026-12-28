import 'package:chess_auto_prep/ui/app_menu.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/dialog_focus.dart';
import 'package:chess_auto_prep/ui/menu_entry.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Each open thing has its keys to itself, the topmost first.
void main() {
  final picked = <String>[];
  final reached = <LogicalKeyboardKey>[];
  setUp(() {
    picked.clear();
    reached.clear();
  });

  Widget button() => AppMenu(
    children: [
      MenuEntry('Rename', () => picked.add('Rename')),
      MenuEntry('Delete', () => picked.add('Delete')),
    ],
    builder: (_, menu, _) =>
        TextButton(onPressed: menu.open, child: const Text('File')),
  );

  /// A window that notes every key reaching it.
  Future<void> window(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      navigatorObservers: [DialogFocus()],
      home: Scaffold(
        body: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent) reached.add(event.logicalKey);
            return KeyEventResult.ignored;
          },
          child: Column(children: [child, const TextField()]),
        ),
      ),
    ),
  );

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('the arrows walk an open menu and Enter picks a row', (
    tester,
  ) async {
    await window(tester, button());
    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.keyF);
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.enter);
    expect(picked, ['Delete']);
    expect(find.text('Delete'), findsNothing);
    expect(reached, isEmpty);
    await key(tester, LogicalKeyboardKey.keyF);
    expect(reached, [LogicalKeyboardKey.keyF], reason: 'closed, they pass');
  });

  testWidgets('Escape closes a menu, then the dialog it is in', (tester) async {
    await window(tester, const SizedBox());
    showDialog<void>(
      context: tester.element(find.byType(TextField)),
      builder: (_) => AlertDialog(content: button()),
    ).ignore();
    await tester.pumpAndSettle();
    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.text('Rename'), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byType(AlertDialog), findsNothing);
    expect(reached, isEmpty);
  });

  testWidgets('Escape closes a box’s suggestions, then the dialog it is in', (
    tester,
  ) async {
    await window(tester, const SizedBox());
    showDialog<void>(
      context: tester.element(find.byType(TextField)),
      builder: (_) => const AlertDialog(
        content: ChoiceField(
          text: '',
          options: ['Carlsen', 'Giri'],
          hint: 'Player',
        ),
      ),
    ).ignore();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ChoiceField));
    await tester.pumpAndSettle();
    expect(find.text('Giri'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.text('Giri'), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byType(AlertDialog), findsNothing);
    expect(reached, isEmpty);
  });
}
