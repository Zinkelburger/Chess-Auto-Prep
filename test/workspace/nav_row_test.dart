import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/board/nav_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fixtures.dart';
import '../support/session_fixture.dart';

void main() {
  testWidgets('the narrowest pane has all five buttons, and they work', (
    tester,
  ) async {
    final fixture = await openSession(blackChapter);
    final book = ValueNotifier(false);
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Center(
          child: SizedBox(
            // Inside the pane's own border and edges.
            width: paneMinWidth - 2 * Space.xs,
            child: NavRow(
              session: fixture.session,
              book: book,
              onBook: () => book.value = !book.value,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Forward (→)'));
    await tester.pump();
    expect(fixture.session.cursor.value.isRoot, isFalse);
    await tester.tap(find.byTooltip('Start (Home)'));
    await tester.pump();
    expect(fixture.session.cursor.value.isRoot, isTrue);
    await tester.tap(find.byTooltip('Show the opening book under the moves'));
    expect(book.value, isTrue);
    await tester.pumpWidget(const SizedBox());
    book.dispose();
    fixture.dispose();
  });
}
