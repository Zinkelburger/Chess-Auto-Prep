import 'dart:async';

import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/training/drill.dart';
import 'package:chess_auto_prep/chess/training/records.dart';
import 'package:chess_auto_prep/chess/training/schedule.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:chess_auto_prep/chess/training/training_options.dart';
import 'package:chess_auto_prep/features/trainer/lesson.dart';
import 'package:chess_auto_prep/features/trainer/progress.dart';
import 'package:chess_auto_prep/storage/training_progress.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/scripted_progress.dart';

/// Lines of one repertoire share their first moves: what a sitting asks of
/// them, and what it makes of a move that is right in another line.
const _source = '/repertoires/Ruy/Main.pgn';
final _now = DateTime.utc(2026, 9, 22, 12);

String _chapter(List<String> lines, {String side = 'White'}) => [
  '// Color: $side\n',
  for (final (i, moves) in lines.indexed) '[Event "Line $i"]\n\n$moves *\n',
].join('\n');

const _ruy = '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O';

/// Five lines through 5.O-O, each with moves of its own after it.
const _tree = [
  '$_ruy Be7 6. Re1 b5 7. Bb3',
  '$_ruy Nxe4 6. d4 b5 7. Bb3',
  '$_ruy Bc5 6. c3 b5 7. Bc2',
  '$_ruy d6 6. c3 Bd7 7. d4',
  '$_ruy b5 6. Bb3 Bb7 7. d3',
];

const _pair = [
  '1. e4 e5 2. Nf3 Nc6 3. Bb5',
  '1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 4. d3',
];

