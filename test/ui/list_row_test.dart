// One row of a list, its column's header and the dialog that picks one of
// many: the fills, where the words sit, and how the menu opens.
import 'package:chess_auto_prep/ui/choice_dialog.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/ui/list_sizes.dart';
import 'package:chess_auto_prep/ui/pane_header.dart';
import 'package:chess_auto_prep/ui/row_actions.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/menus.dart';

Future<void> _show(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: darkTheme(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 300, child: child),
      ),
    ),
  ),
);

void main() {
  group('a list row', () {
    Color? fill(WidgetTester tester) => tester
        .widget<Material>(
          find.descendant(
            of: find.byType(ListRow),
            matching: find.byType(Material),
          ),
        )
        .color;

    testWidgets('is clear unless it is the one open or picked', (tester) async {
      await _show(tester, const ListRow(child: Text('Najdorf')));
      expect(fill(tester), Colors.transparent);
      await _show(tester, const ListRow(picked: true, child: Text('Najdorf')));
      expect(fill(tester), selectedTint);
      await _show(
        tester,
        const ListRow(selected: true, picked: true, child: Text('Najdorf')),
      );
      final scheme = Theme.of(tester.element(find.text('Najdorf'))).colorScheme;
      expect(fill(tester), scheme.secondaryContainer);
    });

    testWidgets('its words start a step in and end one before the edge, with '
        'a menu or without, and nothing on it says there is one', (
      tester,
    ) async {
      for (final menu in [
        null,
        [rowAction('Rename', () {})],
      ]) {
        await _show(
          tester,
          ListRow(menu: menu, child: const SizedBox.expand()),
        );
        final row = tester.getRect(find.byType(ListRow));
        final words = tester.getRect(find.byType(SizedBox).last);
        expect(words.left - row.left, Space.m);
        expect(row.right - words.right, Space.m);
        expect(find.byType(IconButton), findsNothing);
      }
    });

    testWidgets('its words stand in the middle of it, with a menu or '
        'without', (tester) async {
      for (final menu in [
        null,
        [rowAction('Rename', () {})],
      ]) {
        await _show(tester, ListRow(menu: menu, child: const Text('Najdorf')));
        expect(
          tester.getCenter(find.text('Najdorf')).dy,
          moreOrLessEquals(
            tester.getCenter(find.byType(ListRow)).dy,
            epsilon: 0.5,
          ),
        );
      }
    });

    testWidgets('a right click opens its menu where the pointer is', (
      tester,
    ) async {
      await _show(
        tester,
        ListRow(
          menu: [rowAction('Rename', () {})],
          child: const Text('Najdorf'),
        ),
      );
      final at = tester.getCenter(find.text('Najdorf'));
      await tester.tapAt(at, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(
        (tester.getTopLeft(find.text('Rename')) - at).distance,
        lessThan(60),
      );
    });

    testWidgets('a right click on a row without a menu opens nothing', (
      tester,
    ) async {
      await _show(tester, const ListRow(child: Text('Najdorf')));
      await tester.tapAt(
        tester.getCenter(find.text('Najdorf')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsNothing);
    });

    testWidgets('its menu goes when the row has none any more', (tester) async {
      Future<void> row({required bool withMenu}) => _show(
        tester,
        ListRow(
          onTap: () {},
          menu: withMenu ? [rowAction('Rename', () {})] : null,
          child: const Text('Najdorf'),
        ),
      );
      await row(withMenu: true);
      await openRowMenu(tester, find.text('Najdorf'));
      expect(find.text('Rename'), findsOneWidget);
      await row(withMenu: false);
      await tester.pumpAndSettle();
      await row(withMenu: true);
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsNothing);
      await openRowMenu(tester, find.text('Najdorf'));
      expect(find.text('Rename'), findsOneWidget);
    });

    testWidgets('a screen reader opens its menu from the row', (tester) async {
      final semantics = tester.ensureSemantics();
      await _show(
        tester,
        ListRow(
          onTap: () {},
          menu: [rowAction('Rename', () {})],
          menuTooltip: 'Chapter actions',
          child: const Text('Najdorf'),
        ),
      );
      final row = find.semantics.byLabel('Najdorf');
      expect(
        row,
        isSemantics(
          hasTapAction: true,
          customActions: [
            const CustomSemanticsAction(label: 'Chapter actions'),
          ],
        ),
      );
      tester.semantics.customAction(
        row,
        const CustomSemanticsAction(label: 'Chapter actions'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      semantics.dispose();
    });

    for (final (name, keys) in [
      ('Shift+F10', [LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.f10]),
      ('the Menu key', [LogicalKeyboardKey.contextMenu]),
    ]) {
      testWidgets('$name on the row opens its menu under it', (tester) async {
        await _show(
          tester,
          ListRow(
            onTap: () {},
            menu: [rowAction('Rename', () {})],
            child: const Text('Najdorf'),
          ),
        );
        Focus.of(tester.element(find.text('Najdorf'))).requestFocus();
        await tester.pump();
        for (final key in keys) {
          await tester.sendKeyDownEvent(key);
        }
        for (final key in keys.reversed) {
          await tester.sendKeyUpEvent(key);
        }
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('Rename')).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(find.byType(ListRow)).dy),
        );
      });
    }
  });

  group('a column header', () {
    testWidgets('its name starts a step in, or right after the way back', (
      tester,
    ) async {
      await _show(tester, const PaneHeader('Repertoires'));
      final header = tester.getRect(find.byType(PaneHeader));
      expect(
        tester.getTopLeft(find.text('Repertoires')).dx,
        header.left + Space.m,
      );
      await _show(
        tester,
        const PaneHeader(
          'Chapters',
          leading: SizedBox(key: ValueKey('back'), width: 20, height: 20),
        ),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('back'))).dx,
        header.left,
      );
      expect(
        tester.getTopLeft(find.text('Chapters')).dx,
        tester.getTopRight(find.byKey(const ValueKey('back'))).dx,
      );
    });

    testWidgets('its controls follow the name after a small gap, in '
        'a line as tall as every column\'s', (tester) async {
      await _show(
        tester,
        const PaneHeader(
          'Repertoires',
          actions: [SizedBox(key: ValueKey('add'), width: 20, height: 30)],
        ),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('add'))).dx,
        tester.getTopRight(find.text('Repertoires')).dx + Space.xs,
      );
      expect(tester.getSize(find.byType(PaneHeader)).height, columnLineHeight);
    });

    testWidgets('a count ends a step from the edge, or a small one from its '
        'control', (tester) async {
      await _show(tester, const CountLine('12 of 340'));
      final line = tester.getRect(find.byType(CountLine));
      expect(
        line.right - tester.getRect(find.text('12 of 340')).right,
        Space.m,
      );
      await _show(
        tester,
        const CountLine(
          '12 of 340',
          action: SizedBox(key: ValueKey('filter'), width: 20, height: 20),
        ),
      );
      expect(
        line.right -
            tester.getTopRight(find.byKey(const ValueKey('filter'))).dx,
        Space.xs,
      );
    });
  });

  group('the choice dialog', () {
    late List<String?> answers;

    Future<void> ask(
      WidgetTester tester,
      List<String> options, {
      String Function(String name)? typed,
    }) async {
      answers = [];
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answers.add(
                await showChoiceDialog<String>(
                  context,
                  title: 'Add to repertoire',
                  options: options,
                  label: (option) => option,
                  hint: 'Search repertoires',
                  empty: 'No repertoires yet.',
                  typed: typed,
                ),
              ),
              child: const Text('Ask'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Ask'));
      await tester.pumpAndSettle();
    }

    const options = ["King's Indian", 'Najdorf', 'Nimzo-Indian'];

    testWidgets('opens with every option and the caret in its search', (
      tester,
    ) async {
      await ask(tester, options);
      for (final option in options) {
        expect(find.text(option), findsOneWidget);
      }
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.focusNode.hasFocus, isTrue);
    });

    testWidgets('typing filters, and Enter takes the one thing left', (
      tester,
    ) async {
      await ask(tester, options);
      await tester.enterText(find.byType(TextField), 'indian');
      await tester.pump();
      expect(find.text('Najdorf'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(answers, isEmpty, reason: 'two are left');
      await tester.enterText(find.byType(TextField), 'NIMZO');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(answers, ['Nimzo-Indian']);
    });

    testWidgets('a list that takes new things offers the name typed, unless '
        'an option is called that', (tester) async {
      String fresh(String name) => 'New “$name”';
      await ask(tester, options, typed: fresh);
      expect(find.textContaining('New “'), findsNothing);
      await tester.enterText(find.byType(TextField), 'najdorf');
      await tester.pump();
      expect(find.text('Najdorf'), findsOneWidget);
      expect(find.text('New “najdorf”'), findsNothing, reason: 'it exists');
      await tester.enterText(find.byType(TextField), ' Grob ');
      await tester.pump();
      expect(find.textContaining('Nothing matches'), findsNothing);
      expect(find.text('New “Grob”'), findsOneWidget);
      // The only thing left, so Enter takes it.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(answers, ['New “Grob”']);
      // Beside the options the letters match, it is the last one.
      await ask(tester, options, typed: fresh);
      await tester.enterText(find.byType(TextField), 'indian');
      await tester.pump();
      expect(
        tester.getTopLeft(find.text('New “indian”')).dy,
        greaterThan(tester.getTopLeft(find.text('Nimzo-Indian')).dy),
      );
    });

    testWidgets('says why the list is empty: nothing at all, or nothing that '
        'matches', (tester) async {
      await ask(tester, const []);
      expect(find.text('No repertoires yet.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(answers, [null]);
      await ask(tester, options);
      await tester.enterText(find.byType(TextField), 'grob');
      await tester.pump();
      final message = find.text('Nothing matches "grob".');
      expect(message, findsOneWidget);
      expect(
        tester.getTopLeft(message).dx,
        tester.getTopLeft(find.byType(TextField)).dx,
      );
    });
  });
}
