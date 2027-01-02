import 'dart:async';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/game_tree.dart';
import 'package:chess_auto_prep/chess/training/line_order.dart';
import 'package:chess_auto_prep/chess/training/records.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/engines/engine_supervisor.dart';
import 'package:chess_auto_prep/features/trainer/lesson_view.dart';
import 'package:chess_auto_prep/features/trainer/train_pane.dart';
import 'package:chess_auto_prep/features/trainer/trainer.dart';
import 'package:chess_auto_prep/features/trainer/trainer_state.dart';
import 'package:chess_auto_prep/features/trainer/training_rows.dart';
import 'package:chess_auto_prep/features/trainer/training_scope.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/settings_store.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:chess_auto_prep/ui/choice_field.dart';
import 'package:chess_auto_prep/ui/theme.dart';
import 'package:chess_auto_prep/ui/toggle_chip.dart';
import 'package:chess_auto_prep/workspace/analysis/engine_analysis.dart';
import 'package:chess_auto_prep/workspace/board/move_field.dart';
import 'package:chess_auto_prep/workspace/book/repertoire_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/books_fixture.dart';
import '../../support/menus.dart';
import '../../support/scripted_files.dart';
import '../../support/scripted_progress.dart';
import '../../support/scripted_store.dart';
import '../../support/session_fixture.dart';

/// The one training home, in a repertoire of two chapters: what each scope
/// counts and offers, its chapters, its lines, its mistakes and its pauses.

const _main = '''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *

[Event "Italian"]

1. e4 e5 2. Nf3 Nc6 3. Bc4 *
''';

/// One line to train, of one move of the user's; a model game to read; and a
/// line with none of the user's moves: only the first is a line to train.
const _other = '''
// Color: White

[Event "Queen's Gambit"]

1. d4 d5 *

[Event "Model"]
[ModelGameResult "1-0"]

1. d4 Nf6 2. c4 *

[Event "Stub"]
[SetUp "1"]
[FEN "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"]

1... c5 *
''';

/// A chapter with more lines than are taken in at once.
final _many = [
  '// Color: White\n',
  for (var line = 1; line <= 12; line++)
    '[Event "Line $line"]\n\n1. e4 e5 2. Nf3 *\n',
].join('\n');

final _now = DateTime.utc(2026, 9, 22, 12);

/// The Italian's last move missed.
final _mistake = Attempt(
  key: (source: ref('KID', 'Main').path, id: 'line_ZTQgZTUgTmYzIE5jNiBCYz'),
  ply: 4,
  fen: const Fen(
    'r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3',
  ),
  played: 'Bb5',
  expected: 'Bc4',
  correct: false,
  phase: AttemptPhase.drilling,
  at: _now,
);

