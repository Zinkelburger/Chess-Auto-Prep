import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/training/drill.dart';
import 'package:chess_auto_prep/chess/training/line_order.dart';
import 'package:chess_auto_prep/chess/training/records.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/sitting.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/chess/training/training_options.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/trainer/lesson.dart';
import 'package:chess_auto_prep/features/trainer/lesson_view.dart';
import 'package:chess_auto_prep/features/trainer/train_pane.dart';
import 'package:chess_auto_prep/features/trainer/trainer.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_scope.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/edit_scope.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/list_row.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/board/move_field.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_catalog.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/books_fixture.dart';
import '../../support/menus.dart';
import '../../support/scripted_files.dart';
import '../../support/scripted_progress.dart';
import '../../support/scripted_store.dart';
import '../../support/session_fixture.dart';
import '../../support/status_host.dart';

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
    bool inRepertoires = false,
  }) async {
    reads = [];
    final listed =
        chapters ??
        ScriptedFiles(
          listing: Repertoires([
            folder('KID', ['Main']),
          ]),
        );
    final catalog = RepertoireCatalog(files: listed, root: '/repertoires');
    addTearDown(catalog.dispose);
    await catalog.refresh();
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
      chapters: ScopeReader(files: listed, documents: fixture.store),
      catalog: catalog,
      files: files,
      analysis: analysis,
      time: (now: DateTime.now, jitter: () => 0),
      books: booksWith(),
    );
    if (inRepertoires) trainer.selection.enter(fixture.session.source);
    await tester.binding.setSurfaceSize(const Size(700, 700));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: StatusHost(
            child: TrainPane(
              trainer: trainer,
              moves: moves,
              onRead: reads.add,
              onImport: onImport,
              bookChip: bookChip,
            ),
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
      inRepertoires: true,
    );
    await tester.tap(find.text('Book'));
    await tester.pumpAndSettle();
    expect(find.textContaining('disk denied'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Chapter'));
    await tester.pumpAndSettle();
    expect(trainer.selection.scope, TrainScope.chapter);
    expect(find.text('Learn 2'), findsOneWidget);
  });

  testWidgets('with no repertoires, a course can be imported', (tester) async {
    fixture.session.closed();
    var imports = 0;
    await pump(
      tester,
      chapters: ScriptedFiles(),
      onImport: () => imports++,
      bookChip: const Text('Book in use'),
      inRepertoires: true,
    );
    expect(
      find.text(
        'Import a course, or make a repertoire in the list, to train it.',
      ),
      findsOneWidget,
    );
    expect(find.text('Book in use'), findsNothing, reason: 'not the book');
    await tester.tap(find.text('Import course PGN'));
    expect(imports, 1);
  });

  testWidgets('an empty book says so under the book trained', (tester) async {
    await pump(
      tester,
      chapters: ScriptedFiles(),
      bookChip: const Text('Book in use'),
      inRepertoires: true,
    );
    await tester.tap(find.text('Book'));
    await tester.pumpAndSettle();
    expect(find.text('This opening book has no chapters yet.'), findsOneWidget);
    expect(find.text('Book in use'), findsOneWidget);
  });

  testWidgets('with repertoires in the list, none open and none trained '
      'before, it asks for a chapter', (tester) async {
    fixture.session.closed();
    await pump(
      tester,
      onImport: () {},
      chapters: ScriptedFiles(
        listing: Repertoires([
          folder('Benko', ['Main']),
          folder('KID', ['Main']),
        ]),
      ),
      inRepertoires: true,
    );
    expect(
      find.text('Open a chapter from the list to train it.'),
      findsOneWidget,
    );
    expect(find.text('Import course PGN'), findsNothing);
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
    expect(find.text('0 learned · 2 untrained'), findsOneWidget);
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
      inRepertoires: true,
    );
    await tester.tap(find.text('Repertoire'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lines'));
    await tester.pumpAndSettle();
    expect(find.text('Main · 1.e4 e5 2.Nf3 Nc6 3.Bb5'), findsOneWidget);
    expect(find.text('Short · 1.d4 d5 2.c4'), findsOneWidget);
    expect(find.text('Short · 1.d4 d5'), findsOneWidget);
  });

  testWidgets('a line\'s menu marks it learned and forgets it, and an excluded '
      'line cannot be trained', (tester) async {
    await pump(tester);
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await openRowMenu(tester, find.byType(ListRow).first);
    await tap(find.text('Mark learned'));
    expect(
      find.text('1 learned · 1 due tomorrow · 1 untrained'),
      findsOneWidget,
    );
    // A learned line sorts after the untrained one.
    await openRowMenu(tester, find.byType(ListRow).last);
    await tap(find.text('Mark untrained'));
    expect(find.text('0 learned · 2 untrained'), findsOneWidget);

    await openRowMenu(tester, find.byType(ListRow).first);
    expect(find.text('Train this line'), findsOneWidget);
    await tap(find.text('Exclude from training'));
    await openRowMenu(tester, find.byType(ListRow).last);
    expect(find.text('Train this line'), findsNothing);
    expect(find.text('Include in training'), findsOneWidget);
  });

  testWidgets('every line marked learned leaves nothing due; a mark that did '
      'not save is said', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Training options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark every line learned'));
    await tester.pumpAndSettle();
    expect(find.text('Mark 2 lines learned?'), findsOneWidget);
    await tester.tap(find.text('Mark learned'));
    await tester.pumpAndSettle();
    expect(
      find.text('2 learned · 1 due tomorrow · 0 untrained'),
      findsOneWidget,
    );
    expect(
      find.text('Nothing due. Click a line to practice it.'),
      findsOneWidget,
    );

    files.nextWrite = const ProgressFailed('disk full');
    await tester.tap(find.byTooltip('Training options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark every line untrained'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark untrained'));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not save training progress: disk full'),
      findsOneWidget,
    );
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

  testWidgets('a line removed under the lesson gives way to the next', (
    tester,
  ) async {
    await pump(tester);
    trainer.learn();
    await tester.pumpAndSettle();
    final sitting = trainer.lesson!;
    final gone = sitting.line.key;
    deleteLine(fixture.session, 0);
    await tester.pumpAndSettle();
    expect(trainer.lesson, same(sitting));
    expect(sitting.line.key, isNot(gone));
    expect(trainer.lessonToRead!.sans, ['e4']);
  });

  testWidgets('a sitting started over the one on screen takes the keys, '
      'wherever the focus went', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Learn 2'));
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    // As the recap's Learn does, with the lesson view still up.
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
    const said = 'You played 1.d4. The line plays 1.e4.';
    expect(find.text(said), findsOneWidget);
    await tester.pump(const Duration(minutes: 5));
    expect(find.text(said), findsOneWidget, reason: 'until it is played');
    await play(tester, 'e2e4');
    expect(find.text(said), findsNothing);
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
    expect(find.text('Line complete'), findsOneWidget);
    expect(find.text('The Italian.'), findsOneWidget, reason: 'the note');
    expect(
      find.widgetWithText(FilledButton, 'Good · 10d'),
      findsOneWidget,
      reason: 'a clean line earns Good, which Space would take',
    );
    expect(find.widgetWithText(OutlinedButton, 'Again · now'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.digit3);
    expect(files.reviews[italian]!.intervalDays, 10);
    expect(find.text('Review done'), findsOneWidget);
    expect(find.text('1 line, without a mistake'), findsOneWidget);
    await tester.tap(find.text('Back to lines'));
    await tester.pumpAndSettle();
    expect(find.text('Learned · in 10d'), findsOneWidget);
  });

  testWidgets('a review says which chapter it asks from, and the name of the '
      'line only once it is finished', (tester) async {
    final italian = (
      source: fixture.ref.path,
      id: 'line_ZTQgZTUgTmYzIE5jNiBCYz',
    );
    files.reviews[italian] = dueItalian(italian);
    await pump(tester, rateReviews: true);
    await tester.tap(find.text('Review 1'));
    await tester.pumpAndSettle();
    final named = find.textContaining('Italian', findRichText: true);
    expect(find.text(trainer.lesson!.line.chapter), findsOneWidget);
    expect(named, findsNothing, reason: 'the name can be the moves asked for');
    trainer.suspend();
    await tester.pumpAndSettle();
    expect(find.text('Paused · ${trainer.lesson!.line.chapter}'), findsOne);
    expect(named, findsNothing);
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    await play(tester, 'e2e4');
    await play(tester, 'd2d4');
    await tester.pumpAndSettle();
    await play(tester, 'g1f3');
    expect(named, findsNothing, reason: 'a miss is still being answered');
    await play(tester, 'g1f3');
    await play(tester, 'f1c4');
    // The missed move is asked again before the line is done.
    expect(find.text('Italian'), findsNothing);
    await play(tester, 'g1f3');
    expect(find.text('Line complete'), findsOneWidget);
    expect(find.text('Missed 2.Nf3.'), findsOneWidget);
    expect(find.text('Italian'), findsOneWidget);
  });

  testWidgets('a line learned for the first time is named', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Learn 2'));
    await tester.pumpAndSettle();
    expect(find.text(trainer.lesson!.line.name), findsOneWidget);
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
    expect(find.text('Review done'), findsOneWidget);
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
    expect(find.text('Review done'), findsOneWidget);
    expect(find.textContaining('Review 0'), findsNothing);
    await tester.tap(find.text('Learn 1'));
    await tester.pumpAndSettle();
    expect(trainer.lesson!.line.name, 'Ruy');
    // The moves the learned Italian shares go by; only the new one is shown.
    expect(find.text('Moves you already know'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Remember 3.Bb5'), findsOneWidget);
  });

  testWidgets('Enter on Hint, then on Show move, then again stays with the '
      'move, whatever had the keys before', (tester) async {
    await pump(tester);
    trainer.trainLine((trainer.state as TrainerReady).lines.first);
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.space);
    final lesson = trainer.lesson!;
    final line = lesson.line;
    void focus(String label) =>
        Focus.of(tester.element(find.text(label))).requestFocus();
    focus('Skip');
    await tester.pump();
    focus('Hint');
    await tester.pump();
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('Show move'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('Next'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.enter);
    expect(trainer.lesson, same(lesson));
    expect(lesson.line, same(line), reason: 'not skipped');
    expect(lesson.state, isA<Drilling>());
    expect(find.text('Next'), findsOneWidget);
    // The keys are the lesson's: Space plays the move shown.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(lesson.drill.stage, isA<Corrected>());
    trainer.leave();
    await tester.pumpAndSettle();
  });

  testWidgets('a move\'s letters typed in a lesson are the typed move\'s; a '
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
    await tester.tap(find.text('Review 1 learned'));
    await tester.pumpAndSettle();
    for (final uci in ['e2e4', 'g1f3', 'f1c4']) {
      await play(tester, uci);
    }
    expect(find.text('Review done'), findsOneWidget);
    expect(trainer.queues.due.length, 0);
    expect(trainer.queues.reviewCount, 1);
    await tester.tap(find.text('Review 1 learned'));
    await tester.pumpAndSettle();
    expect(trainer.lesson, isNotNull);
  });

  testWidgets('a line is left out of training from its menu', (tester) async {
    await pump(tester);
    await openRowMenu(tester, find.byType(ListRow).first);
    await tester.tap(find.text('Exclude from training'));
    await tester.pumpAndSettle();
    expect(find.text('Excluded'), findsOneWidget);
    expect(find.text('Learn 1'), findsOneWidget);
  });

  testWidgets('the lines in another order; likeliest only when told', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Training options'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ChoiceField));
    await tester.pumpAndSettle();
    expect(find.text('Most likely first'), findsNothing);
    await tester.tap(find.text('Course order'));
    await tester.pumpAndSettle();
    expect(trainer.order, LineOrder.course);
  });

  testWidgets('a line is read from its menu', (tester) async {
    await pump(tester);
    await openRowMenu(tester, find.byType(ListRow).last);
    await tester.tap(find.text('Read moves and notes'));
    await tester.pumpAndSettle();
    expect(reads.single.place, ReadIn.moves);
    expect(reads.single.ref, fixture.ref);
    expect(reads.single.sans, ['e4', 'e5', 'Nf3', 'Nc6', 'Bc4']);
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

  group('under a lesson', () {
    testWidgets('Show line shows the whole line until hidden', (tester) async {
      await pump(tester);
      trainer.trainLine((trainer.state as TrainerReady).lines.last);
      await tester.pumpAndSettle();
      expect(find.textContaining('The Italian.'), findsNothing);
      await tester.tap(find.text('Show line'));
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

    testWidgets('Exclude goes on without the line, says which, and Undo '
        'takes it back', (tester) async {
      await pump(tester);
      trainer.learn();
      await tester.pumpAndSettle();
      final first = trainer.lesson!.line;
      await tester.tap(find.text('Show line'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exclude'));
      await tester.pumpAndSettle();
      expect(trainer.lesson!.line.key, isNot(first.key));
      expect(find.text('Hide'), findsNothing, reason: 'the next is unseen');
      expect(trainer.lesson!.left, 0);
      final progress = (trainer.state as TrainerReady).progress;
      expect(progress.status(first), LineStatus.excluded);
      expect(find.textContaining('Could not exclude'), findsNothing);
      expect(
        find.text('Excluded “${first.name}” from training.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(progress.status(first), isNot(LineStatus.excluded));
    });

    /// Excludes the line being asked, and answers it.
    Future<TrainingLine> exclude(WidgetTester tester) async {
      trainer.learn();
      await tester.pumpAndSettle();
      final line = trainer.lesson!.line;
      await tester.tap(find.text('Show line'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exclude'));
      await tester.pumpAndSettle();
      expect(files.reviews[line.key]!.excluded, isTrue);
      return line;
    }

    testWidgets('Undo of Exclude puts the line back in the progress that is '
        'up, when it was read again since', (tester) async {
      await pump(tester);
      final line = await exclude(tester);
      await trainer.reload();
      await tester.pumpAndSettle();
      expect(find.text('0 learned · 1 untrained · 1 excluded'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(files.reviews[line.key]!.excluded, isFalse);
      expect(find.text('0 learned · 2 untrained'), findsOneWidget);
    });

    testWidgets('Undo of Exclude reaches the line when another chapter is '
        'trained since, and coming back finds it', (tester) async {
      await pump(tester);
      final line = await exclude(tester);
      trainer.leave();
      final other = chapterRef('KID', 'Other');
      fixture.store.documents[other] = Opened(
        _chapter,
        scriptedRevision(_chapter),
      );
      await fixture.session.open(other);
      await tester.pumpAndSettle();
      expect(
        (trainer.state as TrainerReady).lines.first.key.source,
        other.path,
      );
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(files.reviews[line.key]!.excluded, isFalse);
      expect(files.reviewChanges.last.before?.excluded, isTrue);
      expect(trainer.progressProblem, isNull);
      await fixture.session.open(fixture.ref);
      await tester.pumpAndSettle();
      expect(find.text('0 learned · 2 untrained'), findsOneWidget);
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
