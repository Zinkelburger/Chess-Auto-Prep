// The column beside the Bughouse boards: the game row of a game without
// tags, and the score and search size in the engine bar.
import 'package:chess_auto_prep/features/bughouse/bughouse_lab.dart';
import 'package:chess_auto_prep/features/bughouse/bughouse_screen.dart';
import 'package:chess_auto_prep/features/bughouse/lab_engine.dart';
import 'package:chess_auto_prep/features/bughouse/lab_lines.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_fonts.dart';
import '../../support/scripted_bughouse.dart';

void main() {
  late BughouseLab lab;
  late LabEngine engine;

  void build() {
    lab = BughouseLab();
    engine = scriptedLabEngine(lab);
    addTearDown(() {
      engine.dispose();
      lab.dispose();
    });
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: BughouseScreen(lab: lab, engine: engine),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'the bar names Hivemind 3, what it runs on and the size of the search',
    (tester) async {
      build();
      await pump(tester);
      expect(find.text('Hivemind 3'), findsOneWidget);
      engine
        ..open()
        ..toggle();
      await tester.pumpAndSettle();
      expect(find.text('Hivemind 3 · CPU · 200 nodes'), findsOneWidget);
      lab.showBoards(LabBoards.two);
      await tester.pumpAndSettle();
      expect(find.text('Hivemind 3 · CPU · 400 nodes'), findsOneWidget);
      // Two boards, both teams on move: the bar's score is their mean, and
      // says so.
      expect(find.byTooltip(scoreHint(single: false)), findsOneWidget);
    },
  );

  testWidgets('a file whose first game has no tags still steps through its '
      'games', (tester) async {
    // Whether the count fits in whole depends on the app's own letters.
    await tester.runAsync(loadAppFonts);
    build();
    lab.pasteMoves(
      '1A. e4 1a. e5 *\n\n[Event "Club night"]\n\n1A. d4 1a. d5 *\n',
      file: 'night.bpgn',
    );
    expect(lab.game, isNull);
    expect(lab.gameCount, 2);
    await pump(tester);
    expect(find.text('of 2'), findsOneWidget);
  });

  testWidgets('the bar shows the score once the engine has searched', (
    tester,
  ) async {
    build();
    await pump(tester);
    final bar = find.byTooltip(scoreHint(single: true));
    expect(bar, findsNothing, reason: 'an engine that is off has no score');
    engine
      ..open()
      ..toggle();
    await tester.pumpAndSettle();
    final score = tester
        .widget<Text>(
          find.descendant(of: bar.first, matching: find.byType(Text)).first,
        )
        .data!;
    expect(score, isNotEmpty);
    // The same score heads the best line under it.
    expect(find.text(score), findsAtLeastNWidgets(2));
  });
}
