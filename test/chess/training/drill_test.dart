import 'package:chess_auto_prep/chess/pgn/chapter.dart';
import 'package:chess_auto_prep/chess/training/drill.dart';
import 'package:chess_auto_prep/chess/training/records.dart';
import 'package:chess_auto_prep/chess/training/training_line.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1. e4 e5 2. Nf3 Nc6 3. Bb5, trained as White.
const _white = '''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *
''';

/// The same moves, trained as Black.
const _black = '''
// Color: Black

[Event "Ruy"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 *
''';

TrainingLine _line(String text) => trainingLines(
  parseChapter(name: 'Main', text: text),
  source: '/r/Main.pgn',
).single;

/// Plays [uci] and returns the drill after it, failing when it was not
/// taken as an answer.
Drill _play(Drill drill, String uci) {
  final answered = drill.answer(uci);
  expect(answered, isNotNull, reason: '$uci was not asked for');
  return answered!.$1;
}

/// Ticks through timed stages until the drill waits on the user.
Drill _settle(Drill drill) {
  var d = drill;
  while (d.timed) {
    d = d.tick();
  }
  return d;
}

/// Answers [wrong], then plays the [right] move once it is shown.
Drill _miss(Drill drill, String wrong, String right) {
  final shown = _settle(_play(drill, wrong));
  expect(shown.stage, isA<Correcting>());
  return _settle(_play(shown, right));
}

