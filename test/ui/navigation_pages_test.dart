import 'dart:ui' show Tristate;

import 'package:chess_auto_prep/ui/column_top.dart';
import 'package:chess_auto_prep/ui/list_fold.dart';
import 'package:chess_auto_prep/ui/list_sizes.dart';
import 'package:chess_auto_prep/ui/navigation_pages.dart';
import 'package:chess_auto_prep/ui/pane_tabs.dart';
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
        final tab = find.widgetWithText(TabFace, label);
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
      final listButton = find.widgetWithText(TabFace, 'Repertoires');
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

  testWidgets('the action ends the tabs\' line, or the column where that has '
      'no room, and moves no row as it comes, counts or goes', (tester) async {
    var folds = false;
    Future<void> show(double width, double scale, String? label) =>
        tester.pumpWidget(
          MaterialApp(
            theme: darkTheme(),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: ListFold(
                      hide: folds ? () {} : null,
                      child: NavigationPages(
                        action: label == null
                            ? const SizedBox.shrink()
                            : ColumnAction(
                                label: label,
                                short: 'Review',
                                tooltip: 'Review the lines due',
                                onPressed: () {},
                              ),
                        list: const Text('List content'),
                        outline: const Text('Chapter content'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    final button = find.byType(OutlinedButton);
    for (final (width, scale, beside, fold) in [
      (listColumnWidth, 1.0, true, false),
      (listColumnWidth, 1.0, true, true),
      (paneMinWidth, 1.0, false, true),
      (listColumnWidth, 1.5, false, true),
      (paneMinWidth, 1.5, false, true),
    ]) {
      folds = fold;
      await show(width, scale, null);
      final list = tester.getTopLeft(find.text('Chapter content'));
      final tab = tester.getRect(find.widgetWithText(TabFace, 'Repertoires'));
      for (final (label, said) in [
        ('Review 2', beside && fold ? 'Review' : 'Review 2'),
        ('Review 128', beside && fold ? 'Review' : 'Review 128'),
        ('Review 12345', beside ? 'Review' : 'Review 12345'),
      ]) {
        await show(width, scale, label);
        final reason = '$label in $width at $scale';
        expect(find.text(said), findsOneWidget, reason: reason);
        final place = tester.getRect(button);
        if (beside) {
          final end = width - Space.xs - (fold ? listFoldWidth : 0);
          expect(place.right, end, reason: reason);
          expect(place.center.dy, closeTo(tab.center.dy, paneTabInset));
        } else {
          expect(place.top, greaterThan(500), reason: reason);
          expect(place.right, lessThan(width), reason: reason);
        }
        expect(
          tester.getTopLeft(find.text('Chapter content')),
          list,
          reason: reason,
        );
        expect(tester.takeException(), isNull, reason: reason);
      }
    }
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
    SemanticsNode button(String label) =>
        tester.getSemantics(find.widgetWithText(TabFace, label));
    SemanticsData tab(String label) => button(label).getSemanticsData();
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
