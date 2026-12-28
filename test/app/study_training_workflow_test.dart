import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/pgn/study.dart';
import 'package:chess_auto_prep/features/trainer/lesson_view.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/study_files.dart';
import 'package:chess_auto_prep/ui/app_icons.dart';
import 'package:chess_auto_prep/ui/column_top.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/repertoire_sides.dart';
import '../support/scripted_store.dart';
import '../support/study_fixture.dart';
import '../support/window_fixture.dart';

void main() {
  testWidgets(
    'missing sides can be filled without changing the board and chapter scope survives edits',
    (tester) async {
      final w = WindowFixture();
      addTearDown(w.dispose);
      final ref = studyRef('Openings');
      w.store.documents[ref] = Opened(
        threeChapterStudy,
        scriptedRevision(threeChapterStudy),
      );
      w.studyFiles.listing = StudiesListed([ref]);
      await w.pumpShell(tester);
      await w.requests.openStudy(ref, chapter: 1);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ColumnAction, 'Train'));
      await tester.pumpAndSettle();
      expect(w.lineTrainer.state, isA<TrainerEmpty>());
      expect(find.text('3 chapters need a training side.'), findsOneWidget);
      await tester.tap(find.text('Training sides'));
      await tester.pumpAndSettle();
      expect(find.text('Unreadable chapter'), findsNothing);
      await tester.tap(find.text('White').at(0));
      await tester.pump();
      await tester.tap(find.text('White').at(1));
      await tester.pump();
      await tester.tap(find.text('Save sides'));
      await tester.pumpAndSettle();
      expect((w.lineTrainer.state as TrainerReady).lines, hasLength(2));
      expect(find.text('1 chapter needs a training side.'), findsOneWidget);
      await tester.tap(find.text('Training sides'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set missing to White'));
      await tester.pump();
      await tester.tap(find.text('Save sides'));
      await tester.pumpAndSettle();
      expect((w.lineTrainer.state as TrainerReady).lines, hasLength(3));
      expect(find.textContaining('need a training side'), findsNothing);
      expect(find.textContaining('needs a training side'), findsNothing);
      // With nothing missing it is among the training options.
      expect(find.text('Training sides'), findsNothing);
      await tester.tap(find.byTooltip('Training options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Training sides'));
      await tester.pumpAndSettle();
      expect(find.text('Choose training sides'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        w.lineTrainer.studyDocument!.lines.map(studyOrientation),
        everyElement(Side.white),
      );
      await tester.ensureVisible(find.text('This chapter'));
      await tester.tap(find.text('This chapter'));
      await tester.pumpAndSettle();
      expect((w.lineTrainer.state as TrainerReady).lines.single.game, 1);
      final document = w.lineTrainer.studyDocument!;
      expect(w.lineTrainer.setStudySides(document, {1: Side.black}), isNull);
      await tester.pumpAndSettle();
      expect((w.lineTrainer.state as TrainerReady).lines.single.game, 1);
      expect(
        (w.lineTrainer.state as TrainerReady).lines.single.side,
        Side.black,
      );
      expect(
        studyOrientation(w.lineTrainer.studyDocument!.lines[1]),
        Side.white,
      );
      expect(w.lineTrainer.setStudySides(document, {0: Side.black}), isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Edit exposes position glyphs, and quiz markers once they are asked '
    'for',
    (tester) async {
      final w = WindowFixture();
      addTearDown(w.dispose);
      final ref = studyRef('Endgames');
      w.store.documents[ref] = Opened(
        twoChapterStudy,
        scriptedRevision(twoChapterStudy),
      );
      w.studyFiles.listing = StudiesListed([ref]);
      await w.pumpShell(tester);
      await w.requests.openStudy(ref);
      await tester.pumpAndSettle();
      w.session.cursor.goTo(NodePath.of([0]));
      await tester.pumpAndSettle();
      // Study opens on Edit; Read puts the tools away.
      expect(find.byTooltip('Good move'), findsOneWidget);
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Good move'), findsNothing);
      expect(find.text('Quiz starts here'), findsNothing);
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Good move'));
      await tester.tap(find.byTooltip('Judge the position'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('White is better'));
      await tester.pumpAndSettle();
      expect(find.text('Quiz starts here'), findsNothing);
      await w.settings.update(w.settings.value.copyWith(quizMarkers: true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quiz starts here'));
      await tester.tap(find.text('Quiz ends here'));
      await tester.pumpAndSettle();
      expect(w.session.cursor.currentMove!.nags, containsAll([1, 16]));
      expect(w.session.cursor.currentMove!.comment, contains('[%tstart]'));
      expect(w.session.cursor.currentMove!.comment, contains('[%tend]'));
      w.session.cursor.goTo(NodePath.of([0, 0]));
      await tester.pump();
      await tester.tap(find.text('Quiz ends here'));
      await tester.pumpAndSettle();
      expect(w.session.cursor.currentMove!.comment, contains('[%tend]'));
      expect(
        w.session.cursor.currentMove!.comment,
        isNot(contains('[%tstart]')),
      );
      w.session.cursor.goTo(const NodePath.root());
      await tester.pump();
      expect(find.text('Quiz ends here'), findsNothing);
      w.session.cursor.goTo(NodePath.of([0]));
      await tester.pump();
      expect(find.text('Quiz ends here'), findsOneWidget);
      await w.settings.update(w.settings.value.copyWith(quizMarkers: false));
      await tester.pumpAndSettle();
      expect(find.text('Quiz ends here'), findsNothing);
      expect(w.session.cursor.currentMove!.comment, contains('[%tend]'));
      // Its flag is on the move, whose menu only takes the marker off.
      expect(find.byIcon(AppIcons.stop), findsWidgets);
      await tester.tap(
        find.textContaining('e4', findRichText: true).first,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Remove quiz start'), findsOneWidget);
      expect(find.text('Start quiz from this move'), findsNothing);
      await tester.tap(find.text('Remove quiz end'));
      await tester.pumpAndSettle();
      expect(w.session.commentAt(NodePath.of([0])), isNot(contains('[%tend]')));

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Study starts marked quizzes after visiting Repertoires on Train',
    (tester) async {
      final w = WindowFixture();
      addTearDown(w.dispose);
      final ref = studyRef('Endgames');
      final text = twoChapterStudy.replaceFirst(
        '1. e4 e5 2. Nf3',
        '1. e4 e5 2. Nf3 {[%tstart] [%tend]}',
      );
      w.store.documents[ref] = Opened(text, scriptedRevision(text));
      w.studyFiles.listing = StudiesListed([ref]);
      await w.pumpShell(tester);
      await w.requests.open(kidMain);
      w.requests.toTrain();
      await tester.pumpAndSettle();
      expect(w.lineTrainer.selection.active, isTrue);
      await w.requests.openStudy(ref);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ColumnAction, 'Train'));
      await tester.pumpAndSettle();
      expect(w.requests.mode, Mode.study);
      expect(w.lineTrainer.selection.active, isFalse);
      final state = w.lineTrainer.state as TrainerReady;
      expect(state.study, isTrue);
      expect(state.lines, hasLength(2));
      expect(state.lines.first.yourMoves, 1);
      expect(find.text('Whole study'), findsOneWidget);
      await tester.tap(find.text('Learn 2'));
      await tester.pumpAndSettle();
      expect(find.byType(LessonView), findsOneWidget);
      expect(w.lineTrainer.lesson, isNotNull);
      expect(tester.takeException(), isNull);
      expect(find.text('Open in Repertoires'), findsNothing);
      expect(w.lineTrainer.lessonToRead!.place, ReadIn.moves);
      await tester.tap(find.text('Read line'));
      await tester.pumpAndSettle();
      expect(w.requests.mode, Mode.study);
      expect(w.lineTrainer.lesson, isNull);
    },
  );
}
