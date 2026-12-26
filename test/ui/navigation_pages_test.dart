import 'dart:ui' show Tristate;

import 'package:chess_auto_prep/ui/navigation_pages.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  testWidgets(
    'both navigation tabs fit at 130% and remain keyboard reachable',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: const Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: SizedBox(
                key: ValueKey('navigation-rail'),
                width: 260,
                child: NavigationPages(
                  list: Text('List content'),
                  outline: Text('Chapter content'),
                ),
              ),
            ),
          ),
        ),
      );
      final rail = tester.getRect(
        find.byKey(const ValueKey('navigation-rail')),
      );
      for (final label in ['Repertoires', 'Chapters']) {
        final tab = find.widgetWithText(TextButton, label);
        final bounds = tester.getRect(tab);
        expect(bounds.left, greaterThanOrEqualTo(rail.left));
        expect(bounds.right, lessThanOrEqualTo(rail.right));
        expect(tab.hitTestable(), findsOneWidget);
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(
          find.text(label == 'Chapters' ? 'Chapter content' : 'List content'),
          findsOneWidget,
        );
      }
      final listButton = find.widgetWithText(TextButton, 'Repertoires');
      Focus.of(
        tester.element(
          find.descendant(of: listButton, matching: find.byType(Text)),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('List content'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the action ends the tabs\' line, and has its own where the '
      'column has no room beside them', (tester) async {
    const action = ValueKey('action');
    Future<void> show(double width) => tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: const NavigationPages(
                action: SizedBox(key: action, width: 76, height: 24),
                list: Text('List content'),
                outline: Text('Chapter content'),
              ),
            ),
          ),
        ),
      ),
    );
    Rect tab() =>
        tester.getRect(find.widgetWithText(TextButton, 'Repertoires'));
    Rect button() => tester.getRect(find.byKey(action));
    await show(260);
    expect(button().right, 260 - Space.xs);
    expect(button().center.dy, tab().center.dy);
    await show(paneMinWidth);
    expect(button().top, greaterThanOrEqualTo(tab().bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'switching navigation preserves search and excludes hidden focus',
    (tester) async {
      final listFocus = FocusNode();
      final outlineFocus = FocusNode();
      addTearDown(listFocus.dispose);
      addTearDown(outlineFocus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: darkTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 260,
              child: NavigationPages(
                list: TextField(
                  key: const ValueKey('list-search'),
                  focusNode: listFocus,
                ),
                outline: TextField(
                  key: const ValueKey('chapter-search'),
                  focusNode: outlineFocus,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('chapter-search')), findsOneWidget);
      expect(listFocus.canRequestFocus, isFalse);
      await tester.enterText(
        find.byKey(const ValueKey('chapter-search')),
        'Sicilian',
      );
      await tester.tap(find.text('Repertoires'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('list-search')), findsOneWidget);
      expect(outlineFocus.canRequestFocus, isFalse);
      await tester.enterText(
        find.byKey(const ValueKey('list-search')),
        'White',
      );
      await tester.tap(find.text('Chapters'));
      await tester.pumpAndSettle();
      expect(find.text('Sicilian'), findsOneWidget);
      await tester.tap(find.text('Repertoires'));
      await tester.pumpAndSettle();
      expect(find.text('White'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('parent can reset navigation and rename the retained list tab', (
    tester,
  ) async {
    var selected = 1;
    var label = 'Repertoires';
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return SizedBox(
                width: 260,
                child: NavigationPages(
                  selected: selected,
                  onSelected: (next) => setState(() => selected = next),
                  listLabel: label,
                  list: const Text('List content'),
                  outline: const Text('Chapter content'),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Repertoires'));
    await tester.pumpAndSettle();
    expect(selected, 0);
    expect(find.text('List content'), findsOneWidget);
    update(() {
      selected = 1;
      label = 'Positions';
    });
    await tester.pumpAndSettle();
    expect(find.text('Positions'), findsOneWidget);
    expect(find.text('Chapter content'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the open page\'s tab is the one said to be selected, and the '
      'tabs are read once', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: const Scaffold(
          body: SizedBox(
            width: 260,
            child: NavigationPages(
              action: SizedBox(width: 34),
              list: Text('List content'),
              outline: Text('Chapter content'),
            ),
          ),
        ),
      ),
    );
    // The tab's own node is the button's parent, which says it is selected.
    SemanticsNode button(String label) =>
        tester.getSemantics(find.widgetWithText(TextButton, label));
    SemanticsData tab(String label) => button(label).parent!.getSemanticsData();
    expect(tab('Chapters').flagsCollection.isSelected, Tristate.isTrue);
    expect(
      tab('Repertoires').flagsCollection.isSelected,
      isNot(Tristate.isTrue),
    );
    expect(tab('Chapters').tooltip, isEmpty);
    expect(button('Chapters').getSemanticsData().tooltip, isEmpty);
    semantics.dispose();
  });
}