void main() {
  late ScriptedProgress files;
  late TrainingProgress progress;
  late List<TrainingLine> lines;

  Lesson sitting(
    FakeAsync async,
    List<String> pgn, {
    SittingKind kind = SittingKind.review,
    int? take,
    Set<int> learned = const {},
    String lastRating = 'good',
    bool rateReviews = false,
    bool replay = true,
    String side = 'White',
  }) {
    files = ScriptedProgress();
    lines = trainingLines(
      parseChapter(
        name: 'Main',
        text: _chapter(pgn, side: side),
      ),
      source: _source,
    );
    for (final (i, line) in lines.indexed) {
      if (kind == SittingKind.learn && !learned.contains(i)) continue;
      files.reviews[line.key] = Review(
        key: line.key,
        lineName: line.name,
        intervalDays: 4,
        lastRating: lastRating,
        due: _now.subtract(const Duration(hours: 1)),
      );
    }
    late ProgressRead read;
    unawaited(files.read({_source}).then((r) => read = r));
    async.flushMicrotasks();
    progress = TrainingProgress(
      files: files,
      loaded: read as ProgressLoaded,
      time: (now: () => _now, jitter: () => 0),
    );
    addTearDown(progress.dispose);
    final lesson = Lesson(
      kind: kind,
      lines: [
        for (final (i, line) in lines.indexed)
          if (!learned.contains(i) && (take == null || i < take)) line,
      ],
      scope: lines,
      progress: progress,
      options: TrainingOptions(
        rateReviews: rateReviews,
        replayMistakes: replay,
      ),
    );
    addTearDown(lesson.dispose);
    return lesson;
  }

  /// Lets every timed moment pass until the lesson waits on the user.
  void settle(FakeAsync async) => async.elapse(const Duration(seconds: 30));

  void play(FakeAsync async, Lesson lesson, String uci) {
    lesson.play(uci);
    settle(async);
  }

  /// Plays [uci], which is wrong, and goes on once the right move is shown.
  void miss(FakeAsync async, Lesson lesson, String uci) {
    play(async, lesson, uci);
    expect(lesson.drill.stage, isA<Correcting>());
    lesson.next();
    settle(async);
  }

  String ask(Lesson lesson) => lesson.drill.move.san;
  String right(Lesson lesson) =>
      lesson.drill.line.moves[lesson.drill.shown].uci;

  /// Plays the sitting to its end without a mistake; the moves shown and
  /// asked for, by line and in order.
  ({List<String> shown, List<String> asked}) playOut(
    FakeAsync async,
    Lesson lesson,
  ) {
    final shown = <String>[], asked = <String>[];
    settle(async);
    while (lesson.state is Drilling) {
      if (lesson.drill.stage is Showing) {
        shown.add(ask(lesson));
        lesson.next();
      } else {
        if (lesson.drill.pass == Pass.quiz) asked.add(ask(lesson));
        play(async, lesson, right(lesson));
      }
    }
    expect(lesson.state, isA<SittingOver>());
    return (shown: shown, asked: asked);
  }

  group('moves the lines of a sitting share', () {
    const trunk = ['e4', 'Nf3', 'Bb5', 'Ba4', 'O-O'];
    const own = [
      'Re1',
      'Bb3',
      'd4',
      'Bb3',
      'c3',
      'Bc2',
      'c3',
      'd4',
      'Bb3',
      'd3',
    ];

    test('are asked once in a review', () {
      fakeAsync((async) {
        final lesson = sitting(async, _tree);
        expect(playOut(async, lesson).asked, [...trunk, ...own]);
        expect((lesson.recap.lines, lesson.recap.clean), (5, 5));
        expect(files.reviews.values.map((r) => r.lastRating).toSet(), {'good'});
      });
    });

    test('are shown once and asked once when learning', () {
      fakeAsync((async) {
        final lesson = sitting(async, _tree, kind: SittingKind.learn);
        final went = playOut(async, lesson);
        expect(went.shown, [...trunk, ...own]);
        expect(went.asked, [...trunk, ...own]);
      });
    });

    test('are not shown when a learned line already has them', () {
      fakeAsync((async) {
        final lesson = sitting(
          async,
          _tree.take(2).toList(),
          kind: SittingKind.learn,
          learned: {0},
        );
        final went = playOut(async, lesson);
        expect(went.shown, ['d4', 'Bb3']);
        expect(went.asked, [...trunk, 'd4', 'Bb3'], reason: 'still tested');
      });
    });

    test('are shown again when that line was last forgotten', () {
      fakeAsync((async) {
        final lesson = sitting(
          async,
          _pair,
          kind: SittingKind.learn,
          learned: {1},
          lastRating: 'again',
        );
        expect(playOut(async, lesson).shown, ['e4', 'Nf3', 'Bb5']);
      });
    });

    test('are asked again in the next line after a miss', () {
      fakeAsync((async) {
        final lesson = sitting(async, _pair);
        play(async, lesson, 'e2e4');
        miss(async, lesson, 'b1c3'); // wrong: Nf3
        play(async, lesson, 'f1b5');
        play(async, lesson, 'g1f3'); // the replay
        expect(files.reviews[lines.first.key]!.lastRating, 'again');
        expect((lesson.line.key, ask(lesson)), (lines.last.key, 'Nf3'));
        for (final uci in ['g1f3', 'f1c4', 'd2d3']) {
          play(async, lesson, uci);
        }
        // Back round, the first line asks what was missed in it.
        expect((lesson.line.key, ask(lesson)), (lines.first.key, 'Nf3'));
        play(async, lesson, 'g1f3');
        expect(lesson.state, isA<SittingOver>());
        expect(files.reviews[lines.first.key]!.lastRating, 'good');
      });
    });

    test('a clean line the user calls forgotten is asked whole again', () {
      fakeAsync((async) {
        final lesson = sitting(async, _pair, take: 1, rateReviews: true);
        for (final uci in ['e2e4', 'g1f3', 'f1b5']) {
          play(async, lesson, uci);
        }
        lesson.rate(Rating.again);
        async.flushMicrotasks();
        final asked = <String>[];
        while (lesson.state is Drilling) {
          asked.add(ask(lesson));
          play(async, lesson, right(lesson));
        }
        expect(asked, ['e4', 'Nf3', 'Bb5']);
      });
    });

    test('a line with nothing of its own is asked its last move', () {
      fakeAsync((async) {
        final lesson = sitting(async, [
          '1. e4 e5 2. Nf3 Nc6 3. Bb5',
          '1. e4 e5 2. Nf3 Nc6',
        ]);
        expect(playOut(async, lesson).asked, ['e4', 'Nf3', 'Bb5', 'Nf3']);
        expect(lesson.recap.lines, 2);
      });
    });

    test('count by position, so a transposition is known', () {
      fakeAsync((async) {
        final lesson = sitting(async, [
          '1. d4 d5 2. c4 e6 3. Nc3',
          '1. c4 e6 2. d4 d5 3. Nc3 Nf6 4. Nf3',
        ]);
        expect(playOut(async, lesson).asked, [
          'd4', 'c4', 'Nc3', //
          'c4', 'd4', 'Nf3',
        ]);
      });
    });

    test('one picked line on its own is asked and shown whole', () {
      fakeAsync((async) {
        final lesson = sitting(async, _pair, kind: SittingKind.line, take: 1);
        expect(playOut(async, lesson).asked, ['e4', 'Nf3', 'Bb5']);
      });
    });

    test('Restart line asks it as it began', () {
      fakeAsync((async) {
        final lesson = sitting(async, _pair);
        for (final uci in ['e2e4', 'g1f3', 'f1b5', 'f1c4']) {
          play(async, lesson, uci);
        }
        lesson.restart();
        settle(async);
        expect(ask(lesson), 'Bc4');
      });
    });

    test('Restart line shows a move again that was just missed, once', () {
      fakeAsync((async) {
        final lesson = sitting(
          async,
          [..._pair, '1. e4 e5 2. Nf3 Nc6 3. d4'],
          kind: SittingKind.learn,
          learned: {0},
        );
        settle(async);
        for (final uci in ['f1c4', 'd2d3']) {
          lesson.next();
          play(async, lesson, uci);
        }
        expect(lesson.drill.pass, Pass.quiz);
        play(async, lesson, 'e2e4');
        miss(async, lesson, 'b1c3'); // wrong: Nf3, known from the learned line
        lesson.restart();
        settle(async);
        expect((lesson.drill.stage.runtimeType, ask(lesson)), (Showing, 'Nf3'));
        lesson.next();
        play(async, lesson, 'g1f3');
        lesson.skip();
        settle(async);
        expect((lesson.drill.stage.runtimeType, ask(lesson)), (Showing, 'd4'));
      });
    });

    test('Space goes past them at once', () {
      fakeAsync((async) {
        final lesson = sitting(async, _tree);
        while (lesson.line == lines.first) {
          play(async, lesson, right(lesson));
          if (lesson.line != lines.first) break;
        }
        settle(async);
        lesson.restart();
        async.elapse(const Duration(milliseconds: 100));
        expect(lesson.claim.onMove, isNull, reason: 'still going by');
        lesson.proceed();
        expect((lesson.drill.stage.runtimeType, ask(lesson)), (Asking, 'd4'));
      });
    });
  });

  group('a move another line of the repertoire plays', () {
    test('is no mistake: nothing is logged, and it is asked again', () {
      fakeAsync((async) {
        final lesson = sitting(async, _pair, take: 1);
        play(async, lesson, 'e2e4');
        play(async, lesson, 'g1f3');
        final streaks = progress.reviews.length;
        lesson.play('f1c4');
        expect(lesson.claim.lastMove, 'f1c4', reason: 'it is on the board');
        expect(lesson.claim.onMove, isNull);
        settle(async);
        expect((lesson.drill.stage.runtimeType, ask(lesson)), (Asking, 'Bb5'));
        expect(
          lesson.claim.fen,
          lines.first.fenBefore(4),
          reason: 'taken back',
        );
        play(async, lesson, 'f1c4');
        expect(ask(lesson), 'Bb5', reason: 'as often as it is tried');
        play(async, lesson, 'f1b5');

        expect(lesson.state, isA<SittingOver>());
        expect(files.attempts.map((a) => a.played), ['e4', 'Nf3', 'Bb5']);
        expect(progress.mistakes, isEmpty);
        expect(progress.reviews.length, streaks);
        expect(files.reviews[lines.first.key]!.lastRating, 'good');
        expect(files.streaks.values.map((s) => s.streak), [1, 1, 1]);
        expect(lesson.recap.clean, 1);
        expect(lesson.recap.misses, isEmpty);
      });
    });

    test('counts by position, whichever way the other line gets there', () {
      fakeAsync((async) {
        final lesson = sitting(async, [
          '1. d4 d5 2. c4 e6 3. Nc3',
          '1. c4 e6 2. d4 d5 3. Nf3',
        ], take: 1);
        for (final uci in ['d2d4', 'c2c4', 'g1f3']) {
          play(async, lesson, uci);
        }
        expect(ask(lesson), 'Nc3');
        expect(files.attempts.every((a) => a.correct), isTrue);
      });
    });

    test('is no mistake while learning or replaying either', () {
      fakeAsync((async) {
        final lesson = sitting(async, _pair, kind: SittingKind.learn, take: 1);
        for (final uci in ['e2e4', 'g1f3']) {
          lesson.next();
          play(async, lesson, uci);
        }
        lesson.next();
        play(async, lesson, 'f1c4');
        expect((lesson.drill.pass, ask(lesson)), (Pass.walkthrough, 'Bb5'));
        play(async, lesson, 'f1b5');
        for (final uci in ['e2e4', 'g1f3']) {
          play(async, lesson, uci);
        }
        miss(async, lesson, 'd2d4');
        expect(lesson.drill.pass, Pass.replay);
        play(async, lesson, 'f1c4');
        expect((lesson.drill.pass, ask(lesson)), (Pass.replay, 'Bb5'));
        expect(files.attempts.where((a) => !a.correct).map((a) => a.played), [
          'd4',
        ]);
      });
    });

    test('does not excuse a move no line plays, or one of the opponent\'s', () {
      fakeAsync((async) {
        final lesson = sitting(async, _pair, take: 1);
        play(async, lesson, 'd2d4');
        final miss = files.attempts.single;
        expect((miss.correct, miss.phase), (false, AttemptPhase.drilling));
      });
    });

    test('of a model game is not the repertoire\'s', () {
      fakeAsync((async) {
        final lesson = sitting(async, [
          '1. e4 e5',
          '1. d4 d5 1-0 \n\n[Event "x"]\n\n1. e4 c5',
        ], take: 1);
        expect(lines[1].modelGame, isTrue);
        play(async, lesson, 'd2d4');
        expect(files.attempts.single.correct, isFalse);
      });
    });
  });

  test(
    'a line paused from the outline while the sitting runs is passed over',
    () {
      fakeAsync((async) {
        final lesson = sitting(async, _pair);
        unawaited(progress.setExcluded(lines.last, excluded: true));
        async.flushMicrotasks();
        for (final uci in ['e2e4', 'g1f3', 'f1b5']) {
          play(async, lesson, uci);
        }
        expect(lesson.state, isA<SittingOver>());
        expect(files.history, hasLength(1));
      });
    },
  );

  test('quiz markers keep the moves outside them out of the sitting', () {
    fakeAsync((async) {
      final lesson = sitting(async, [
        '1. e4 e5 2. Nf3 {[%tstart]} Nc6 3. Bb5 {[%tend]} a6 4. Ba4',
        '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 {[%tend]} Nf6 5. O-O',
      ]);
      expect(playOut(async, lesson).asked, [
        'Nf3', 'Bb5', // the first line, between its markers
        'e4', 'Ba4', // never asked there, so asked here
      ]);
    });
  });
}