void main() {
  late SessionFixture session;
  late ScriptedProgress progress;
  late EngineAnalysis analysis;
  late RepertoireCatalog catalog;
  late SettingsStore settings;
  late MoveEntry moves;
  late Trainer trainer;
  late List<LineToRead> reads;
  var now = _now;

  final kidMain = ref('KID', 'Main');
  final kidOther = ref('KID', 'Other');

  // Built inside each test, so the trainer's futures run in the test's
  // zone and pumping lands its writes.
  Future<void> start(
    List<Attempt> attempts, {
    String main = _main,
    List<String> chapters = const ['Main', 'Other'],
  }) async {
    session = await openSession(main);
    session.store.documents[kidOther] = Opened(
      _other,
      scriptedRevision(_other),
    );
    final files = ScriptedFiles(
      listing: Repertoires([folder('KID', chapters)]),
    );
    progress = ScriptedProgress()..attempts.addAll(attempts);
    analysis = EngineAnalysis(
      session.session,
      () async => const StartFailed('test'),
    );
    catalog = RepertoireCatalog(files: files, root: '/repertoires');
    await catalog.refresh();
    settings = SettingsStore();
    moves = MoveEntry();
    reads = [];
    trainer = Trainer(
      session: session.session,
      chapters: ScopeReader(files: files, documents: session.store),
      files: progress,
      analysis: analysis,
      catalog: catalog,
      settings: settings,
      time: (now: () => now, jitter: () => 0),
      books: booksWith(),
    );
    trainer.selection.showRepertoire(catalog.repertoires.single);
    await trainer.reload();
  }

  setUp(() => now = _now);

  tearDown(() {
    trainer.dispose();
    moves.dispose();
    settings.dispose();
    catalog.dispose();
    analysis.dispose();
    session.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    List<Attempt> attempts = const [],
    String main = _main,
    List<String> chapters = const ['Main', 'Other'],
  }) async {
    await start(attempts, main: main, chapters: chapters);
    await tester.binding.setSurfaceSize(const Size(720, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: darkTheme(),
        home: Scaffold(
          body: TrainPane(trainer: trainer, moves: moves, onRead: reads.add),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  TrainerReady ready() => trainer.state as TrainerReady;

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// The menu of the row called [title].
  Future<void> open(WidgetTester tester, String title) =>
      openRowMenu(tester, find.text(title));

  Future<void> menu(WidgetTester tester, String title, String item) async {
    await open(tester, title);
    await tap(tester, find.text(item));
  }

  /// Turns the gear and takes [item] from what it shows.
  Future<void> option(WidgetTester tester, String item) async {
    await tap(tester, find.byTooltip('Training options'));
    await tap(tester, find.text(item));
  }

  Future<void> markEvery(WidgetTester tester, String how) async {
    await tap(tester, find.byTooltip('Training options'));
    await tap(tester, find.text('Mark every line $how'));
    await tap(tester, find.text('Mark $how'));
  }

  testWidgets('the whole repertoire is counted and offered to learn', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('KID'), findsOneWidget);
    expect(find.text('0 learned · 3 untrained'), findsOneWidget);
    expect(find.text('0 of 2 learned'), findsOneWidget);
    expect(find.text('0 of 1 learned'), findsOneWidget);
    expect(find.textContaining('Review '), findsNothing, reason: 'none due');

    await tap(tester, find.widgetWithText(FilledButton, 'Learn 3'));
    expect(find.byType(LessonView), findsOneWidget);
    expect(trainer.lesson!.left, 2);
  });

  Review learnedUntil(TrainingLine line, DateTime due) => Review(
    key: line.key,
    lineName: line.name,
    intervalDays: 1,
    lastRating: 'good',
    due: due,
  );

  testWidgets('one filled button: Review while lines are due, else Learn', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byType(FilledButton), findsOneWidget);
    final line = ready().lines.first;
    progress.reviews[line.key] = learnedUntil(line, _now);
    await trainer.reload();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Review 1'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Learn 2'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
  });

  testWidgets('a chapter clicked is trained alone, and Repertoire comes back '
      'to all of them', (tester) async {
    await pump(tester);
    await tap(tester, find.text('Other'));
    expect(trainer.selection.scope, TrainScope.chapter);
    expect(trainer.selection.chapter, kidOther);
    expect(find.text('0 learned · 1 untrained'), findsOneWidget);
    expect(find.text("Queen's Gambit"), findsOneWidget);
    expect(find.text('Chapters'), findsNothing, reason: 'its lines are shown');

    await tap(tester, find.text('Repertoire'));
    expect(find.text('0 learned · 3 untrained'), findsOneWidget);
    expect(find.text('Main'), findsOneWidget);
  });

  testWidgets('a line clicked is trained alone; its menu reads it', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, find.text('Lines'));
    await menu(tester, 'Italian', 'Read moves and notes');
    expect(reads.last.place, ReadIn.moves);
    expect(reads.last.sans, ['e4', 'e5', 'Nf3', 'Nc6', 'Bc4']);

    await tap(tester, find.text('Italian'));
    expect(trainer.lesson!.line.name, 'Italian');
    expect(trainer.lesson!.left, 0);
  });

  testWidgets('a line\'s menu marks it learned, and forgets it', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, find.text('Lines'));
    expect(find.byType(Checkbox), findsNothing, reason: 'nothing to choose');
    final ruy = ready().lines.first;
    await menu(tester, 'Ruy', 'Mark learned');
    expect(ready().progress.reviewOf(ruy).untrained, isFalse);
    expect(
      find.text('1 learned · 1 due tomorrow · 2 untrained'),
      findsOneWidget,
    );
    await menu(tester, 'Ruy', 'Mark untrained');
    expect(ready().progress.reviewOf(ruy).untrained, isTrue);
  });

  testWidgets('choosing lines trains only the ones picked', (tester) async {
    await pump(tester);
    await option(tester, 'Choose lines');
    expect(trainer.selection.choosing, isTrue);
    expect(find.text('Tick the lines to train.'), findsOneWidget);
    expect(find.byType(TrainingLineRow), findsNWidgets(5));
    expect(find.text('Chapters'), findsNothing, reason: 'lines are chosen');
    final first = tester.getTopLeft(find.byType(TrainingLineRow).first);
    // No option that says nothing about the lines ticked.
    await tap(tester, find.byTooltip('Training options'));
    expect(find.text('Mark every line learned'), findsOneWidget);
    expect(find.text('Review all learned lines'), findsNothing);
    expect(find.text('Pause repertoire training'), findsNothing);
    await tap(tester, find.byTooltip('Show the lines'));
    await tap(tester, find.text("Queen's Gambit"));
    expect(trainer.selection.picked, {
      ready().lines.firstWhere((l) => l.name == "Queen's Gambit").key,
    });
    expect(find.text('1 line chosen'), findsOneWidget);
    expect(tester.getTopLeft(find.byType(TrainingLineRow).first), first);
    expect(trainer.lesson, isNull, reason: 'a pick starts nothing');

    await tap(tester, find.widgetWithText(FilledButton, 'Learn 1'));
    expect(trainer.lesson!.line.name, "Queen's Gambit");
    expect(trainer.lesson!.left, 0);
  });

  testWidgets('Cancel leaves choosing for the chapters and all their lines', (
    tester,
  ) async {
    await pump(tester);
    await option(tester, 'Choose lines');
    await tap(tester, find.text('Ruy'));
    expect(trainer.queues.learnCount, 1);
    await tap(tester, find.text('Cancel'));
    expect(trainer.selection.choosing, isFalse);
    expect(trainer.selection.picked, isEmpty);
    expect(trainer.queues.learnCount, 3);
    expect(find.text('Chapters'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets('only a line a sitting would take can be ticked', (tester) async {
    await pump(tester);
    await tap(tester, find.text('Lines'));
    await menu(tester, 'Ruy', 'Exclude from training');
    await menu(tester, 'Italian', 'Read moves and notes');
    reads.clear();
    trainer.selection.pauseScope(true, chapter: kidOther);
    await tester.pumpAndSettle();
    await option(tester, 'Choose lines');
    expect(find.byType(Checkbox), findsOneWidget, reason: 'the Italian');
    for (final name in ['Ruy', "Queen's Gambit", 'Model']) {
      await tap(tester, find.text(name));
    }
    expect(trainer.selection.picked, isEmpty);
    expect(reads, isEmpty);
    expect(
      tester.getTopLeft(find.text('Ruy')).dx,
      tester.getTopLeft(find.text('Italian')).dx,
    );
  });

  testWidgets('a short chapter is its buttons and its lines, with no control '
      'that has nothing to do', (tester) async {
    await pump(tester);
    await tap(tester, find.text('Other'));
    expect(find.byType(SegmentedButton<TrainScope>), findsOneWidget);
    for (final gone in ['Lines', 'Mistakes · 0', 'Due', 'Course order']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(ToggleChip), findsNothing);
  });

  testWidgets('the head stands where it was while another scope is read', (
    tester,
  ) async {
    await pump(tester);
    List<Rect> head() => [
      tester.getRect(find.byType(SegmentedButton<TrainScope>)),
      tester.getRect(find.text('KID')),
    ];
    final before = head();
    final counts = tester.getTopLeft(find.text('0 learned · 3 untrained'));
    progress.readTakes = const Duration(seconds: 1);
    unawaited(trainer.reload());
    await tester.pump();
    expect(trainer.state, isA<TrainerLoading>());
    expect(head(), before);
    expect(tester.getTopLeft(find.text('Reading training progress…')), counts);
    await tester.pump(progress.readTakes);
    await tester.pumpAndSettle();
    expect(trainer.state, isA<TrainerReady>());
    expect(head(), before);
  });

  testWidgets('a paused repertoire offers Resume and keeps its lines out', (
    tester,
  ) async {
    await pump(tester);
    await option(tester, 'Pause repertoire training');
    expect(trainer.selection.scopePaused, isTrue);
    expect(
      find.text('Training is paused here. Your progress is kept.'),
      findsOneWidget,
    );
    expect(find.text('Paused'), findsNWidgets(2), reason: 'both chapters');
    expect(trainer.queues.learnCount, 0);

    await tap(tester, find.widgetWithText(FilledButton, 'Resume'));
    expect(trainer.selection.scopePaused, isFalse);
    expect(trainer.queues.learnCount, 3);
  });

  testWidgets('a paused chapter is said in the list and resumed from its own '
      'page', (tester) async {
    await pump(tester);
    await tap(tester, find.text('Other'));
    await option(tester, 'Pause chapter training');
    expect(trainer.selection.chapterPaused(kidOther), isTrue);
    expect(find.widgetWithText(FilledButton, 'Resume'), findsOneWidget);
    await tap(tester, find.text('Repertoire'));
    expect(find.text('Paused'), findsOneWidget);

    await tap(tester, find.text('Other'));
    await tap(tester, find.widgetWithText(FilledButton, 'Resume'));
    expect(trainer.selection.chapterPaused(kidOther), isFalse);
  });

  testWidgets('a paused chapter\'s due lines are not counted as due', (
    tester,
  ) async {
    await pump(tester);
    final line = ready().lines.first;
    progress.reviews[line.key] = learnedUntil(line, _now);
    await trainer.reload();
    await tester.pumpAndSettle();
    expect(find.text('1 learned · 1 due · 2 untrained'), findsOneWidget);
    expect(find.text('1 of 2 learned · 1 due'), findsOneWidget);
    trainer.selection.pauseScope(true, chapter: kidMain);
    await tester.pumpAndSettle();
    expect(find.text('0 learned · 1 untrained · 2 paused'), findsOneWidget);
    expect(find.text('1 of 2 learned'), findsOneWidget);
    expect(trainer.queues.reviewCount, 0);
  });

  testWidgets('a window left open overnight counts the new day\'s lines when '
      'it is returned to', (tester) async {
    await pump(tester);
    final line = ready().lines.first;
    progress.reviews[line.key] = learnedUntil(
      line,
      _now.add(const Duration(days: 1)),
    );
    await trainer.reload();
    await tester.pumpAndSettle();
    expect(find.textContaining('· 1 due tomorrow ·'), findsOneWidget);
    now = _now.add(const Duration(hours: 20));
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('· 1 due ·'), findsOneWidget);
  });

  testWidgets('a chapter\'s menu learns, reviews and pauses that chapter', (
    tester,
  ) async {
    await pump(tester);
    await menu(tester, 'Other', 'Pause chapter training');
    expect(trainer.selection.chapterPaused(kidOther), isTrue);
    await menu(tester, 'Other', 'Resume chapter training');
    expect(trainer.selection.chapterPaused(kidOther), isFalse);

    await menu(tester, 'Main', 'Learn this chapter');
    expect(trainer.lesson!.left, 1, reason: 'the two lines of Main');
    trainer.leave();
    final line = ready().lines.first;
    progress.reviews[line.key] = learnedUntil(line, _now);
    await trainer.reload();
    await tester.pumpAndSettle();
    await menu(tester, 'Main', 'Review this chapter');
    expect(trainer.lesson!.line.key, line.key);
    expect(trainer.selection.scope, TrainScope.repertoire);
  });

  testWidgets('a line\'s menu excludes it, when it cannot be trained, and '
      'brings it back', (tester) async {
    await pump(tester);
    await tap(tester, find.text('Lines'));
    await menu(tester, 'Ruy', 'Exclude from training');
    final ruy = ready().lines.first;
    expect(ready().progress.reviewOf(ruy).excluded, isTrue);
    expect(find.text('Excluded'), findsOneWidget);
    await open(tester, 'Ruy');
    expect(find.text('Train this line'), findsNothing);
    await tap(tester, find.text('Include in training'));
    expect(ready().progress.reviewOf(ruy).excluded, isFalse);
  });

  testWidgets('a long list is searched, by name, chapter or move; a short '
      'one is shown whole', (tester) async {
    await pump(tester, main: _many);
    Future<void> search(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
    }

    expect(find.byType(TextField), findsNothing, reason: 'two chapters');
    await tap(tester, find.text('Lines'));
    await search('other');
    expect(find.byType(TrainingLineRow), findsNWidgets(3));
    await search('c4');
    expect(find.text('Model'), findsOneWidget);
    expect(find.text('Stub'), findsNothing);
    await search('zzz');
    expect(find.text('Nothing matches "zzz".'), findsOneWidget);
    // A list with no search of its own is all there.
    await tap(tester, find.text('Chapters'));
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Main'), findsOneWidget);
    expect(find.text('Other'), findsOneWidget);
  });

  testWidgets('the scope\'s mistakes are listed and put their position on the '
      'board', (tester) async {
    await pump(tester, attempts: [_mistake]);
    await tap(tester, find.text('Mistakes · 1'));
    await tap(tester, find.text('Book: 3.Bc4  ·  You: 3.Bb5'));
    expect(reads.last.place, ReadIn.board);
    expect(reads.last.sans, ['e4', 'e5', 'Nf3', 'Nc6']);
    await tap(tester, find.text('Chapters'));
    await tap(tester, find.text('Other'));
    expect(find.textContaining('Mistakes'), findsNothing);
  });

  testWidgets('a mistake made before the line was changed shows no other '
      'position for its own', (tester) async {
    await pump(
      tester,
      attempts: [_mistake],
      main: _main.replaceFirst(
        '[Event "Italian"]\n\n1. e4 e5 2. Nf3 Nc6 3. Bc4 *',
        '[Event "Italian"]\n[LineID "${_mistake.key.id}"]\n\n'
            '1. d4 d5 2. c4 e6 3. Nc3 *',
      ),
    );
    await tap(tester, find.text('Mistakes · 1'));
    expect(find.text('Italian'), findsOneWidget);
    await tap(tester, find.text('Book: 3.Bc4  ·  You: 3.Bb5'));
    expect(reads, isEmpty);
  });

  testWidgets('a line from another position is not shown from where the one '
      'above it leaves', (tester) async {
    String ending(String name, String black) =>
        '[Event "$name"]\n[SetUp "1"]\n[FEN "$black/8/8/3K4/3P4/8/8/8 w - - 0 1"]'
        '\n\n';
    await pump(
      tester,
      main:
          '// Color: White\n\n'
          '${ending('King on d8', '3k4')}1. Kd6 Ke8 2. Kc7 *\n\n'
          '${ending('King on f8', '5k2')}1. Kd6 Ke8 2. Ke6 *\n',
    );
    await tap(tester, find.text('Lines'));
    expect(find.textContaining('1.Kd6 Ke8 2.Kc7'), findsOneWidget);
    expect(find.textContaining('1.Kd6 Ke8 2.Ke6'), findsOneWidget);
  });

  testWidgets('reviews take every learned line when told', (tester) async {
    await pump(tester);
    await markEvery(tester, 'learned');
    expect(find.textContaining('3 learned · '), findsOneWidget);
    expect(trainer.queues.reviewCount, 0);
    expect(find.text('Nothing due.'), findsOneWidget);
    await tap(tester, find.text('Lines'));
    expect(
      find.text('Nothing due. Click a line to practice it.'),
      findsOneWidget,
    );

    await option(tester, 'Review all learned lines');
    expect(
      find.widgetWithText(FilledButton, 'Review 3 learned'),
      findsOneWidget,
    );
    expect(trainer.options.reviewAll, isTrue);
    expect(settings.value.training.reviewAll, isTrue);
    expect(trainer.queues.reviewCount, 3);
    // A setting leaves the options up; an act puts the lines back.
    await tap(tester, find.text('Review all learned lines'));
    expect(trainer.options.reviewAll, isFalse);
    await tap(tester, find.byTooltip('Show the lines'));
    expect(find.textContaining('Review 3'), findsNothing);

    await markEvery(tester, 'untrained');
    expect(find.text('0 learned · 3 untrained'), findsOneWidget);
  });

  testWidgets('the options take the place of the lines, say what is on, and '
      'give the lines back', (tester) async {
    await pump(tester);
    await tap(tester, find.text('Lines'));
    expect(find.byType(TrainingLineRow), findsWidgets);
    await tap(tester, find.byTooltip('Training options'));
    expect(find.byType(TrainingLineRow), findsNothing);
    bool ticked() => tester.widget<Checkbox>(find.byType(Checkbox)).value!;
    expect(ticked(), isFalse);
    await tap(tester, find.text('Review all learned lines'));
    expect(ticked(), isTrue);
    await tap(tester, find.text('Review all learned lines'));
    expect(ticked(), isFalse);

    expect(find.text('Training order'), findsOneWidget);
    await tester.enterText(find.byType(ChoiceField), 'Course order');
    await tester.pumpAndSettle();
    expect(trainer.order, LineOrder.course);
    await tap(tester, find.byTooltip('Show the lines'));
    expect(find.byType(TrainingLineRow), findsWidgets);
  });

  testWidgets('lines left out are taken back in at once', (tester) async {
    await pump(tester);
    await tap(tester, find.text('Lines'));
    await tap(tester, find.byTooltip('Training options'));
    expect(find.text('Include excluded lines'), findsNothing);
    await tap(tester, find.byTooltip('Show the lines'));
    await menu(tester, "Queen's Gambit", 'Exclude from training');
    expect(find.textContaining('1 excluded'), findsOneWidget);
    await option(tester, 'Include excluded lines');
    expect(find.textContaining('excluded'), findsNothing);
  });

  testWidgets('a model game and a line with none of the user\'s moves have '
      'nothing to tick or train', (tester) async {
    await pump(tester);
    await tap(tester, find.text('Other'));
    expect(find.byType(TrainingLineRow), findsNWidgets(3));
    expect(find.text('Game'), findsOneWidget);
    await open(tester, 'Model');
    expect(find.text('Mark learned'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Model'));
    expect(trainer.lesson, isNull);
    expect(reads.single.place, ReadIn.moves);
  });

  testWidgets('a progress change that did not save is said', (tester) async {
    await pump(tester);
    progress.nextWrite = const ProgressFailed('disk full');
    await markEvery(tester, 'learned');
    expect(
      find.text('Could not save training progress: disk full'),
      findsOneWidget,
    );
  });

  testWidgets('a change that did not save is no longer said once the progress '
      'is read again', (tester) async {
    await pump(tester);
    progress.nextWrite = const ProgressFailed('disk full');
    await markEvery(tester, 'learned');
    const said = 'Could not save training progress: disk full';
    expect(find.text(said), findsOneWidget);
    await option(tester, 'Reload progress');
    expect(find.text(said), findsNothing);
  });

  testWidgets('unsaved changes are said not to be in the training, until '
      'they are saved', (tester) async {
    await pump(tester);
    const said =
        'Unsaved changes in “Main” are not in the training until you save '
        'them.';
    expect(find.text(said), findsNothing);
    session.session.holdsEdits = true;
    session.session.setComment(NodePath.of(const [0]), 'Held');
    await tester.pumpAndSettle();
    expect(find.text(said), findsOneWidget);
    session.session.keepHeld();
    await tester.pumpAndSettle();
    expect(find.text(said), findsNothing);
  });

  for (final (name, size, scale) in [
    ('narrow', const Size(320, 420), 1.0),
    ('at 200% text', const Size(420, 480), 2.0),
  ]) {
    testWidgets('the home fits $name on every list', (tester) async {
      await pump(tester, attempts: [_mistake], main: _many);
      await tester.binding.setSurfaceSize(size);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      for (final list in ['Lines', 'Mistakes · 1', 'Chapters']) {
        await tester.ensureVisible(find.text(list));
        await tester.pumpAndSettle();
        await tap(tester, find.text(list));
        expect(tester.takeException(), isNull, reason: list);
      }
    });
  }
}
