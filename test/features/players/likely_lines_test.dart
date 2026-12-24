// The likely ways into the user's book: how often this person goes each way
// when the user plays the book, how far each is followed, positions matched
// whatever the order of moves, the replies the book has no answer to, and
// what does not count as one: a rare move, an aside, the end of a line.
import 'package:chess_auto_prep/features/players/likely_lines.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/opponent_fixture.dart';

void main() {
  String moves(LikelyLine line) => line.sans.join(' ');
  int percent(LikelyLine line) => (line.chance * 100).round();

  test('the ways they go, the most likely first, each as often as their '
      'replies along it when the user plays the book', () {
    // Against anything but 2...Nc6 they do as they like: it does not count.
    final found = likelyLines(
      alexPlays([
        (6, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6'),
        (2, '1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5'),
        (7, '1. e4 e5 2. Nf3 d6 3. d4 exd4'),
        (5, '1. d4 d5 2. c4 e6'),
      ]),
      blackBook({
        'Open': linesOf([
          '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6',
          '1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. c3 Nf6 5. d3 d6',
        ]),
        'Closed': linesOf(['1. d4 d5 2. c4 e6']),
      }),
    );
    expect(found.games, 20);
    expect(found.gaps, 0);
    expect(
      [for (final line in found.lines) (moves(line), percent(line))],
      [('e4 e5 Nf3 Nc6 Bb5', 56), ('d4 d5 c4', 25), ('e4 e5 Nf3 Nc6 Bc4', 19)],
    );
    final spanish = found.lines.first;
    expect(spanish.record, (games: 6, wins: 6, draws: 0, losses: 0));
    expect(spanish.answered, isTrue);
    expect(spanish.place?.chapter.name, 'Open');
    expect(spanish.place?.sans, ['e4', 'e5', 'Nf3', 'Nc6', 'Bb5']);
    expect(spanish.bookPly, 8);
    expect(spanish.last?.uci, 'f1b5');
  });

  test('a common reply with no answer in the book is a gap at the position '
      'before it; a rare one is neither', () {
    final found = likelyLines(
      alexPlays([
        (20, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6'),
        (4, '1. e4 e5 2. Nf3 Nc6 3. d4 exd4'),
        (1, '1. e4 e5 2. Nf3 Nc6 3. h4 d5'),
      ]),
      blackBook({
        'Open': linesOf(['1. e4 e5 2. Nf3 Nc6 3. Bb5 a6']),
      }),
    );
    expect(
      [for (final line in found.lines) moves(line)],
      ['e4 e5 Nf3 Nc6 Bb5', 'e4 e5 Nf3 Nc6 d4'],
    );
    final scotch = found.lines.last;
    expect(found.gaps, 1);
    expect(scotch.answered, isFalse);
    expect(scotch.gaps.single.san, 'd4');
    expect(scotch.gaps.single.games, 4);
    expect(scotch.gaps.single.place?.sans, ['e4', 'e5', 'Nf3', 'Nc6']);
    expect(scotch.place?.chapter.name, 'Open');
  });

  test('a gap further on is said of the way it is on', () {
    // After 3.Bb5 a6 they mostly play moves of their own, so the line stops
    // at 3.Bb5, and what it has no answer to is behind it.
    final found = likelyLines(
      alexPlays([
        (4, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6'),
        for (final odd in ['Bxc6', 'Bc4', 'Bf1', 'Bd3', 'Be2', 'Bxa6'])
          (1, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. $odd'),
      ]),
      blackBook({
        'Open': linesOf(['1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. O-O Nf6']),
      }),
    );
    final line = found.lines.single;
    expect(moves(line), 'e4 e5 Nf3 Nc6 Bb5');
    expect(line.answered, isTrue);
    expect(line.gaps.single.san, 'Ba4');
    expect(found.gaps, 1);
  });

  test('where a line of the book ends, nothing is missing', () {
    final found = likelyLines(
      alexPlays([(10, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6')]),
      blackBook({
        'Open': linesOf(['1. e4 e5 2. Nf3 Nc6 3. Bb5 a6']),
      }),
    );
    expect(moves(found.lines.single), 'e4 e5 Nf3 Nc6 Bb5');
    expect(found.gaps, 0);
  });

  test('where a course has nobody move, it only talks', () {
    final found = likelyLines(
      alexPlays([(10, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6')]),
      blackBook({
        'Open': linesOf(['1. e4 e5 2. Nf3 Nc6 3. -- a6']),
      }),
    );
    expect(moves(found.lines.single), 'e4 e5 Nf3');
    expect(found.gaps, 0);
  });

  test('positions are matched whatever the order of moves', () {
    final found = likelyLines(
      alexPlays([(10, '1. Nf3 Nf6 2. c4 g6 3. d4 Bg7')]),
      blackBook({
        'Indian': linesOf([
          '1. d4 Nf6 2. c4 g6 3. Nf3 Bg7 4. g3 O-O',
          '1. Nf3 Nf6 2. c4 g6',
        ]),
      }),
    );
    final line = found.lines.single;
    expect(moves(line), 'Nf3 Nf6 c4 g6 d4');
    expect(line.answered, isTrue);
    expect(line.place?.sans, ['d4', 'Nf6', 'c4', 'g6', 'Nf3']);
    expect(found.gaps, 0);
  });

  test('what a repertoire only mentions beside its main move is not followed: '
      'its replies are no gaps', () {
    final main = [
      for (final tail in ['a3', 'h3', 'd3', 'c3', 'b3', 'g3'])
        '1. e4 e5 2. Nf3 Nc6 3. $tail a5',
    ];
    final games = alexPlays([
      (6, '1. e4 e5 2. Nf3 Nc6 3. h3 h6'),
      (6, '1. e4 e5 2. Nf3 Nf6 3. Nxe5 d6'),
    ]);
    expect(
      likelyLines(
        games,
        blackBook({
          'Open': linesOf([...main, '1. e4 e5 2. Nf3 Nf6 3. d4 exd4']),
        }),
      ).gaps,
      0,
    );
    // Another repertoire of the book is one the user plays, however short.
    expect(
      likelyLines(games, [
        ...blackBook({'Open': linesOf(main)}),
        ...blackBook({
          'Petroff': linesOf(['1. e4 e5 2. Nf3 Nf6 3. d4 exd4']),
        }, repertoire: 'Petroff'),
      ]).gaps,
      1,
    );
  });

  test('a chapter that starts from a position set up is come to as their '
      'games come to it', () {
    final found = likelyLines(
      alexPlays([
        (6, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
        (2, '1. d4 Nf6 2. Bf4 g6'),
        (2, '1. e4 e5'),
      ]),
      blackBook({
        'Indian': linesOf(
          ['3. Nc3 Bg7 4. e4 d6', '3. Nf3 Bg7'],
          tags:
              '[SetUp "1"]\n[FEN "rnbqkb1r/pppppp1p/5np1/8/2PP4/8/PP2PPPP/RNBQKBNR w KQkq - 0 3"]\n',
        ),
      }),
    );
    final line = found.lines.single;
    expect(moves(line), 'd4 Nf6 c4 g6 Nc3');
    expect(percent(line), 60);
    expect(line.place?.sans, ['Nc3']);
    expect(found.gaps, 0, reason: 'the book is not about 1.e4 or 2.Bf4');
  });

  test('a first move on the way to a chapter that starts later is no gap, '
      'whatever another chapter plays', () {
    final found = likelyLines(
      alexPlays([
        (6, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
        (5, '1. e4 e5'),
        (4, '1. c4 e5'),
      ]),
      [
        ...blackBook({
          'Indian': linesOf(
            ['3. Nc3 Bg7'],
            tags:
                '[SetUp "1"]\n[FEN "rnbqkb1r/pppppp1p/5np1/8/2PP4/8/PP2PPPP/RNBQKBNR w KQkq - 0 3"]\n',
          ),
        }),
        ...blackBook({
          'Open': linesOf(['1. e4 e5']),
        }),
      ],
    );
    expect(
      [for (final line in found.lines) (moves(line), line.gaps.length)],
      [('d4 Nf6 c4 g6 Nc3', 0), ('e4', 0), ('c4', 1)],
    );
    expect(found.onTheWay, isNotEmpty);
  });

  test('of a person with a few games, every one counts', () {
    final book = blackBook({
      'Open': linesOf(['1. e4 e5 2. Nf3 Nc6']),
    });
    final few = likelyLines(
      alexPlays([(3, '1. e4 e5 2. Nf3 Nc6'), (1, '1. d4 d5')]),
      book,
    );
    expect([for (final line in few.lines) moves(line)], ['e4 e5 Nf3', 'd4']);
    expect(few.gaps, 1);
    // A gap at the first move is in no chapter in particular.
    expect(few.lines.last.gaps.single.place, isNull);
    final many = likelyLines(
      alexPlays([(12, '1. e4 e5 2. Nf3 Nc6'), (1, '1. d4 d5')]),
      book,
    );
    expect([for (final line in many.lines) moves(line)], ['e4 e5 Nf3']);
  });

  test('moves back and forth end the walk', () {
    final found = likelyLines(
      alexPlays([(10, '1. Nf3 Nf6 2. Ng1 Ng8 3. Nf3 Nf6')]),
      blackBook({
        'Shuffle': linesOf(['1. Nf3 Nf6 2. Ng1 Ng8 3. Nf3 Nf6']),
      }),
    );
    expect(found.lines, isNotEmpty);
    expect(found.lines.first.chance, 1);
  });

  test('no more than an evening of ways', () {
    const firsts = [
      'a3', 'a4', 'b3', 'b4', 'c3', 'c4', 'd3', 'd4', 'e3', 'e4', //
    ];
    final found = likelyLines(
      alexPlays([for (final san in firsts) (3, '1. $san Nf6')]),
      blackBook({
        'All': linesOf([for (final san in firsts) '1. $san Nf6']),
      }),
    );
    expect(found.lines, hasLength(likelyLinesListed));
  });

  test('nobody\'s games, or no book, go nowhere', () {
    final book = blackBook({
      'Open': linesOf(['1. e4 e5']),
    });
    expect(likelyLines(const NoGames(), book).lines, isEmpty);
    final games = alexPlays([(3, '1. e4 e5')]);
    final found = likelyLines(games, const []);
    expect((found.games, found.lines.length), (3, 0));
  });
}
