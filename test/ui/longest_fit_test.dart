// The longest wording that fits is measured as it is drawn: with the spacing
// the text around it has.
import 'package:chess_auto_prep/ui/longest_fit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('what is chosen is never cut short', (tester) async {
    // Six letters of 10 fit in 62; with 1 between them only five do.
    await tester.pumpWidget(
      const MaterialApp(
        home: DefaultTextStyle(
          style: TextStyle(letterSpacing: 1),
          child: Center(
            child: SizedBox(
              width: 62,
              child: LongestFit(
                choices: ['abcdef', 'bcdef', 'f'],
                style: TextStyle(fontSize: 10),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('bcdef'), findsOneWidget);
  });

  testWidgets('on two lines, what needs a third gives way to the next', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DefaultTextStyle(
          style: TextStyle(fontSize: 10),
          child: Center(
            child: SizedBox(
              width: 42,
              child: LongestFit(
                lines: 2,
                choices: ['abcd efgh ijkl', 'abcd ijkl', 'l'],
                style: null,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('abcd ijkl'), findsOneWidget);
  });
}
