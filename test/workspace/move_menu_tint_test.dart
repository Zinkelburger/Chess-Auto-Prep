import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/session_fixture.dart';
import 'move_tree_view_test.dart' show pumpTree;

void main() {
  testWidgets('an entry of the menu tints the moves it acts on while it is '
      'pointed at, by the pointer or the arrow keys', (tester) async {
    final fixture = await openSession('''
[Event "A"]
[Result "*"]

1. e4 e5 (1... c5 2. Nf3 d6 (2... Nc6 3. d4)) 2. Bc4 Nf6 *
''');
    addTearDown(fixture.dispose);
    await pumpTree(tester, fixture);
    List<String> tinted() => [
      for (final move in ['e4', 'e5', 'c5', 'Nf3', 'd6', 'Nc6', 'd4', 'Bc4'])
        if (tester
            .widgetList<Container>(
              find.ancestor(
                of: find.textContaining(move),
                matching: find.byType(Container),
              ),
            )
            .any(
              (box) =>
                  (box.decoration as BoxDecoration?)?.color == selectedTint,
            ))
          move,
    ];
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer();
    Future<void> pointAt(String entry) async {
      await mouse.moveTo(tester.getCenter(find.text(entry)));
      await tester.pump();
    }

    await tester.tap(find.textContaining('Nc6'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(tinted(), isEmpty);
    await pointAt('Copy line PGN');
    expect(tinted(), ['e4', 'c5', 'Nf3', 'Nc6']);
    await pointAt('Delete from here');
    expect(tinted(), ['Nc6', 'd4']);
    await pointAt('Promote variation');
    expect(tinted(), ['Nc6', 'd4']);
    await pointAt('Make main line');
    expect(tinted(), ['c5', 'Nf3', 'd6', 'Nc6', 'd4']);
    await pointAt('Copy FEN');
    expect(tinted(), isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(tinted(), ['Nc6', 'd4'], reason: 'on Promote variation');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Copy FEN'), findsNothing);
    expect(tinted(), isEmpty);
  });
}
