import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/ui/app_menu.dart';
import 'package:chess_auto_prep/ui/menu_entry.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opens the menu of the list row that [row] is in, as a user does: with a
/// right click.
Future<void> openRowMenu(WidgetTester tester, Finder row) async {
  await tester.tap(row, buttons: kSecondaryButton);
  await tester.pumpAndSettle();
}

/// Takes [label] from the menu of the list row that [row] is in.
Future<void> chooseFromRow(
  WidgetTester tester,
  Finder row,
  String label,
) async {
  await openRowMenu(tester, row);
  await tester.tap(find.widgetWithText(MenuItemButton, label));
  await tester.pumpAndSettle();
}

/// [child] under a button that opens [actions], as the top bar has them over
/// a panel that is shown here without its window.
class UnderMenu extends StatelessWidget {
  const UnderMenu({super.key, required this.actions, required this.child});

  final List<AppAction> Function(BuildContext context) actions;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _Opened(actions: actions),
      Expanded(child: child),
    ],
  );
}

/// The rows are asked for as the menu opens, as the top bar does.
class _Opened extends StatefulWidget {
  const _Opened({required this.actions});

  final List<AppAction> Function(BuildContext context) actions;

  @override
  State<_Opened> createState() => _OpenedState();
}

class _OpenedState extends State<_Opened> {
  var _open = false;

  @override
  Widget build(BuildContext context) => AppMenu(
    onOpen: () => setState(() => _open = true),
    onClose: () => setState(() => _open = false),
    children: [if (_open) ...menuEntries(widget.actions(context))],
    builder: (_, menu, _) =>
        TextButton(onPressed: menu.open, child: const Text('Menu')),
  );
}

/// Opens the menu of an [UnderMenu].
Future<void> openMenuOver(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(TextButton, 'Menu'));
  await tester.pumpAndSettle();
}

/// Takes [label] from the menu of an [UnderMenu].
Future<void> chooseOver(WidgetTester tester, String label) async {
  await openMenuOver(tester);
  await tester.tap(find.widgetWithText(MenuItemButton, label));
  await tester.pumpAndSettle();
}
