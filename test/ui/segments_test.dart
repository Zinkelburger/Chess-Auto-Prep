import 'package:chess_auto_prep/ui/segments.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  testWidgets('at twice the text size a narrow choice keeps each answer on '
      'one line, whole', (tester) async {
    const answers = ['Games', 'Openings', 'Puzzles'];
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Center(
            child: SizedBox(
              width: 236,
              child: Segments<String>(
                segments: [
                  for (final answer in answers)
                    ButtonSegment(value: answer, label: Text(answer)),
                ],
                selected: 'Games',
                narrow: true,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final row = tester.getSize(find.byType(Segments<String>)).height;
    expect(row, lessThan(60), reason: 'the height of one line');
    final heights = <double>{};
    for (final answer in answers) {
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(answer), matching: find.byType(RichText)),
      );
      expect(
        text.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: answer.length),
        ),
        hasLength(1),
        reason: answer,
      );
      final shown = tester.getRect(find.text(answer));
      expect(shown.width, lessThan(236 / 3));
      heights.add(shown.height.roundToDouble());
    }
    expect(heights, hasLength(1), reason: 'one size for all of them');
  });
}
