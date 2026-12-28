// Repertoires in the window: what there is to train today, over the list; the
// card turned between Read, Edit and Train, whose board is larger; a lesson
// that nothing on screen answers; and a sitting that outlives a look
// elsewhere, with Back and Forward going through Train.
import 'dart:async';

import 'package:chess_auto_prep/app/mode.dart';
import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/features/books/books_panel.dart';
import 'package:chess_auto_prep/features/trainer/lesson.dart';
import 'package:chess_auto_prep/features/trainer/lesson_view.dart';
import 'package:chess_auto_prep/features/trainer/recap_view.dart';
import 'package:chess_auto_prep/features/trainer/today_button.dart';
import 'package:chess_auto_prep/features/trainer/training_selection.dart';
import 'package:chess_auto_prep/storage/chapter_files.dart';
import 'package:chess_auto_prep/storage/pgn_document_store.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:chess_auto_prep/ui/app_action.dart';
import 'package:chess_auto_prep/ui/app_keys.dart';
import 'package:chess_auto_prep/ui/pane_tabs.dart';
import 'package:chess_auto_prep/workspace/board/board_view.dart';
import 'package:chess_auto_prep/workspace/board/nav_row.dart';
import 'package:chess_auto_prep/workspace/document/chapter_commands.dart';
import 'package:chess_auto_prep/workspace/reading/edit_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/fixtures.dart';
import '../support/repertoire_sides.dart';
import '../support/scripted_files.dart';
import '../support/window_fixture.dart';

