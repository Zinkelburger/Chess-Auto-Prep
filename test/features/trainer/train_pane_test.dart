import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/training/line_order.dart';
import 'package:chess_auto_prep/chess/training/records.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/sitting.dart';
import 'package:chess_auto_prep/chess/training/training_options.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/trainer/lesson_view.dart';
import 'package:chess_auto_prep/features/trainer/train_pane.dart';
import 'package:chess_auto_prep/features/trainer/trainer.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_scope.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/board/move_field.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/books_fixture.dart';
import '../../support/scripted_files.dart';
import '../../support/scripted_progress.dart';
import '../../support/scripted_store.dart';
import '../../support/session_fixture.dart';

const _chapter = '''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Italian"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 {The Italian.} *
''';

void main() {
  late SessionFixture fixture;
  late ScriptedProgress files;
  late EngineAnalysis analysis;
  late Trainer trainer;
  late List<LineToRead> reads;
  late MoveEntry moves;

  setUp(() async {
    fixture = await openSession(_chapter);
    files = ScriptedProgress();
    moves = MoveEntry();
    analysis = EngineAnalysis(
      fixture.session,
      () async => const StartFailed('no engine in this test'),
    );
  });

  tearDown(() {
    trainer.dispose();
    moves.dispose();
    analysis.dispose();
    fixture.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    bool rateReviews = false,
    bool reviewAll = false,
    ScriptedFiles? chapters,
    VoidCallback? onImport,
    Widget? bookChip,
  }) async {
    reads = [];
    final settings = SettingsStore(
      initial: Settings(
        training: TrainingOptions(
          rateReviews: rateReviews,
          reviewAll: reviewAll,
        ),
      ),
    );
    addTearDown(settings.dispose);
    trainer = Trainer(
      session: fixture.session,
      settings: settings,
      chapters: ScopeReader(
        files: chapters ?? ScriptedFiles(),
        documents: fixture.store,
      ),
      files: files,
      analysis: analysis,
      time: (now: DateTime.now, jitter: () => 0),
      books: booksWith(),
    );
    await tester.binding.setSurfaceSize(const Size(700, 700));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: TrainPane(
            trainer: trainer,
            moves: moves,
            onRead: reads.add,
            onImport: onImport,
            bookChip: bookChip,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('a failed book read still offers the open chapter', (
    tester,
  ) async {
    await pump(
      tester,
      chapters: ScriptedFiles(
        listing: const RepertoiresUnreadable('disk denied'),
      ),
    );
    await tester.tap(find.text('Book'));
    await tester.pumpAndSettle();
    expect(find.textContaining('disk denied'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Chapter'));
    await tester.pumpAndSettle();
    expect(trainer.scope, TrainScope.chapter);
    expect(find.text('Learn 2'), findsOneWidget);
  });

  testWidgets('with no chapter open, a course can be imported', (tester) async {
    fixture.session.closed();
    var imports = 0;
    await pump(
      tester,
      onImport: () => imports++,
      bookChip: const Text('Book in use'),
    );
    expect(find.text('Open a repertoire chapter to train it.'), findsOneWidget);
    expect(find.text('Book in use'), findsNothing, reason: 'not the book');
    await tester.tap(find.text('Import course PGN…'));
    expect(imports, 1);
  });

  testWidgets('an empty book says so under the book trained', (tester) async {
    await pump(
      tester,
      chapters: ScriptedFiles(),
      bookChip: const Text('Book in use'),
    );
    await tester.tap(find.text('Book'));
    await tester.pumpAndSettle();
    expect(find.text('Your book has no chapters yet.'), findsOneWidget);
    expect(find.text('Book in use'), findsOneWidget);
    expect(find.text('Import course PGN…'), findsNothing);
  });

  testWidgets('the trainer mode with no repertoire chosen asks for one', (
    tester,
  ) async {
    var imports = 0;
    await pump(tester, onImport: () => imports++);
    trainer.selection.enter(null);
    await tester.pumpAndSettle();
    expect(find.text('Choose your repertoire'), findsOneWidget);
    await tester.tap(find.text('Import course PGN…'));
    expect(imports, 1);

    trainer.selection.choose(folder('Empty', []));
    await tester.pumpAndSettle();
    expect(find.text('No training lines available'), findsOneWidget);
  });

  testWidgets('a rating that did not save does not stop the next sitting', (
    tester,
  ) async {
    await pump(tester);
    final ready = trainer.state as TrainerReady;
    files.nextWrite = const ProgressFailed('disk full');
    await ready.progress.finished(ready.lines.first, Rating.good, clean: true);
    await trainer.reload();
    await tester.pumpAndSettle();
    expect(trainer.state, isA<TrainerReady>());
    await tester.tap(find.text('Learn 2'));
    await tester.pumpAndSettle();
    expect(trainer.lesson, isNotNull);
    expect(find.byType(LessonView), findsOneWidget);
  });

  /// Plays [uci] for the lesson, as the board would, and lets it settle.
  Future<void> play(WidgetTester tester, String uci) async {
    trainer.lesson!.play(uci);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'saving the chapter leaves the lesson, its keys and focus alone',
    (tester) async {
      await pump(tester);
      trainer.learn();
      await tester.pumpAndSettle();
      final lessonState = tester.state(find.byType(LessonView));
      final focus = FocusManager.instance.primaryFocus;
      final lesson = trainer.lesson;
      fixture.saver.save('$_chapter\n', const WholeDocument());
      await fixture.saver.flush();
      await tester.pumpAndSettle();
      expect(fixture.saver.settled, isTrue);
      expect(trainer.lesson, same(lesson));
      expect(tester.state(find.byType(LessonView)), same(lessonState));
      expect(FocusManager.instance.primaryFocus, same(focus));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(trainer.lesson, isNull, reason: 'the keys still reach the lesson');
    },
  );

  testWidgets('the lines, where they stand, and the ways in', (tester) async {
    await pump(tester);
    expect(find.text('0 learned · 0 due · 2 untrained'), findsOneWidget);
    expect(find.text('Nothing due'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Learn 2'), findsOneWidget);
    expect(find.text('Ruy'), findsOneWidget);
    expect(
      find.text('…3.Bc4'),
      findsOneWidget,
      reason: 'from where it branches',
    );
    expect(find.text('Untrained'), findsNWidgets(2));
    expect(find.text('1.e4 e5 2.Nf3 Nc6 3.Bb5'), findsOneWidget);
  });

  testWidgets('the repertoire\'s rows name their chapter; a line the one '
      'above plays all of shows whole', (tester) async {
    const short = '''
// Color: White

[Event "Long"]

1. d4 d5 2. c4 *

[Event "Short"]

1. d4 d5 *
''';
    fixture.store.documents[ref('KID', 'Short')] = Opened(
      short,
      scriptedRevision(short),
    );
    await pump(
      tester,
      chapters: ScriptedFiles(
        listing: Repertoires([
          folder('KID', ['Main', 'Short']),
        ]),
      ),
    );
    await tester.tap(find.text('Repertoire'));
    await tester.pumpAndSettle();
    expect(find.text('Main · 1.e4 e5 2.Nf3 Nc6 3.Bb5'), findsOneWidget);
    expect(find.text('Short · 1.d4 d5 2.c4'), findsOneWidget);
    expect(find.text('Short · 1.d4 d5'), findsOneWidget);
  });

  testWidgets('a line\'s menu marks it known, forgets it, and leaves an '
      'excluded line untrainable', (tester) async {
    await pump(tester);
    Future<void> menu(Finder actions) async {
      await tester.tap(actions);
      await tester.pumpAndSettle();
    }

    await menu(find.byTooltip('Actions').first);
    expect(find.text('Train this line'), findsOneWidget);
    expect(find.text('Forget this line'), findsNothing);
    await tester.tap(find.text('I know this line'));
    await tester.pumpAndSettle();
    expect(find.text('1 learned · 0 due · 1 untrained'), findsOneWidget);

    // A learned line sorts after the untrained one.
    await menu(find.byTooltip('Actions').last);
    expect(find.text('I know this line'), findsNothing);
    await tester.tap(find.text('Forget this line'));
    await tester.pumpAndSettle();
    expect(find.text('0 learned · 0 due · 2 untrained'), findsOneWidget);

    await menu(find.byTooltip('Actions').first);
    await tester.tap(find.text('Exclude from training'));
    await tester.pumpAndSettle();
    await menu(find.byTooltip('Actions').last);
    expect(find.text('Train this line'), findsNothing);
    expect(find.text('Include in training'), findsOneWidget);
  });

  testWidgets('every line marked known leaves nothing due; a mark that did '
      'not save is said', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Training actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark every line known'));
    await tester.pumpAndSettle();
    expect(find.text('2 learned · 0 due · 0 untrained'), findsOneWidget);
    expect(
      find.text('Nothing due. Choose a line below to practice.'),
      findsOneWidget,
    );

    files.nextWrite = const ProgressFailed('disk full');
    await tester.tap(find.byTooltip('Training actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark every line untrained'));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not save training progress: disk full'),
      findsOneWidget,
    );
  });

  testWidgets('searching the lines keeps the ones that play the move', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'bc4');
    await tester.pumpAndSettle();
    expect(find.text('Ruy'), findsNothing);
    expect(find.text('Italian'), findsOneWidget);
  });

  testWidgets('learning shows a move, Space asks for it, Escape leaves', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Learn 2'));
    await tester.pumpAndSettle();
    expect(find.text('Remember 1.e4'), findsOneWidget);
    expect(find.text('Ruy'), findsOneWidget);
    expect(find.text('Main · Learning · 1 more after this'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.space);
    expect(find.text('Your move'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
    await key(tester, LogicalKeyboardKey.escape);
    expect(trainer.lesson, isNull);
    expect(find.text('Learn 2'), findsOneWidget);
  });

  testWidgets('inspect a lesson ends it at the shown move without grading', (
    tester,
  ) async {
    await pump(tester);
    trainer.learn();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in builder'));
    await tester.pumpAndSettle();
    expect(reads.single.ref, fixture.ref);
    expect(reads.single.sans, ['e4']);
    expect(reads.single.place, ReadIn.builder);
    expect(trainer.lesson, isNull);
    expect(trainer.board.value, isNull);
    await tester.pump(const Duration(seconds: 10));
    expect(files.reviews, isEmpty);
    expect(files.history, isEmpty);
  });

  testWidgets('a removed lesson line cannot open a different line', (
    tester,
  ) async {
    await pump(tester);
    trainer.learn();
    final sitting = trainer.lesson;
    deleteLine(fixture.session, 0);
    await tester.pumpAndSettle();
    expect(trainer.lesson, same(sitting));
    expect(trainer.lessonToRead, isNull);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Open in builder'),
          )
          .onPressed,
      isNull,
    );
    expect(reads, isEmpty);
  });

  testWidgets('a sitting started over the one on screen takes the keys, '
      'wherever the focus went', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Learn 2'));
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    // As the recap's Learn more does, with the lesson view still up.
    trainer.learn();
    await tester.pumpAndSettle();
    expect(find.text('Remember 1.e4'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.space);
    expect(find.text('Your move'), findsOneWidget);
  });

  testWidgets('a wrong move is said with the right one', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Learn 2'));
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.space);
    trainer.lesson!.play('d2d4');
    await tester.pump();
    expect(find.text('Play 1.e4'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Your move'), findsOneWidget, reason: 'asked again');
  });

  Review dueItalian(LineKey italian) => Review(
    key: italian,
    lineName: 'Italian',
    intervalDays: 4,
    lastRating: 'good',
    due: DateTime.now().subtract(const Duration(hours: 1)),
  );

  testWidgets('a move another line plays is said to be one, without the '
      'answer', (tester) async {
    await pump(tester);
    trainer.trainLine((trainer.state as TrainerReady).lines.first);
    await tester.pumpAndSettle();
    for (final uci in ['e2e4', 'g1f3', 'f1b5']) {
      await key(tester, LogicalKeyboardKey.space);
      await play(tester, uci);
    }
    for (final uci in ['e2e4', 'g1f3']) {
      await play(tester, uci);
    }
    trainer.lesson!.play('f1c4');
    await tester.pump();
    const said =
        '3.Bc4 is also in your repertoire. This line plays another move.';
    expect(find.text(said), findsOneWidget);
    expect(find.text('Find another move'), findsOneWidget);
    expect(find.textContaining('Bb5'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(trainer.board.value!.onMove, isNotNull, reason: 'asked again');
    expect(find.text(said), findsOneWidget, reason: 'and still said');
    expect(files.attempts.where((a) => !a.correct), isEmpty);
    await play(tester, 'f1b5');
    expect(find.text(said), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('rating myself, a review ends in the four ratings with the '
      "mistakes' grade filled, and a key picks one", (tester) async {
    final italian = (
      source: fixture.ref.path,
      id: 'line_ZTQgZTUgTmYzIE5jNiBCYz',
    );
    files.reviews[italian] = dueItalian(italian);
    await pump(tester, rateReviews: true);
    expect(find.text('Due now'), findsOneWidget);
    await tester.tap(find.text('Review 1'));
    await tester.pumpAndSettle();
    for (final uci in ['e2e4', 'g1f3', 'f1c4']) {
      await play(tester, uci);
    }
    expect(find.text('Line complete!'), findsOneWidget);
    expect(find.text('The Italian.'), findsOneWidget, reason: 'the note');
    expect(
      find.widgetWithText(FilledButton, 'Good · 10d'),
      findsOneWidget,
      reason: 'a clean line earns Good, which Space would take',
    );
    expect(find.widgetWithText(OutlinedButton, 'Again · now'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.digit3);
    expect(files.reviews[italian]!.intervalDays, 10);
    expect(find.text('Review session done.'), findsOneWidget);
    expect(find.text('1 line · 3 right · 0 wrong'), findsOneWidget);
    await tester.tap(find.text('Back to lines'));
    await tester.pumpAndSettle();
    expect(find.text('Learned · in 10d'), findsOneWidget);
  });

  testWidgets('by default a review is graded without asking', (tester) async {
    final italian = (
      source: fixture.ref.path,
      id: 'line_ZTQgZTUgTmYzIE5jNiBCYz',
    );
    files.reviews[italian] = dueItalian(italian);
    await pump(tester);
    await tester.tap(find.text('Review 1'));
    await tester.pumpAndSettle();
    for (final uci in ['e2e4', 'g1f3', 'f1c4']) {
      await play(tester, uci);
    }
    expect(find.textContaining('Good ·'), findsNothing);
    expect(files.reviews[italian]!.lastRating, 'good');
    expect(find.text('Review session done.'), findsOneWidget);
  });

  testWidgets('1 rates a reviewed line Again, and it comes round once more', (
    tester,
  ) async {
    final italian = (
      source: fixture.ref.path,
      id: 'line_ZTQgZTUgTmYzIE5jNiBCYz',
    );
    files.reviews[italian] = dueItalian(italian);
    await pump(tester, rateReviews: true);
    await tester.tap(find.text('Review 1'));
    await tester.pumpAndSettle();
    for (final uci in ['e2e4', 'g1f3', 'f1c4']) {
      await play(tester, uci);
    }
    await key(tester, LogicalKeyboardKey.digit1);
    expect(files.reviews[italian]!.lastRating, 'again');
    expect(find.text('Your move'), findsOneWidget);
  });

  testWidgets('the recap offers to learn the one line left, and no empty '
      'review', (tester) async {
    final italian = (
      source: fixture.ref.path,
      id: 'line_ZTQgZTUgTmYzIE5jNiBCYz',
    );
    files.reviews[italian] = dueItalian(italian);
    await pump(tester);
    await tester.tap(find.text('Review 1'));
    await tester.pumpAndSettle();
    for (final uci in ['e2e4', 'g1f3', 'f1c4']) {
      await play(tester, uci);
    }
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Review session done.'), findsOneWidget);
    expect(find.textContaining('Review 0'), findsNothing);
    await tester.tap(find.text('Learn more · 1 left'));
    await tester.pumpAndSettle();
    expect(trainer.lesson!.line.name, 'Ruy');
    // The moves the learned Italian shares go by; only the new one is shown.
    expect(find.text('Moves you already know'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Remember 3.Bb5'), findsOneWidget);
  });

  testWidgets('a move\'s letters typed in a lesson go to the move field; a '
      'shortcut\'s do not', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Learn 2'));
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.space);
    expect(find.text('Your move'), findsOneWidget);

    for (final modifier in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
    ]) {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
    }
    expect(moves.words.text, isEmpty);
    await key(tester, LogicalKeyboardKey.keyE);
    expect(moves.words.text, 'e');
  });

  testWidgets('the recap offers the review the button starts: all learned '
      'lines when reviews take them all', (tester) async {
    final italian = (
      source: fixture.ref.path,
      id: 'line_ZTQgZTUgTmYzIE5jNiBCYz',
    );
    files.reviews[italian] = dueItalian(italian);
    await pump(tester, reviewAll: true);
    await tester.tap(find.text('Review 1'));
    await tester.pumpAndSettle();
    for (final uci in ['e2e4', 'g1f3', 'f1c4']) {
      await play(tester, uci);
    }
    expect(find.text('Review session done.'), findsOneWidget);
    expect(trainer.dueCount, 0);
    expect(trainer.reviewCount, 1);
    await tester.tap(find.text('Review 1 more'));
    await tester.pumpAndSettle();
    expect(trainer.lesson, isNotNull);
  });

  testWidgets('a line is left out of training from its menu', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exclude from training'));
    await tester.pumpAndSettle();
    expect(find.text('Excluded'), findsOneWidget);
    expect(find.text('Learn 1'), findsOneWidget);
  });

  testWidgets('the lines in another order; likeliest only when told', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Training order'), findsOneWidget);
    expect(find.text('Most likely first'), findsNothing);
    await tester.tap(find.text('Course order'));
    await tester.pumpAndSettle();
    expect(trainer.order, LineOrder.course);
  });

  testWidgets('a line is read from its menu, in the builder or here', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Actions').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read'));
    await tester.pumpAndSettle();
    expect(reads.single.place, ReadIn.moves);
    expect(reads.single.ref, fixture.ref);
    expect(reads.single.sans, ['e4', 'e5', 'Nf3', 'Nc6', 'Bc4']);
    await tester.tap(find.byTooltip('Actions').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in builder'));
    await tester.pumpAndSettle();
    expect(reads.last.place, ReadIn.builder);
  });

  testWidgets('a mistake puts its position on the board', (tester) async {
    files.attempts.add(
      Attempt(
        key: (source: fixture.ref.path, id: 'line_ZTQgZTUgTmYzIE5jNiBCYz'),
        ply: 4,
        fen: const Fen(
          'r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3',
        ),
        played: 'd4',
        expected: 'Bc4',
        correct: false,
        phase: AttemptPhase.drilling,
        at: DateTime.now(),
      ),
    );
    await pump(tester);
    await tester.tap(find.text('Mistakes · 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Book: 3.Bc4  ·  You: 3.d4'));
    await tester.pumpAndSettle();
    expect(reads.single.place, ReadIn.board);
    expect(reads.single.sans, ['e4', 'e5', 'Nf3', 'Nc6']);
    expect(find.text('Book: 3.Bc4  ·  You: 3.d4'), findsOneWidget);
  });

  group('the lesson line menu', () {
    testWidgets('View moves and notes shows the whole line until hidden', (
      tester,
    ) async {
      await pump(tester);
      trainer.trainLine((trainer.state as TrainerReady).lines.last);
      await tester.pumpAndSettle();
      expect(find.textContaining('The Italian.'), findsNothing);
      await tester.tap(find.byTooltip('Line actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View moves and notes'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('3.Bc4 The Italian.', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(find.text('Hide'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The Italian.', findRichText: true),
        findsNothing,
      );
    });

    testWidgets('Exclude from training goes on and keeps the line out', (
      tester,
    ) async {
      await pump(tester);
      trainer.learn();
      await tester.pumpAndSettle();
      final first = trainer.lesson!.line;
      await tester.tap(find.byTooltip('Line actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exclude from training'));
      await tester.pumpAndSettle();
      expect(trainer.lesson!.line.key, isNot(first.key));
      expect(trainer.lesson!.left, 0);
      final progress = (trainer.state as TrainerReady).progress;
      expect(progress.status(first), LineStatus.excluded);
      expect(find.textContaining('Could not exclude'), findsNothing);
    });
  });

  testWidgets('a line with quiz markers starts asking at the marked move', (
    tester,
  ) async {
    analysis.dispose();
    fixture.dispose();
    fixture = await openSession('''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 { [%tstart] } Nc6 3. Bb5 *
''');
    analysis = EngineAnalysis(
      fixture.session,
      () async => const StartFailed('no engine in this test'),
    );
    await pump(tester);
    trainer.learn();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(trainer.lesson!.drill.shown, 2);
    expect(find.text('1.e4 e5'), findsOneWidget);
    expect(find.text('Your move'), findsOneWidget);
  });
}
