// The row over the window, on its own: the list toggle, Back and Forward,
// the mode menu, the menus beside it and what is running.
import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/app/top_bar.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/ui/app_icons.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';

void main() {
  late List<TopMenu> menus;
  late List<AppAction> actions;
  late int asked;
  late List<String> did;
  late ValueNotifier<int> changes;
  setUp(() {
    menus = const [TopMenu.file, TopMenu.board, TopMenu.view];
    actions = [];
    asked = 0;
    did = [];
    changes = ValueNotifier(0);
  });
  tearDown(() => changes.dispose());

  Future<void> bar(
    WidgetTester tester, {
    bool listShown = true,
    bool hasList = true,
    String? backTo,
    String? forwardTo,
    String? activity,
    Listenable? heard,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: TopBar(
            mode: Mode.pgnViewer,
            onMode: (mode) => did.add(mode.name),
            backTo: backTo,
            forwardTo: forwardTo,
            onBack: () => did.add('back'),
            onForward: () => did.add('forward'),
            onSettings: () {},
            listShown: listShown,
            onToggleList: hasList ? () {} : null,
            menus: () => menus,
            actions: () {
              asked++;
              return actions;
            },
            actionsChange: heard ?? changes,
            activity: activity,
            onActivity: () => did.add('activity'),
          ),
        ),
      ),
    );
  }

  VoidCallback? press(WidgetTester tester, String tooltip) => tester
      .widget<IconButton>(
        find.ancestor(
          of: find.byTooltip(tooltip),
          matching: find.byType(IconButton),
        ),
      )
      .onPressed;

  testWidgets('the list toggle is always first, and off with no list', (
    tester,
  ) async {
    await bar(tester);
    final place = tester.getRect(find.byTooltip('Hide the list'));
    final after = tester.getRect(find.byTooltip('Back (Alt+←)'));
    expect(place.right, lessThanOrEqualTo(after.left));
    await bar(tester, listShown: false);
    expect(tester.getRect(find.byTooltip('Show the list')), place);
    await bar(tester, hasList: false);
    expect(press(tester, 'Hide the list'), isNull);
    expect(tester.getRect(find.byTooltip('Back (Alt+←)')), after);
  });

  testWidgets('everything has its room with large text in a small window', (
    tester,
  ) async {
    await tester.runAsync(loadAppFonts);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    menus = const [
      TopMenu.file,
      TopMenu.board,
      TopMenu.repertoire,
      TopMenu.view,
    ];
    await bar(tester, activity: 'Review of your games');
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byTooltip('Settings (Ctrl+,)')).right,
      lessThanOrEqualTo(1200),
    );
    expect(
      tester.getRect(find.byTooltip('Hide the list')).right,
      lessThanOrEqualTo(tester.getRect(find.byTooltip('Back (Alt+←)')).left),
    );
  });

  testWidgets('Back and Forward say where they go, and are off with nowhere '
      'to go', (tester) async {
    await bar(tester);
    expect(press(tester, 'Back (Alt+←)'), isNull);
    expect(press(tester, 'Forward (Alt+→)'), isNull);
    await bar(tester, backTo: 'Main', forwardTo: 'Sidelines');
    await tester.tap(find.byTooltip('Back to Main (Alt+←)'));
    await tester.tap(find.byTooltip('Forward to Sidelines (Alt+→)'));
    expect(did, ['back', 'forward']);
  });

  testWidgets('what is running is a button to it, and absent when nothing '
      'is', (tester) async {
    await bar(tester);
    expect(find.textContaining('running'), findsNothing);
    await bar(tester, activity: 'Search');
    await tester.tap(find.text('Search · running'));
    expect(did, ['activity']);
  });

  testWidgets('the gear keeps its place while something runs', (tester) async {
    await bar(tester);
    final gear = tester.getRect(find.byTooltip('Settings (Ctrl+,)'));
    await bar(tester, activity: 'Expectimax search');
    expect(tester.getRect(find.byTooltip('Settings (Ctrl+,)')), gear);
    expect(
      tester.getRect(find.text('Expectimax search · running')).right,
      lessThan(gear.left),
    );
  });

  testWidgets('the mode menu ticks the mode on, and lines every name up', (
    tester,
  ) async {
    await bar(tester);
    await tester.tap(find.text(Mode.pgnViewer.label));
    await tester.pumpAndSettle();
    final ticked = find.ancestor(
      of: find.byIcon(AppIcons.tick),
      matching: find.byType(MenuItemButton),
    );
    expect(
      find.descendant(of: ticked, matching: find.text(Mode.pgnViewer.label)),
      findsOneWidget,
    );
    expect(find.byIcon(AppIcons.tick), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(Mode.study.label)).dx,
      tester
          .getTopLeft(
            find.descendant(
              of: ticked,
              matching: find.text(Mode.pgnViewer.label),
            ),
          )
          .dx,
    );
  });

  group('the menus', () {
    Finder button(TopMenu menu) => find.byKey(ValueKey(menu));
    Future<void> open(WidgetTester tester, TopMenu menu) async {
      await tester.tap(button(menu));
      await tester.pumpAndSettle();
    }

    setUp(
      () => actions = [
        AppAction('Open', () => did.add('Open'), menu: TopMenu.file),
        AppAction('Flip board', () {}, menu: TopMenu.board, shortcut: 'F'),
        const AppAction('Copy FEN', null, menu: TopMenu.board),
        AppAction('Full screen', () {}, menu: TopMenu.view),
      ],
    );

    testWidgets('are not asked what they offer until one opens', (
      tester,
    ) async {
      await bar(tester);
      changes.value++;
      await tester.pump();
      expect(asked, 0);
      await open(tester, TopMenu.board);
      expect(find.text('Flip board'), findsOneWidget);
    });

    testWidgets('each show their own rows, with the key and no symbol', (
      tester,
    ) async {
      await bar(tester);
      await open(tester, TopMenu.board);
      expect(find.byType(MenuItemButton), findsNWidgets(2));
      expect(find.text('F'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(MenuItemButton),
          matching: find.byType(Icon),
        ),
        findsNothing,
      );
      await open(tester, TopMenu.board);
      expect(find.byType(MenuItemButton), findsNothing);
      await open(tester, TopMenu.file);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(did, ['Open']);
    });

    testWidgets('one open, the pointer over the next turns to it, and a '
        'click there leaves it open', (tester) async {
      await bar(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: tester.getCenter(button(TopMenu.board)));
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsNothing, reason: 'none open');

      await mouse.moveTo(tester.getCenter(button(TopMenu.file)));
      await mouse.down(tester.getCenter(button(TopMenu.file)));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
      await mouse.moveTo(tester.getCenter(button(TopMenu.board)));
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsNothing);
      expect(find.text('Flip board'), findsOneWidget);
      for (final shown in [true, false]) {
        await mouse.down(tester.getCenter(button(TopMenu.board)));
        await mouse.up();
        await tester.pumpAndSettle();
        expect(
          find.text('Flip board'),
          shown ? findsOneWidget : findsNothing,
          reason: shown ? 'opened just now' : 'a second click',
        );
      }
    });

    testWidgets('→ and ← go to the menu beside, round the ends', (
      tester,
    ) async {
      await bar(tester);
      await open(tester, TopMenu.file);
      for (final (key, label) in [
        (LogicalKeyboardKey.arrowRight, 'Flip board'),
        (LogicalKeyboardKey.arrowRight, 'Full screen'),
        (LogicalKeyboardKey.arrowRight, 'Open'),
        (LogicalKeyboardKey.arrowLeft, 'Full screen'),
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
      }
      expect(find.byType(MenuItemButton), findsOneWidget);
    });

    testWidgets('shut, an arrow on a menu’s button opens none', (tester) async {
      await bar(tester);
      Focus.of(tester.element(find.text('View'))).requestFocus();
      await tester.pump();
      for (final key in [
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowLeft,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(find.byType(MenuItemButton), findsNothing);
      }
    });

    testWidgets('come and go with what there is, an open one too', (
      tester,
    ) async {
      await bar(tester);
      await open(tester, TopMenu.board);
      menus = const [TopMenu.file, TopMenu.view];
      changes.value++;
      await tester.pumpAndSettle();
      expect(button(TopMenu.board), findsNothing);
      expect(find.byType(MenuItemButton), findsNothing);
      menus = const [TopMenu.file, TopMenu.game, TopMenu.view];
      changes.value++;
      await tester.pumpAndSettle();
      expect(button(TopMenu.game), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('keep up while open, even when what they hear is replaced', (
      tester,
    ) async {
      await bar(tester);
      await open(tester, TopMenu.file);
      actions = [AppAction('Save', () {}, menu: TopMenu.file)];
      changes.value++;
      await tester.pump();
      expect(find.text('Save'), findsOneWidget);
      final other = ValueNotifier(0);
      addTearDown(other.dispose);
      await bar(tester, heard: other);
      actions = [AppAction('Undo', () {}, menu: TopMenu.file)];
      other.value++;
      await tester.pump();
      expect(find.text('Undo'), findsOneWidget);
    });
  });
}