void main() {
  late WindowFixture w;
  late DateTime now;
  final lines = trainingLines(
    parseChapter(name: 'Main', text: blackChapter),
    source: kidMain.path,
  );

  setUpAll(loadAppFonts);
  setUp(() {
    now = DateTime.utc(2026, 9, 25, 9);
    w = WindowFixture(now: () => now);
  });
  tearDown(() => w.dispose());

  /// Line [i] of KID, learned and due on [day].
  void due(int i, DateTime day) => w.progress.reviews[lines[i].key] = Review(
    key: lines[i].key,
    lineName: lines[i].name,
    intervalDays: 1,
    lastRating: 'good',
    due: day,
  );

  Future<void> show(
    WidgetTester tester, {
    ChapterRef? open,
    Size size = const Size(1400, 800),
    double text = 1,
  }) async {
    if (open != null) await w.requests.open(open);
    await w.pumpShell(tester, openFolders: false);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
  }

  Finder side(String name) =>
      find.descendant(of: find.byType(EditSwitch), matching: find.text(name));

  Future<void> turn(WidgetTester tester, String name) async {
    await tester.tap(side(name));
    await tester.pumpAndSettle();
  }

  Finder today(Finder what) =>
      find.descendant(of: find.byType(TodayButton), matching: what);
  Finder button(String label) =>
      today(find.widgetWithText(OutlinedButton, label));

  group('today', () {
    testWidgets('says how many lines are due, and Review starts them', (
      tester,
    ) async {
      due(0, now);
      due(1, now.add(const Duration(days: 9)));
      await show(tester);
      expect(
        find.byTooltip('Review the line due in Test book'),
        findsOneWidget,
      );
      expect(find.text('1 due'), findsOneWidget, reason: 'on its repertoire');

      await tester.tap(button('Review 1'));
      await tester.pumpAndSettle();
      expect(w.requests.training, isTrue);
      expect(w.lineTrainer.lesson?.line.key, lines[0].key);
      expect(w.lineTrainer.selection.scope, TrainScope.book);
      expect(find.byType(LessonView), findsOneWidget);
    });

    testWidgets('with none due, Learn starts new ones', (tester) async {
      await show(tester);
      expect(find.byTooltip('Learn new lines of Test book'), findsOneWidget);
      await tester.tap(button('Learn'));
      await tester.pumpAndSettle();
      expect(w.lineTrainer.lesson?.kind, SittingKind.learn);
    });

    testWidgets('with every line learned there is nothing to press, until '
        'the book has a new one', (tester) async {
      await show(tester);
      for (final folder in w.library.repertoires) {
        for (final ref in folder.chapters) {
          final text = (w.store.documents[ref] as Opened).text;
          for (final line in trainingLines(
            parseChapter(name: ref.name, text: text),
            source: ref.path,
          )) {
            w.progress.reviews[line.key] = Review(
              key: line.key,
              lineName: line.name,
              intervalDays: 9,
              lastRating: 'good',
              due: now.add(const Duration(days: 9)),
            );
          }
        }
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(today(find.byType(OutlinedButton)), findsNothing);

      w.progress.reviews.remove(lines[0].key);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(button('Learn'), findsOneWidget);
    });

    testWidgets('counts the opening book in use, and no paused chapter', (
      tester,
    ) async {
      due(0, now);
      await show(tester);
      final books = w.parts.books;
      final kid = w.library.repertoires.firstWhere((r) => r.name == 'KID');
      books.setRepertoire(books.active, kid, false);
      await tester.pumpAndSettle();
      expect(today(find.textContaining('Review')), findsNothing);
      expect(find.text('1 due'), findsOneWidget, reason: 'still due in KID');

      books.activate(null);
      await tester.pumpAndSettle();
      expect(button('Review 1'), findsOneWidget);
      w.lineTrainer.selection.pauseScope(true, chapter: kidMain);
      await tester.pumpAndSettle();
      expect(today(find.textContaining('Review')), findsNothing);
    });

    testWidgets('the book it counts is changed among the opening books, and '
        'stays so back in the list', (tester) async {
      due(0, now);
      await show(tester, open: kidMain, size: const Size(1280, 720));
      expect(
        find.byTooltip('Review the line due in Test book'),
        findsOneWidget,
        reason: 'over the chapters',
      );
      await tester.tap(find.widgetWithText(TabFace, 'Repertoires'));
      await tester.pumpAndSettle();
      await chooseAction(tester, TopMenu.file, 'Edit opening books');
      await tester.tap(find.text('Stop using'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back to repertoires'));
      await tester.pumpAndSettle();
      expect(w.parts.books.active.all, isTrue);
      expect(find.byTooltip('Review the line due'), findsOneWidget);
    });

    testWidgets('is counted again when the window is returned to on another '
        'day, and when a sitting ends', (tester) async {
      due(0, now.add(const Duration(days: 1)));
      await show(tester);
      expect(
        find.byTooltip(
          'Learn new lines of Test book\nNone due today, 1 tomorrow',
        ),
        findsOneWidget,
      );
      now = now.add(const Duration(days: 1));
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(button('Review 1'), findsOneWidget);

      await tester.tap(button('Review 1'));
      await tester.pumpAndSettle();
      due(0, now.add(const Duration(days: 3)));
      w.lineTrainer.leave();
      await tester.pumpAndSettle();
      expect(today(find.textContaining('Review')), findsNothing);
    });

    testWidgets('counts no line that was deleted since', (tester) async {
      due(0, now);
      await show(tester, open: kidMain);
      expect(button('Review 1'), findsOneWidget);
      expect(deleteLine(w.session, 0), isNull);
      await tester.runAsync(w.saver.flush);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(today(find.textContaining('Review')), findsNothing);
    });

    testWidgets('says when the progress cannot be read', (tester) async {
      w.progress.readAs = const ProgressUnreadable(
        'repertoire_reviews.csv',
        1,
        wholeFile: true,
      );
      await show(tester);
      expect(find.text('Training progress could not be read'), findsOneWidget);
      expect(today(find.byType(OutlinedButton)), findsNothing);
      w.progress.readAs = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Training progress could not be read'), findsNothing);
      expect(button('Learn'), findsOneWidget);
    });

    testWidgets('a repertoire with no chapters yet is not counted for ever', (
      tester,
    ) async {
      w.chapterFiles.listing = Repertoires([folder('New', const [])]);
      await show(tester);
      expect(today(find.byType(OutlinedButton)), findsNothing);
      final button = tester.widget<TodayButton>(find.byType(TodayButton));
      expect(button.due.inUse, 0, reason: 'counted');
    });

    testWidgets('a paused lesson is what there is to go on with', (
      tester,
    ) async {
      due(0, now);
      await show(tester, open: kidMain);
      w.requests.toTrain();
      await tester.pumpAndSettle();
      w.lineTrainer.review();
      final lesson = w.lineTrainer.lesson;
      await tester.pumpAndSettle();
      w.requests.switchTo(Mode.study);
      await tester.pumpAndSettle();
      w.requests.offTrain();
      await tester.pumpAndSettle();
      await tester.tap(button('Resume'));
      await tester.pumpAndSettle();
      expect(w.requests.training, isTrue);
      expect(w.lineTrainer.lesson, same(lesson));
      expect(lesson!.suspended, isFalse);
    });
  });

  for (final (size, text) in const [
    (Size(1400, 800), 1.0),
    (Size(1280, 720), 1.0),
    (Size(960, 600), 1.0),
    (Size(1280, 720), 2.0),
    (Size(960, 1080), 2.0),
  ]) {
    testWidgets('Read and Edit turn with the board and the switch where they '
        'were, and Train has a board no smaller, at $size and $text× text', (
      tester,
    ) async {
      await show(tester, open: kidMain, size: size, text: text);
      Rect board() => tester.getRect(find.byType(BoardView).first);
      final foot = tester.getRect(find.byType(EditSwitch));
      final before = board();
      final end = find.byTooltip(AppKey.end.tip('End'));
      final arrow = tester.getCenter(end);
      for (final to in ['Train', 'Read', 'Edit', 'Train', 'Edit', 'Read']) {
        await turn(tester, to);
        expect(tester.takeException(), isNull);
        expect(w.requests.training, to == 'Train');
        final switched = tester.getRect(find.byType(EditSwitch));
        if (to == 'Train') {
          expect(board().width, greaterThanOrEqualTo(before.width));
          expect(board().topLeft.dy, before.top);
          expect(switched.top, foot.top);
          continue;
        }
        expect(board(), before, reason: to);
        expect(switched, foot, reason: to);
        expect(tester.getCenter(end), arrow, reason: to);
      }
    });
  }

  for (final size in const [Size(1280, 720), Size(1920, 900)]) {
    testWidgets('Train has a large board, which a lesson leaves where it is '
        'from its start to its end, at $size', (tester) async {
      due(0, now);
      await show(tester, open: kidMain, size: size);
      List<Rect> places() => [
        tester.getRect(find.byType(BoardView).first),
        tester.getRect(find.byType(NavRow)),
      ];
      final edit = places();
      await turn(tester, 'Train');
      final before = places();
      expect(before.first.width, greaterThan(edit.first.width + 40));
      w.lineTrainer.review();
      await tester.pumpAndSettle();
      final lesson = w.lineTrainer.lesson!;
      expect(w.lineTrainer.board.value, isNotNull);
      expect(places(), before);
      while (lesson.state is! SittingOver) {
        lesson.claim.onMove?.call(lesson.line.moves[lesson.drill.shown].uci);
        await tester.pump(const Duration(milliseconds: 100));
        expect(places(), before);
      }
      await tester.pumpAndSettle();
      expect(places(), before);
      w.lineTrainer.leave();
      await turn(tester, 'Edit');
      expect(places(), edit);
    });
  }

  testWidgets('a move typed while the reply is on its way is all there when '
      'it is asked for', (tester) async {
    due(0, now);
    await show(tester, open: kidMain);
    await tester.tap(button('Review 1'));
    await tester.pumpAndSettle();
    final lesson = w.lineTrainer.lesson!;
    Future<void> type(String san) async {
      for (final letter in san.split('')) {
        await tester.sendKeyEvent(
          LogicalKeyboardKey(letter.toLowerCase().codeUnitAt(0)),
          character: letter,
        );
      }
      await tester.pump();
    }

    final sans = [
      for (var ply = lesson.drill.shown; ply < lesson.line.moves.length; ply++)
        if (lesson.line.isYours(ply)) lesson.line.moves[ply].san,
    ];
    await type(sans[0]);
    expect(lesson.drill.takesMoves, isFalse, reason: 'the reply is coming');
    // Its first letter before it is asked for, the rest after.
    await type(sans[1][0]);
    for (var i = 0; i < 20 && !lesson.drill.takesMoves; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await type(sans[1].substring(1));
    await tester.pump();
    expect(lesson.drill.missed, isEmpty);
    expect(lesson.drill.shown, greaterThan(2));
    await tester.pumpAndSettle();
  });

  /// Every word on screen, and every word a screen reader says.
  Set<String> said(WidgetTester tester) => {
    for (final text in tester.widgetList<RichText>(find.byType(RichText)))
      text.text.toPlainText(),
    for (final tip in tester.widgetList<Tooltip>(find.byType(Tooltip)))
      ?tip.message,
  };

  testWidgets('nothing on screen answers a lesson: not the list, the '
      'chapters, the tabs or the strip', (tester) async {
    due(0, now);
    due(1, now);
    await show(tester, open: kidMain);
    await turn(tester, 'Train');
    w.lineTrainer.review();
    await tester.pumpAndSettle();
    expect(w.lineTrainer.lesson!.drill.move.san, 'c5');
    final giving = said(tester)
        .where((text) => RegExp(r'c5|Sicilian|Nf3|Nc3|♞|♘').hasMatch(text))
        .toList();
    expect(giving, isEmpty);
  });

  group('a sitting', () {
    Future<Lesson> start(WidgetTester tester) async {
      due(0, now);
      await show(tester, open: kidMain);
      await turn(tester, 'Train');
      w.lineTrainer.review();
      await tester.pumpAndSettle();
      return w.lineTrainer.lesson!;
    }

    testWidgets('waits while another mode, or Study’s own lines, are looked '
        'at', (tester) async {
      final lesson = await start(tester);
      for (final mode in [Mode.pgnViewer, Mode.study, Mode.players]) {
        w.requests.switchTo(mode);
        await tester.pumpAndSettle();
        expect(w.lineTrainer.lesson, same(lesson));
        expect(lesson.suspended, isTrue, reason: '$mode');
        w.requests.switchTo(Mode.repertoires);
        await tester.pumpAndSettle();
        expect(w.requests.training, isTrue, reason: 'as it was left');
        w.lineTrainer.resume();
        await tester.pumpAndSettle();
        expect(find.byType(LessonView), findsOneWidget);
      }
    });

    /// Plays the lesson out: every move asked for, right.
    Future<void> playOut(WidgetTester tester, Lesson lesson) async {
      while (lesson.state is! SittingOver) {
        lesson.claim.onMove?.call(lesson.line.moves[lesson.drill.shown].uci);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('that is over shows its missed moves on the board, until the '
        'file is stepped through', (tester) async {
      due(0, now);
      await show(tester, open: kidMain);
      await tester.tap(button('Review 1'));
      await tester.pumpAndSettle();
      final lesson = w.lineTrainer.lesson!;
      final line = lesson.line;
      Future<void> answer(String uci) async {
        lesson.play(uci);
        await tester.pump(const Duration(seconds: 1));
      }

      final right = line.moves[lesson.drill.shown].uci;
      final ply = lesson.drill.shown;
      await answer('a7a6');
      expect(find.textContaining('You played'), findsOneWidget);
      await answer(right);
      await playOut(tester, lesson);
      expect(find.text('Nothing more due today. 1 tomorrow.'), findsOneWidget);
      await tester.tap(find.textContaining('Book: '));
      await tester.pumpAndSettle();
      BoardView board() => tester.widget(find.byType(BoardView).first);
      expect(board().fen, line.fenBefore(ply));
      expect(board().shapes, hasLength(1));
      final analysis = w.parts.workspace.analysis;
      expect(analysis.paused, isFalse, reason: 'nothing is hidden any more');
      expect(analysis.position, line.fenBefore(ply));
      w.session.cursor.toEnd();
      await tester.pumpAndSettle();
      expect(board().fen, w.session.cursor.boardFen);
      expect(analysis.position, w.session.cursor.boardFen);
      expect(find.byType(RecapView), findsOneWidget);
    });

    testWidgets('that is over is left, not paused, when the card is turned', (
      tester,
    ) async {
      final lesson = await start(tester);
      await playOut(tester, lesson);
      expect(find.byType(LessonView), findsOneWidget);
      await turn(tester, 'Edit');
      expect(button('Resume'), findsNothing);
      expect(w.lineTrainer.lesson, isNull);
      await turn(tester, 'Train');
      expect(find.textContaining('Paused'), findsNothing);
    });

    testWidgets('resumed over another chapter ends in its recap, and keeps '
        'its scope', (tester) async {
      due(0, now);
      await show(tester);
      await tester.tap(button('Review 1'));
      await tester.pumpAndSettle();
      final lesson = w.lineTrainer.lesson!;
      await w.requests.open(benkoMain);
      await tester.pumpAndSettle();
      expect(lesson.suspended, isTrue);
      w.lineTrainer.resume();
      await tester.pumpAndSettle();
      await playOut(tester, lesson);
      expect(w.lineTrainer.lesson, same(lesson));
      expect(w.lineTrainer.selection.scope, TrainScope.book);
      w.lineTrainer.leave();
      await tester.pumpAndSettle();
      expect(w.lineTrainer.selection.scope, TrainScope.book);
      // A chapter opened after that is trained, as ever.
      await w.requests.open(kidMain);
      await tester.pumpAndSettle();
      expect(w.lineTrainer.selection.scope, TrainScope.chapter);
    });

    testWidgets('goes on over a move written into its file on Edit', (
      tester,
    ) async {
      final lesson = await start(tester);
      await turn(tester, 'Edit');
      w.session.playMove('a7a6');
      await tester.runAsync(w.saver.flush);
      await tester.pumpAndSettle();
      expect((w.store.documents[kidMain] as Opened).text, contains('a6'));
      await turn(tester, 'Train');
      expect(w.lineTrainer.lesson, same(lesson));
      await tester.tap(find.widgetWithText(FilledButton, 'Resume'));
      await tester.pumpAndSettle();
      expect(find.byType(LessonView), findsOneWidget);
      expect(w.lineTrainer.board.value, isNotNull);
    });
  });

  testWidgets('Back and Forward go between Train and where it was left for', (
    tester,
  ) async {
    await show(tester, open: kidMain);
    await turn(tester, 'Train');
    w.requests.switchTo(Mode.study);
    await tester.pumpAndSettle();
    unawaited(w.requests.back());
    await tester.pumpAndSettle();
    expect((w.requests.mode, w.requests.training), (Mode.repertoires, true));
    unawaited(w.requests.forward());
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.study);
    // Turned off Train since, Back still goes to the side the user was on.
    w.requests.offTrain();
    await tester.pumpAndSettle();
    expect(w.requests.training, isFalse);
    expect(w.session.source, kidMain);
    unawaited(w.requests.back());
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.study);
    unawaited(w.requests.back());
    await tester.pumpAndSettle();
    expect((w.requests.mode, w.requests.training), (Mode.repertoires, true));
  });

  group('left on Train, it comes up to be read when', () {
    Future<void> leaveOnTrain(WidgetTester tester) async {
      await show(tester, open: kidMain);
      await turn(tester, 'Train');
      w.requests.switchTo(Mode.players);
      await tester.pumpAndSettle();
    }

    void isRead() {
      expect((w.requests.mode, w.requests.training), (Mode.repertoires, false));
      expect(w.requests.backTo?.mode, Mode.players);
    }

    testWidgets('a book move found elsewhere is opened', (tester) async {
      await leaveOnTrain(tester);
      await w.requests.readInRepertoires(kidMain, const ['c5', 'Nf3']);
      await tester.pumpAndSettle();
      isRead();
      expect(w.session.cursor.currentMove?.san, 'Nf3');
      expect(find.byType(LessonView), findsNothing);
    });
  });

  testWidgets('the pencil beside any book chip brings the books up in the '
      'list, on Train as it was left', (tester) async {
    await show(tester, open: kidMain);
    await turn(tester, 'Train');
    w.requests.switchTo(Mode.myGames);
    await tester.pumpAndSettle();
    w.requests.editBooks();
    await tester.pumpAndSettle();
    expect(w.requests.mode, Mode.repertoires);
    expect(find.byType(BooksPanel), findsOneWidget);
    expect(find.byType(TodayButton), findsNothing);
    await tester.tap(find.byTooltip('Back to repertoires'));
    await tester.pumpAndSettle();
    expect(find.byType(BooksPanel), findsNothing);
    expect(find.byType(TodayButton), findsOneWidget);
  });
}
