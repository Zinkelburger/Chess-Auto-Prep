import 'package:chess_auto_prep/features/trainer/lesson_view.dart';
import 'package:chess_auto_prep/features/trainer/training_home.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/workspace/analysis/training_analysis_pane.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/repertoire_sides.dart';
import '../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  Future<void> open(WidgetTester tester) async {
    await w.pumpShell(tester);
    await w.requests.open(kidMain);
    w.requests.toTrain();
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Train takes the chapter on the board, and Learn starts it at once',
    (tester) async {
      await open(tester);
      expect(find.byType(TrainingHome), findsOneWidget);
      expect(w.lineTrainer.selection.scope, TrainScope.chapter);
      expect(w.lineTrainer.selection.chapter, kidMain);
      await tester.tap(find.textContaining('Learn '));
      await tester.pumpAndSettle();
      expect(find.byType(LessonView), findsOneWidget);
      expect(w.lineTrainer.lesson!.left, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'analysis stays beside Train and returning restores the lesson position',
    (tester) async {
      await open(tester);
      await tester.tap(find.textContaining('Learn '));
      await tester.pumpAndSettle();
      final lesson = w.lineTrainer.lesson!;
      final fen = lesson.drill.fen;
      await tester.tap(find.text('Study position'));
      await tester.pumpAndSettle();
      expect(w.requests.training, isTrue);
      expect(lesson.suspended, isTrue);
      expect(w.session.isScratch, isTrue);
      expect(w.session.cursor.fen, fen);
      expect(find.byType(TrainingAnalysisPane), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(w.lineTrainer.lesson, same(lesson));
      expect(lesson.suspended, isFalse);
      expect(w.lineTrainer.board.value!.fen, fen);
      expect(find.text('Reveal help and study'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a close the window stays open after keeps the sitting', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.textContaining('Learn '));
    await tester.pumpAndSettle();
    final lesson = w.lineTrainer.lesson!;
    w.parts.prepareToClose();
    await tester.pumpAndSettle();
    expect(w.lineTrainer.board.value, isNull, reason: 'no moves while closing');
    w.parts.resumeAfterClose();
    await tester.pumpAndSettle();
    expect(w.lineTrainer.lesson, same(lesson));
    expect(lesson.suspended, isFalse);
    expect(find.byType(LessonView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