void main() {
  test(
    'optional replay keeps a mistake in the result without another pass',
    () {
      var d = Drill.start(_line(_white), learn: false, replayMistakes: false);
      d = _miss(d, 'd2d4', 'e2e4');
      d = _settle(_play(d, 'g1f3'));
      d = _settle(_play(d, 'f1b5'));
      expect(d.stage, isA<Finished>());
      expect((d.stage as Finished).clean, isFalse);
      expect(d.missed, [0]);
    },
  );

  test('asks for each of the user\'s moves and plays the replies', () {
    var d = Drill.start(_line(_white), learn: false);
    expect((d.pass, d.stage.runtimeType, d.shown), (Pass.quiz, Asking, 0));
    d = _settle(_play(d, 'e2e4'));
    expect((d.stage.runtimeType, d.shown, d.move.san), (Asking, 2, 'Nf3'));
    d = _settle(_play(d, 'g1f3'));
    d = _settle(_play(d, 'f1b5'));
    expect(d.stage, isA<Finished>());
    expect((d.stage as Finished).clean, isTrue);
  });

  test('for Black, starts with the opponent\'s move on the board', () {
    final d = Drill.start(_line(_black), learn: false);
    expect((d.stage.runtimeType, d.shown, d.lastMove), (Asking, 1, 'e2e4'));
    expect(d.move.san, 'e5');
  });

  test('a wrong move is taken back, and the right one waited for', () {
    var d = Drill.start(_line(_white), learn: false);
    final (missed, answer!) = d.answer('d2d4')!;
    expect(answer.correct, isFalse);
    expect((answer.played, answer.expected, answer.ply), ('d4', 'e4', 0));
    expect(answer.phase, AttemptPhase.drilling);
    expect((missed.stage as Missed).tried.san, 'd4');
    expect(missed.lastMove, 'd2d4');
    final shown = missed.tick();
    expect((shown.stage as Correcting).tried!.san, 'd4');
    expect((shown.fen, shown.move.san, shown.timed), (d.fen, 'e4', false));
    expect(shown.answer('c2c4'), isNull, reason: 'not the move shown');
    final (right, again) = shown.answer('e2e4')!;
    expect(again, isNull, reason: 'a move just shown was not remembered');
    expect((right.stage.runtimeType, right.lastMove), (Corrected, 'e2e4'));
    d = _settle(right);
    expect((d.stage.runtimeType, d.move.san), (Asking, 'Nf3'));
    expect(d.missed, [0]);
  });

  test('a correction the user goes on from plays itself', () {
    final d = Drill.start(_line(_white), learn: false);
    final shown = _settle(_play(d, 'd2d4'));
    final on = shown.next();
    expect((on.stage.runtimeType, on.shown), (Corrected, 1));
  });

  test('the last move missed settles the grade before it is put right', () {
    var d = Drill.start(_line(_white), learn: false, replayMistakes: false);
    d = _settle(_play(d, 'e2e4'));
    d = _settle(_play(d, 'g1f3'));
    expect(d.settled, isNull);
    d = _play(d, 'f1c4');
    expect(d.settled, isFalse);
    expect(_settle(d).stage, isA<Correcting>());
    expect(_settle(d).settled, isFalse);
  });

  test('whatever shows by itself is over when the user goes on', () {
    final d = Drill.start(_line(_white), learn: false);
    expect(_play(d, 'e2e4').next().stage, isA<Asking>());
    expect(_play(d, 'd2d4').next().stage, isA<Correcting>());
    expect(d.next(), same(d), reason: 'a question is not passed over');
  });

  group('a hint', () {
    test('shows the piece, then the move, and counts as a miss', () {
      final d = Drill.start(_line(_white), learn: false);
      final piece = d.hint()!;
      expect((piece.stage as Asking).hinted, isTrue);
      expect(piece.missed, [0]);
      expect(piece.fen, d.fen);
      final (played, record) = piece.answer('e2e4')!;
      expect(record, isNull, reason: 'found with help');
      expect(played.stage, isA<Corrected>());
      expect(played.missed, [0]);
      final move = piece.hint()!;
      expect((move.stage as Correcting).tried, isNull);
      expect(move.hint(), isNull);
      expect(move.missed, [0]);
    });

    test('outlives a move of another line', () {
      final d = Drill.start(_line(_white), learn: false).hint()!;
      final tried = d.playedElsewhere('d2d4', (from, to) => true)!;
      expect((tried.tick().stage as Asking).hinted, isTrue);
    });

    test('costs nothing while a line is learned', () {
      final d = Drill.start(_line(_white), learn: true).next().hint()!;
      expect(d.missed, isEmpty);
      final (_, record) = d.answer('e2e4')!;
      expect(record!.phase, AttemptPhase.learning);
    });
  });

  test('the missed moves are replayed on their own, then it finishes', () {
    var d = Drill.start(_line(_white), learn: false);
    d = _settle(_play(d, 'e2e4'));
    d = _miss(d, 'b1c3', 'g1f3');
    d = _settle(_play(d, 'f1b5'));
    expect((d.pass, d.stage.runtimeType, d.shown), (Pass.replay, Asking, 2));
    expect(d.replaying, [2]);
    final (replayed, answer!) = d.answer('g1f3')!;
    expect(answer.phase, AttemptPhase.replaying);
    d = _settle(replayed);
    expect(d.stage, isA<Finished>());
    expect((d.stage as Finished).clean, isFalse);
  });

  test('every missed move is replayed, one after another', () {
    var d = Drill.start(_line(_white), learn: false);
    d = _miss(d, 'd2d4', 'e2e4');
    d = _miss(d, 'b1c3', 'g1f3');
    d = _settle(_play(d, 'f1b5'));
    expect(d.replaying, [0, 2]);
    d = _settle(_play(d, 'e2e4'));
    expect((d.stage.runtimeType, d.move.san), (Asking, 'Nf3'));
    d = _settle(_play(d, 'g1f3'));
    expect(d.stage, isA<Finished>());
  });

  test('a move reaching the same position counts, however it is spelled', () {
    // Two knights can reach f3 only one way here, but the answer is
    // compared by position, not by text.
    final d = Drill.start(_line(_white), learn: false);
    expect(d.answer('e2e4')!.$2!.correct, isTrue);
  });

  test('an illegal move or one while nothing is asked is no answer', () {
    final d = Drill.start(_line(_white), learn: false);
    expect(d.answer('e2e5'), isNull);
    expect(_play(d, 'e2e4').answer('g1f3'), isNull);
  });

  test('shows each move, then asks for it, then quizzes the line', () {
    var d = Drill.start(_line(_white), learn: true);
    expect(
      (d.pass, d.stage.runtimeType, d.shown, d.lastMove),
      (Pass.walkthrough, Showing, 1, 'e2e4'),
    );
    d = d.next();
    expect((d.stage.runtimeType, d.shown), (Asking, 0));
    final (played, answer!) = d.answer('e2e4')!;
    expect(answer.phase, AttemptPhase.learning);
    d = _settle(played);
    expect((d.stage.runtimeType, d.move.san), (Showing, 'Nf3'));
    d = _settle(_play(d.next(), 'g1f3'));
    d = _settle(_play(d.next(), 'f1b5'));
    expect((d.pass, d.stage.runtimeType, d.shown), (Pass.quiz, Asking, 0));
  });

  test('lets the opponent\'s move be seen before the next one to learn', () {
    var d = Drill.start(_line(_black), learn: true);
    expect((d.stage.runtimeType, d.shown), (Answered, 1));
    d = d.tick();
    expect((d.stage.runtimeType, d.shown, d.move.san), (Showing, 2, 'e5'));
  });

  test('a wrong answer while learning does not count, and the right one '
      'played after it is the move learned', () {
    var d = Drill.start(_line(_white), learn: true).next();
    d = _settle(_play(d, 'd2d4'));
    expect(d.stage, isA<Correcting>());
    expect(d.missed, isEmpty);
    final (played, answer!) = d.answer('e2e4')!;
    expect((answer.correct, answer.phase), (true, AttemptPhase.learning));
    d = _settle(played);
    expect((d.stage.runtimeType, d.move.san), (Showing, 'Nf3'));
  });

  test('quiz markers play the moves before the start and stop after the '
      'end', () {
    final line = _line('''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 { [%tstart] } Nc6 3. Bb5 { [%tend] } a6 4. Ba4 *
''');
    var d = Drill.start(line, learn: false);
    expect((d.stage.runtimeType, d.shown, d.move.san), (Asking, 2, 'Nf3'));
    d = _settle(_play(d, 'g1f3'));
    expect((d.shown, d.move.san), (4, 'Bb5'));
    d = _settle(_play(d, 'f1b5'));
    expect(d.stage, isA<Finished>());
    expect(d.shown, 5, reason: 'the board stops on the end marker');
  });

  group('a plan', () {
    const six = '''
// Color: White

[Event "Ruy"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 *
''';

    /// Every position [drill] puts on the board until it waits on the user.
    List<int> seen(Drill drill) {
      final plies = [drill.shown];
      var d = drill;
      while (d.timed) {
        d = d.tick();
        plies.add(d.shown);
      }
      return plies;
    }

    test('plays the moves it leaves out one at a time, then asks', () {
      final d = Drill.start(
        _line(six),
        learn: false,
        plan: const DrillPlan(ask: {4}),
      );
      expect((d.stage.runtimeType, d.lastMove), (Passing, 'e2e4'));
      expect(d.answer('g1f3'), isNull, reason: 'nothing is asked yet');
      expect(seen(d), [1, 2, 3, 4]);
      expect(
        (_settle(d).stage.runtimeType, _settle(d).move.san),
        (Asking, 'Bb5'),
      );
      expect((d.next().stage.runtimeType, d.next().shown), (Asking, 4));
      expect(d.asked, {4});
    });

    test('that teaches one move shows it alone, then quizzes', () {
      var d = Drill.start(
        _line(six),
        learn: true,
        plan: const DrillPlan(teach: {2}, ask: {2, 4}),
      );
      d = _settle(d);
      expect((d.stage.runtimeType, d.move.san), (Showing, 'Nf3'));
      d = _settle(_play(d.next(), 'g1f3'));
      expect(
        (d.pass, d.stage.runtimeType, d.move.san),
        (Pass.quiz, Asking, 'Nf3'),
      );
    });

    test('with nothing to teach goes straight to the quiz', () {
      final d = Drill.start(
        _line(six),
        learn: true,
        plan: const DrillPlan(teach: {}, ask: {4}),
      );
      expect(d.pass, Pass.quiz);
    });
  });

  test('another line\'s move is on the board, taken back, and asked again', () {
    final d = Drill.start(_line(_white), learn: false);
    expect(d.playedElsewhere('d2d4', (from, to) => false), isNull);
    expect(d.playedElsewhere('e2e4', (from, to) => true), isNull);
    expect(d.playedElsewhere('e2e5', (from, to) => true), isNull);
    final tried = d.playedElsewhere('d2d4', (from, to) => true)!;
    expect(
      (tried.stage.runtimeType, tried.lastMove, tried.timed),
      (Elsewhere, 'd2d4', true),
    );
    expect(tried.answer('e2e4'), isNull, reason: 'not while it is shown');
    final asked = tried.tick();
    expect((asked.stage as Asking).elsewhere!.san, 'd4');
    expect((asked.fen, asked.shown), (d.fen, 0));
    expect(asked.missed, isEmpty);
    expect((_play(asked, 'e2e4').tick().stage as Asking).elsewhere, isNull);
  });
}
