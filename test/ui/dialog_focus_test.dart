import 'package:chess_auto_prep/ui/app_menu.dart';
import 'package:chess_auto_prep/ui/dialog_focus.dart';
import 'package:chess_auto_prep/ui/menu_entry.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var reached = 0;
  setUp(() => reached = 0);

  /// A window that counts the keys reaching it, with a row's menu and a
  /// button that opens [dialog].
  Future<void> window(WidgetTester tester, Widget dialog) => tester.pumpWidget(
    MaterialApp(
      theme: darkTheme(),
      navigatorObservers: [DialogFocus()],
      home: Scaffold(
        body: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                reached++,
          },
          child: Focus(
            autofocus: true,
            child: Row(
              children: [
                AppMenu(
                  children: [MenuEntry('Rename', () {})],
                  builder: (_, menu, _) => TextButton(
                    onPressed: menu.open,
                    child: const Text('File'),
                  ),
                ),
                Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => dialog,
                    ),
                    child: const Text('Settings'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> leaves(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(reached, 0, reason: 'the key is not the window’s');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(reached, 1, reason: 'the window has its keys again');
  }

  testWidgets('a dialog opened by the click that closed a menu has the keys', (
    tester,
  ) async {
    await window(tester, const AlertDialog(content: Text('Look')));
    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final menu = tester.element(find.text('Rename'));
    expect(Focus.of(menu).hasFocus, isTrue, reason: 'the row is lit');
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await leaves(tester);
  });

  testWidgets('a dialog whose field lets go of the focus keeps the keys', (
    tester,
  ) async {
    await window(
      tester,
      AlertDialog(
        content: const TextField(autofocus: true),
        actions: [
          Builder(
            builder: (context) => TextButton(
              onPressed: () => FocusScope.of(context).unfocus(),
              child: const Text('Download'),
            ),
          ),
        ],
      ),
    );
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    await leaves(tester);
  });
}
