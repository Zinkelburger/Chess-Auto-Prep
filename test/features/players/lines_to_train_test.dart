// The lines trained for an opponent: those of the book through the ways
// they are likely to go, whatever the order of moves; shared out by how
// likely each way and reply is when there are more than a sitting holds.
import 'package:chess_auto_prep/features/players/likely_lines.dart';
import 'package:chess_auto_prep/features/players/lines_to_train.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

import '../../support/opponent_fixture.dart';

void main() {
  /// The moves of the lines picked for a person who [played] those games.
  List<String> picked(
    List<(int, String)> played,
    Map<String, String> chapters, {
    int most = linesTrained,
  }) {
    final games = alexPlays(played);
    final likely = likelyLines(games, bookOf(chapters));
    return [
      for (final line in linesToTrain(
        likely,
        games,
        trainedLines(chapters),
        side: Side.black,
        most: most,
      ))
        [for (final move in line.moves) move.san].join(' '),
    ];
  }

  test('the lines through what they play, and none of the others', () {
    expect(
      picked(
        [(10, '1. Nf3 Nf6 2. d4 d5 3. c4 e6')],
        {
          'Queen': linesOf([
            '1. d4 d5 2. c4 Nf6 3. Nf3 e6 4. Nc3 Be7',
            '1. Nf3 Nf6 2. d4 d5',
            '1. d4 d5 2. c4 Nf6 3. Nc3 c5',
          ]),
          'King': linesOf(['1. e4 e5']),
        },
      ),
      ['d4 d5 c4 Nf6 Nf3 e6 Nc3 Be7'],
    );
  });

  test('with room for fewer, every way gets one and the likely ones more, '
      'the replies they play first', () {
    const replies = ['a3', 'b3', 'c3', 'd3', 'g3', 'h3'];
    final lines = picked(
      [
        (3, '1. e4 e5 2. d3 Nf6'),
        for (final san in ['a3', 'b3', 'c3', 'g3', 'h3', 'a4', 'b4', 'h4'])
          (1, '1. e4 e5 2. $san Nf6'),
        (4, '1. d4 d5'),
      ],
      {
        'King': linesOf([for (final san in replies) '1. e4 e5 2. $san Nf6']),
        'Queen': linesOf([for (final san in replies) '1. d4 d5 2. $san Nf6']),
      },
      most: 4,
    );
    expect(lines, hasLength(4));
    expect(lines.first, 'e4 e5 a3 Nf6', reason: 'in the order of the book');
    expect(lines, contains('e4 e5 d3 Nf6'));
    expect(lines.where((line) => line.startsWith('d4')), hasLength(1));
  });

  test('a line that ends on a move of theirs is trained, gap as it is', () {
    const line = '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4';
    expect(
      picked(
        [(20, '$line Nf6 5. O-O')],
        {
          'Open': linesOf([line, '1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5']),
        },
      ),
      ['e4 e5 Nf3 Nc6 Bb5 a6 Ba4'],
    );
  });

  test('before a gap one line that goes there is trained, unless another '
      'picked goes there', () {
    const played = [
      (10, '1. e4 e5 2. Nf3 Nc6 3. d4 exd4'),
      (10, '1. e4 e5 2. Nf3 Nc6 3. c3 Nf6'),
    ];
    const book = [
      '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6',
      '1. e4 e5 2. Nf3 Nc6 3. Bc4',
    ];
    expect(
      picked(played, {
        'Open': linesOf([...book, '1. d4 d5']),
      }),
      hasLength(1),
    );
    expect(
      picked(played, {
        'Open': linesOf([...book, '1. e4 e5 2. Nf3 Nc6 3. d4 exd4']),
      }),
      ['e4 e5 Nf3 Nc6 d4 exd4'],
    );
  });

  test('a choice of ours they hardly met is not trained for them', () {
    expect(
      picked(
        [
          (12, '1. e4 e5 2. Nf3 Nc6'),
          (1, '1. e4 g6 2. d4 Bg7'),
          (50, '1. e4 c5'),
        ],
        {
          'Open': linesOf(['1. e4 e5 2. Nf3 Nc6 3. Bb5 a6']),
          'Modern': linesOf(['1. e4 g6 2. d4 Bg7']),
        },
      ),
      ['e4 e5 Nf3 Nc6 Bb5 a6'],
    );
  });

  test('a way the book has no answer to has nothing to train', () {
    expect(
      picked(
        [(10, '1. c4 e5')],
        {
          'King': linesOf(['1. e4 e5']),
        },
      ),
      isEmpty,
    );
  });
}
