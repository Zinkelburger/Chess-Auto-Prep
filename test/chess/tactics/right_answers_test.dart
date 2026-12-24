import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/generation/eval.dart' show mateBaseCp;
import 'package:chess_auto_prep/chess/tactics/puzzle.dart';
import 'package:chess_auto_prep/chess/tactics/right_answers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<String> right(List<(String, int)> lines, {bool mate = false}) => [
    for (final line in answersAmong([
      for (final (uci, cp) in lines) (uci: uci, cp: cp),
    ], mate: mate))
      line.uci,
  ];

  test('every move that keeps what the best one keeps is right', () {
    // A real position: the engine's Bf4 at 0.00 is no better an answer than
    // three other bishop moves.
    expect(right([('Bf4', 0), ('Bd3', 7), ('Bc1', 0), ('Qh5', -90)]), [
      'Bf4',
      'Bd3',
      'Bc1',
    ]);
    expect(right([('a', 0), ('b', -27)]), ['a', 'b']);
    expect(right([('a', 0), ('b', -28)]), ['a']);
    // A knight taken and a pawn pushed, both winning, are not one answer.
    expect(right([('Bxe5', 430), ('d3', 260)]), ['Bxe5']);
  });

  test('what a pawn is worth depends on what is left to win', () {
    expect(right([('a', 500), ('b', 450)]), ['a', 'b']);
    expect(right([('a', 40), ('b', -10)]), ['a']);
    expect(right([('a', -20), ('b', -30), ('c', -200)]), ['a', 'b']);
  });

  test('a mate and an easy win are one outcome, unless the mate itself is '
      'what was missed', () {
    const lines = [('Qg7', 9998), ('Rh8', 9993), ('Qxa8', 1500), ('Kf1', 300)];
    expect(right(lines), ['Qg7', 'Rh8', 'Qxa8']);
    expect(right(lines, mate: true), ['Qg7', 'Rh8']);
  });

  test('the mate is what was missed when the win stayed easy', () {
    PuzzleNote note(String before, String after) =>
        PuzzleNote(played: 'Kf1', before: before, after: after);
    expect(missedMate(note('#3', '+9.8')), isTrue);
    expect(missedMate(note('#3', '+0.4')), isFalse);
    expect(missedMate(note('#3', '#6')), isFalse);
    expect(missedMate(note('#9', '+12.0')), isFalse, reason: 'too long');
    expect(missedMate(note('+12.0', '+9.8')), isFalse);
    expect(missedMate(null), isFalse);
  });

  test('how far off the mate was that a move missed', () {
    PuzzleNote note(String before) =>
        PuzzleNote(played: 'Kf1', before: before, after: '+7.5');
    expect(mateMissed(note('#2')), 2);
    expect(mateMissed(note('+8.0')), isNull);
    expect(mateMissed(note('#-2')), isNull);
    expect(mateMissed(null), isNull);
  });

  test('a game decided and staying so asks nothing, but for a short mate', () {
    expect(worthSolving(-1200, -mateBaseCp + 4), isFalse);
    expect(worthSolving(mateBaseCp - 9, 1200), isFalse);
    expect(worthSolving(mateBaseCp - 3, 1200), isTrue);
    expect(worthSolving(mateBaseCp - 9, 300), isTrue);
    expect(worthSolving(-200, -mateBaseCp + 4), isTrue);
    expect(worthSolving(60, -10), isTrue);
  });

  test('the header is read back only where it fits the answer', () {
    const answers = [
      ['Bf4', 'Bd3'],
      ['Qxe5'],
    ];
    expect(writtenAnswers(answers), 'Bf4/Bd3 Qxe5');
    const line = ['Bf4', 'a6', 'Qxe5'];
    expect(readAnswers('Bf4/Bd3 Qxe5', line), answers);
    expect(readAnswers('Bf4/* Qxe5', line)!.first, ['Bf4', moreAnswers]);
    expect(readAnswers(null, line), isNull);
    expect(readAnswers('Bf4/Bd3', line), isNull);
    expect(readAnswers('Bf4/Bd3 Nxe5', line), isNull);
  });

  test('the solver\'s turns are the positions before their moves', () {
    final turns = turnsOf(Fen.initial, const ['e4', 'e5', 'Nf3']);
    expect(turns, hasLength(2));
    expect(turns.first, Fen.initial);
    expect(
      turns.last.position,
      const Fen(
        'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2',
      ).position,
    );
  });
}
