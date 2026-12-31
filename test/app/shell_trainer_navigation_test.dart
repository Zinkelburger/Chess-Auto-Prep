import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/search_node.dart';
import 'package:chess_auto_prep/features/trainer/lesson_view.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart';
import 'package:chess_auto_prep/workspace/reading/move_tree_view.dart';
import 'package:chess_auto_prep/workspace/search/finds_panel.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_files.dart';
import '../support/scripted_store.dart';
import '../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  setUp(() => w = WindowFixture());
  tearDown(() => w.dispose());

  Future<void> press(WidgetTester tester, String side) async {
    await tester.tap(
      find.descendant(of: find.byType(EditSwitch), matching: find.text(side)),
    );
  }

  Future<void> start(WidgetTester tester) async {
    await w.pumpShell(tester);
    unawaited(w.requests.open(kidMain));
    await tester.pumpAndSettle();
    await press(tester, 'Train');
    await tester.pumpAndSettle();
    w.lineTrainer.learn();
    await tester.pumpAndSettle();
    expect(find.byType(LessonView), findsOneWidget);
  }

  testWidgets('Edit from a lesson puts its line on the board at the shown '
      'move; Train comes back to the lesson waiting there', (tester) async {
    await start(tester);
    final lesson = w.lineTrainer.lesson!;
    final shown = lesson.drill.fen;
    final before = (w.store.documents[kidMain] as Opened).text;

    await press(tester, 'Edit');
    await tester.pumpAndSettle();
    expect((w.requests.mode, w.requests.training), (Mode.repertoires, false));
    expect(w.session.source, kidMain);
    expect(w.session.cursor.fen, shown);
    expect(w.session.cursor.currentMove?.san, 'c5');
    expect(w.session.takesHandEdits, isTrue);
    expect(w.lineTrainer.lesson, same(lesson));
    expect(lesson.suspended, isTrue);
    expect(w.lineTrainer.board.value, isNull);
    expect(find.byType(MoveTreeView), findsOneWidget);
    expect((w.store.documents[kidMain] as Opened).text, before);
    await tester.pump(const Duration(seconds: 10));
    expect(w.progress.reviews, isEmpty);

    w.session.setComment(w.session.cursor.value, 'The plan is ...a6.');
    await w.saver.flush();
    await tester.pumpAndSettle();
    expect((w.store.documents[kidMain] as Opened).text, contains('...a6.'));

    await press(tester, 'Train');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(w.lineTrainer.lesson, same(lesson));
    expect(lesson.suspended, isFalse);
    expect(w.lineTrainer.board.value!.fen, shown);
  });

  testWidgets('the Positions beside a lesson keep their moves to themselves '
      'until it lets go of the board', (tester) async {
    await w.parts.workspace.finds.record(
      OurNode.over(
        fen: const Fen(
          'rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2',
        ),
        evalForUs: const Eval(30),
        candidates: [
          for (final (uci, san, cp) in [
            ('g1f3', 'Nf3', 30),
            ('d1h5', 'Qh5', -200),
          ])
            CandidateMove(
              move: MoveRef(uci: uci, san: san),
              child: HorizonNode(
                fen: Fen('$san w - - 0 1'),
                evalForUs: Eval(cp),
              ),
            ),
        ],
      ),
      rootFen: Fen.initial,
      prefix: const ['e4', 'c5'],
      side: Side.white,
      elo: 1800,
    );
    await start(tester);
    await chooseAction(tester, TopMenu.view, 'Traps');
    await tester.tap(find.text('Only moves'));
    await tester.pumpAndSettle();
    final row = find.textContaining('2.Nf3!', findRichText: true);
    expect(row, findsNothing);
    expect(
      find.descendant(
        of: find.byType(FindsPanel),
        matching: find.text('Hidden while training'),
      ),
      findsOneWidget,
    );
    w.lineTrainer.leave();
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
  });

  final course = ChapterRef.at('/repertoires/benko/Course.pgn');
  final second = ChapterRef.at(course.path, section: 'Second');
  const courseText = '''
// Color: White

[Event "First line"]
[ChapterName "First"]

1. e4 e5 *

[Event "Second line"]
[ChapterName "Second"]

1. d4 d5 2. c4 *
''';

  Future<void> bookLesson(WidgetTester tester) async {
    w.store.documents[course] = Opened(
      courseText,
      scriptedRevision(courseText),
    );
    w.chapterFiles.listing = Repertoires([
      RepertoireFolder(
        name: 'benko',
        path: '/repertoires/benko',
        modified: DateTime(2026),
        chapters: [
          ChapterRef.at(course.path, section: 'First'),
          second,
        ],
      ),
      folder('KID', ['Main']),
    ]);
    await start(tester);
    w.lineTrainer.leave();
    w.lineTrainer.selection.showBook();
    await tester.pumpAndSettle();
    final ready = w.lineTrainer.state as TrainerReady;
    w.lineTrainer.trainLine(
      ready.lines.firstWhere((l) => l.name == 'Second line'),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a book lesson opens its course section on Edit; Back goes to the chapter '
    'and the lesson that were up',
    (tester) async {
      await bookLesson(tester);
      final shown = w.lineTrainer.lesson!.drill.fen;
      await press(tester, 'Edit');
      await tester.pumpAndSettle();
      expect(w.session.source, second);
      expect(w.session.cursor.fen, shown);
      expect(w.session.cursor.currentMove?.san, 'd4');
      unawaited(w.requests.back());
      await tester.pumpAndSettle();
      expect(w.session.source, kidMain);
      expect(w.requests.training, isTrue);
      expect(find.text('Resume'), findsWidgets);
      unawaited(w.requests.open(second));
      await tester.pumpAndSettle();
      expect(w.session.chapter?.lines.single.nameAt(0), 'Second line');
      expect((w.store.documents[course] as Opened).text, courseText);
      expect(w.progress.reviews, isEmpty);
    },
  );

  testWidgets(
    'a lesson whose file has gone keeps the chapter on the board, and waits',
    (tester) async {
      await bookLesson(tester);
      w.store.documents.remove(course);
      await press(tester, 'Edit');
      await tester.pumpAndSettle();
      expect(w.requests.training, isFalse);
      expect(w.session.source, kidMain);
      expect(w.requests.status.text, isNotNull);
      expect(w.lineTrainer.lesson!.suspended, isTrue);
      expect(w.progress.reviews, isEmpty);
    },
  );

  testWidgets('a newer open overtakes a lesson\'s line still being read', (
    tester,
  ) async {
    await bookLesson(tester);
    w.store.hold = true;
    await press(tester, 'Edit');
    await tester.pumpAndSettle();
    expect(w.store.waiting, greaterThan(0));
    unawaited(w.requests.open(kidMain));
    await tester.pumpAndSettle();
    w.store.hold = false;
    w.store.releaseAll();
    await tester.pumpAndSettle();
    expect(w.requests.training, isTrue);
    expect(w.session.source, kidMain);
    expect(w.progress.reviews, isEmpty);
  });

  testWidgets('declining to leave an unsaved draft keeps it on the board', (
    tester,
  ) async {
    await bookLesson(tester);
    w.store.saves.add(const IoFailure('disk full'));
    // A list's own command: no edit made by hand is taken in a lesson.
    renameLine(w.session, 0, 'Remember the plan');
    await tester.pumpAndSettle();
    expect(w.saver.settled, isFalse);
    final draft = w.session.tree;
    w.store.saves.add(const IoFailure('disk still full'));
    await press(tester, 'Edit');
    await tester.pumpAndSettle();
    expect(w.question.asked, isNotEmpty);
    expect(w.session.source, kidMain);
    expect(w.session.tree, same(draft));
    expect(w.saver.settled, isFalse);
    expect(w.requests.training, isTrue);
    expect(w.progress.reviews, isEmpty);
  });
}
