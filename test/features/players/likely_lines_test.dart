// The likely ways into the user's book: how often this person goes each way
// when the user plays the book, how far each is followed, positions matched
// whatever the order of moves, the replies the book has no answer to, and
// what does not count as one: a rare move, an aside, the end of a line.
import 'package:chess_auto_prep/features/players/likely_lines.dart';
import 'package:chess_auto_prep/features/players/their_games.dart';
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
      bookOf({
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
    expect(spanish.last.uci, 'f1b5');
  });

  test('a common reply with no answer in the book is a gap at the position '
      'before it; a rare one is neither', () {
    final found = likelyLines(
      alexPlays([
        (20, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6'),
        (4, '1. e4 e5 2. Nf3 Nc6 3. d4 exd4'),
        (1, '1. e4 e5 2. Nf3 Nc6 3. h4 d5'),
      ]),
      bookOf({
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
      bookOf({
        'Open': linesOf(['1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. O-O Nf6']),
      }),
    );
    final line = found.lines.single;
    expect(moves(line), 'e4 e5 Nf3 Nc6 Bb5');
    expect(line.answered, isTrue);
    expect(line.gaps.single.san, 'Ba4');
    expect(found.gaps, 1);
  });

  test('where the games end with the line of the book, nothing is '
      'missing', () {
    final found = likelyLines(
      alexPlays([(10, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6')]),
      bookOf({
        'Open': linesOf(['1. e4 e5 2. Nf3 Nc6 3. Bb5 a6']),
      }),
    );
    expect(moves(found.lines.single), 'e4 e5 Nf3 Nc6 Bb5');
    expect(found.gaps, 0);
  });

  test('where a course has nobody move, it only talks: the line ends '
      'there', () {
    final found = likelyLines(
      alexPlays([(10, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6')]),
      bookOf({
        'Open': linesOf(['1. e4 e5 2. Nf3 Nc6 3. -- a6']),
      }),
    );
    final line = found.lines.single;
    expect((moves(line), line.bookPly), ('e4 e5 Nf3', 4));
    expect(line.gaps.single.san, 'Bb5');
  });

  test('positions are matched whatever the order of moves', () {
    final found = likelyLines(
      alexPlays([(10, '1. Nf3 Nf6 2. c4 g6 3. d4 Bg7')]),
      bookOf({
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
        bookOf({
          'Open': linesOf([...main, '1. e4 e5 2. Nf3 Nf6 3. d4 exd4']),
        }),
      ).gaps,
      0,
    );
    // Another repertoire of the book is one the user plays, however short.
    expect(
      likelyLines(games, [
        ...bookOf({'Open': linesOf(main)}),
        ...bookOf({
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
      bookOf({
        'Indian': linesOf(
          ['3. Nc3 Bg7 4. e4 d6', '3. Nf3 Bg7'],
          tags:
              '[SetUp "1"]\n[FEN "rnbqkb1r/pppppp1p/5np1/8/2PP4/8/PP2PPPP/RNBQKBNR w KQkq - 0 3"]\n',
        ),
      }),
    );
    expect(
      [
        for (final line in found.lines)
          (moves(line), percent(line), line.gaps.length),
      ],
      [('d4 Nf6 c4 g6 Nc3', 60, 0), ('d4 Nf6 Bf4', 20, 1), ('e4', 20, 1)],
    );
    expect(found.lines.first.place?.sans, ['Nc3']);
    expect(found.lines.last.place, isNull);
  });

  test('a first move on the way to a chapter that starts later is no gap; one '
      'that never goes there is', () {
    final found = likelyLines(
      alexPlays([
        (6, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
        (5, '1. e4 e5'),
        (4, '1. c4 e5'),
      ]),
      [
        ...bookOf({
          'Indian': linesOf(
            ['3. Nc3 Bg7'],
            tags:
                '[SetUp "1"]\n[FEN "rnbqkb1r/pppppp1p/5np1/8/2PP4/8/PP2PPPP/RNBQKBNR w KQkq - 0 3"]\n',
          ),
        }),
        ...bookOf({
          'Open': linesOf(['1. e4 e5']),
        }),
      ],
    );
    expect(
      [for (final line in found.lines) (moves(line), line.gaps.length)],
      [('d4 Nf6 c4 g6 Nc3', 0), ('e4', 0), ('c4', 1)],
    );
  });

  group('a chapter that starts later', () {
    /// Starts after 1.d4 Nf6 2.c4 g6.
    Map<String, String> indian(List<String> lines) => {
      'Indian': linesOf(
        lines,
        tags:
            '[SetUp "1"]\n[FEN "rnbqkb1r/pppppp1p/5np1/8/2PP4/8/PP2PPPP/RNBQKBNR w KQkq - 0 3"]\n',
      ),
    };

    test('does not hide the common replies that never come to it', () {
      final found = likelyLines(
        alexPlays([
          (60, '1. d4 Nf6 2. Bf4 g6 3. e3 Bg7'),
          (30, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
          // One stray game of the sixty comes back.
          (1, '1. d4 Nf6 2. Bf4 g6 3. Bc1 Bg7 4. c4 Bf8'),
          (9, '1. e4 e5'),
        ]),
        bookOf(indian(['3. Nc3 Bg7 4. e4 d6'])),
      );
      expect(
        [
          for (final line in found.lines)
            (moves(line), percent(line), line.gaps.length),
        ],
        [('d4 Nf6 Bf4', 61, 1), ('d4 Nf6 c4 g6 Nc3', 30, 0), ('e4', 9, 1)],
      );
      expect(found.gaps, 2);
    });

    test('is not come to on the word of a single game', () {
      final found = likelyLines(
        alexPlays([
          (20, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
          (30, '1. e4 e5'),
          (49, '1. c4 e5 2. Nc3 Nf6'),
          (1, '1. c4 Nf6 2. d4 g6 3. Nc3 Bg7'),
        ]),
        bookOf(indian(['3. Nc3 Bg7 4. e4 d6'])),
      );
      expect(
        [
          for (final line in found.lines)
            (moves(line), percent(line), line.answered),
        ],
        [('c4', 50, false), ('e4', 30, false), ('d4 Nf6 c4 g6 Nc3', 20, true)],
      );
    });

    test('is come to by the moves most of the games had there, not by the ones '
        'two games all came by', () {
      final found = likelyLines(
        alexPlays([
          (10, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
          (10, '1. d4 Nf6 2. Bf4 g6 3. e3 Bg7'),
          (2, '1. d4 g6 2. c4 Nf6 3. Nc3 Bg7'),
        ]),
        bookOf(indian(['3. Nc3 Bg7 4. e4 d6'])),
      );
      expect([
        for (final line in found.lines)
          (line.sans.last, percent(line), line.answered),
      ], unorderedEquals([('Nc3', 50, true), ('Bf4', 50, false)]));
    });

    test('says what they play instead where no two games come to it', () {
      final book = bookOf(indian(['3. Nc3 Bg7 4. e4 d6']));
      for (final once in [0, 1]) {
        final found = likelyLines(
          alexPlays([
            (60, '1. e4 e5'),
            (39, '1. c4 e5'),
            if (once > 0) (once, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
          ]),
          book,
        );
        expect(
          [for (final line in found.lines) (moves(line), line.answered)],
          [('e4', false), ('c4', false)],
        );
        expect(found.gaps, 2);
      }
      // Of a few games every one counts.
      expect(
        moves(
          likelyLines(
            alexPlays([(1, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7')]),
            book,
          ).lines.single,
        ),
        'd4 Nf6 c4 g6 Nc3',
      );
    });

    test('is come to though a game set up further on came to it too', () {
      const later =
          '[Event "Club"]\n[White "Alex"]\n[Black "Zoe"]\n'
          '[Date "2027.01.01"]\n[Result "1-0"]\n[SetUp "1"]\n'
          '[FEN "rnbqkb1r/pppppppp/5n2/8/2PP4/8/PP2PPPP/RNBQKBNR b KQkq - 0 2"]\n\n'
          '2... g6 3. Nc3 Bg7 1-0';
      final found = likelyLines(
        alexPlays([(12, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7')], also: [later]),
        bookOf(indian(['3. Nc3 Bg7 4. e4 d6'])),
      );
      expect(moves(found.lines.single), 'd4 Nf6 c4 g6 Nc3');
      expect(found.lines.single.record.games, 13);
    });
  });

  group('a reply the book does not write', () {
    test('is answered where a move of ours comes back into it', () {
      final found = likelyLines(
        alexPlays([(10, '1. d4 d5 2. Nf3 Nf6 3. c4 e6 4. Nc3 Be7')]),
        bookOf({
          'Queen': linesOf([
            '1. d4 d5 2. c4 e6 3. Nf3 Nf6 4. Nc3 Be7 5. Bg5 h6',
            '1. d4 d5 2. Nf3 Nf6 3. g3 e6',
          ]),
        }),
      );
      expect(found.gaps, 0);
      expect(found.lines.single.answered, isTrue);
      expect(percent(found.lines.single), 100);
    });

    test('is a gap where the line has ended, as anywhere', () {
      final found = likelyLines(
        alexPlays([(10, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6')]),
        bookOf({
          'Open': linesOf(['1. e4 e5 2. Nf3 Nc6 3. Bb5 a6']),
        }),
      );
      expect(moves(found.lines.single), 'e4 e5 Nf3 Nc6 Bb5');
      expect(found.lines.single.gaps.single.san, 'Ba4');
    });

    test('is one too where the line ends on it', () {
      final found = likelyLines(
        alexPlays([(10, '1. e4 e5 2. Nf3 Nc6')]),
        bookOf({
          'Open': linesOf(['1. e4 e5 2. Nf3']),
        }),
      );
      expect(found.lines.single.gaps.single.san, 'Nf3');
    });
  });

  test('a way is written in the order most of the games had, and its game is '
      'one of those', () {
    final games = alexPlays([
      (8, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
      (3, '1. c4 Nf6 2. d4 g6 3. Nc3 Bg7'),
      (9, '1. c4 e5 2. g3 Nf6'),
    ]);
    final line = likelyLines(
      games,
      bookOf({
        'Indian': linesOf([
          '1. c4 Nf6 2. d4 g6 3. Nc3 Bg7 4. e4 d6',
          '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7',
        ]),
      }),
    ).lines.firstWhere((line) => line.sans.last == 'Nc3');
    expect(line.record.games, 11);
    expect(moves(line), 'd4 Nf6 c4 g6 Nc3');
  });

  test('every way to a position counts towards how likely it is', () {
    // 1.c4 is one way of its own that stays unsplit: most of what they play
    // after it is a move of its own. Two of its games come to 1.d4's line.
    final found = likelyLines(
      alexPlays([
        (10, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
        (5, '1. c4 Nf6 2. Nc3 g6 3. d4 Bg7'),
        for (final san in [
          'a3',
          'b3',
          'd3',
          'e3',
          'f3',
          'g3',
          'h3',
          'a4',
          'b4',
          'h4',
        ])
          (1, '1. c4 Nf6 2. $san g6'),
      ]),
      bookOf({
        'Indian': linesOf([
          '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7',
          '1. c4 Nf6 2. Nc3 g6 3. d4 Bg7',
        ]),
      }),
    );
    // 10 of 25, and a third of the other 15.
    expect(
      [
        for (final line in found.lines)
          if (line.sans.length > 1) percent(line),
      ],
      [60],
    );
  });

  test('how they go on after a move of ours is not known from one '
      'game', () {
    final found = likelyLines(
      alexPlays([
        (20, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7'),
        (30, '1. e4 e5'),
        (49, '1. c4 e5 2. Nc3 Nf6'),
        (1, '1. c4 Nf6 2. d4 g6 3. Nc3 Bg7'),
      ]),
      bookOf({
        'Indian': linesOf([
          '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7',
          '1. c4 Nf6 2. d4 g6 3. Nc3 Bg7',
          '1. e4 e5',
        ]),
      }),
    );
    expect(
      [for (final line in found.lines) (moves(line), percent(line))],
      [('c4', 50), ('e4', 30), ('d4 Nf6 c4 g6 Nc3', 20)],
    );
  });

  group('with several moves of ours to choose from', () {
    /// Two repertoires that answer 1.e4, and one of them 2.Nf3 twice.
    final book = [
      ...bookOf({
        'Open': linesOf([
          '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6',
          '1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5',
          '1. e4 e5 2. Nf3 Nf6 3. Nxe5 d6',
        ]),
      }),
      ...bookOf({
        'Modern': linesOf(['1. e4 g6 2. d4 Bg7 3. Nc3 c6']),
      }, repertoire: 'Modern'),
    ];
    const open = [
      (12, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6'),
      (3, '1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5'),
      (2, '1. e4 e5 2. Nf3 Nf6 3. Nxe5 d6'),
      (80, '1. e4 c5 2. Nf3 d6'),
    ];
    const spanish = [('e4 e5 Nf3 Nc6 Bb5', 80), ('e4 e5 Nf3 Nc6 Bc4', 20)];
    List<(String, int)> rows(List<(int, String)> played) => [
      for (final line in likelyLines(alexPlays(played), book).lines)
        (moves(line), percent(line)),
    ];

    test('one they hardly met or never did does not stop the others from '
        'being followed, nor is anything said of it', () {
      expect(rows(open), spanish);
      expect(rows([...open, (1, '1. e4 g6 2. d4 Bg7')]), spanish);
      // Two games of one move each are no 100%.
      expect(rows([...open, (2, '1. e4 g6 2. d4 Bg7')]), spanish);
      expect(rows([...open, (2, '1. e4 g6 2. h4 Bg7')]), spanish);
    });

    test('each their games say enough about is followed, as likely as they '
        'go there when we choose it', () {
      expect(
        rows([
          ...open,
          (9, '1. e4 g6 2. d4 Bg7 3. Nc3 c6'),
          (1, '1. e4 g6 2. Nf3 Bg7'),
        ]).toSet(),
        {('e4 g6 d4 Bg7 Nc3', 90), ...spanish},
      );
    });

    test('where they met each only a few times, those met about as often '
        'are', () {
      expect(
        rows([
          (3, '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6'),
          (3, '1. e4 g6 2. d4 Bg7 3. Nc3 c6'),
          (10, '1. e4 c5'),
        ]).toSet(),
        {('e4 g6 d4 Bg7 Nc3', 100), ('e4 e5 Nf3 Nc6 Bb5', 100)},
      );
    });

    test('of many gaps after one the likeliest are listed, all are counted, '
        'and the others are followed', () {
      const odd = ['a3', 'b3', 'c3', 'd3', 'f4', 'g3', 'h3', 'a4', 'b4', 'h4'];
      final found = likelyLines(
        alexPlays([
          (20, '1. e4 e5 2. Nf3 Nc6'),
          for (final san in odd) (3, '1. e4 g6 2. $san Bg7'),
        ]),
        book,
      );
      expect(moves(found.lines.first), 'e4 e5 Nf3');
      expect(
        found.lines.where((line) => !line.answered),
        hasLength(likelyLinesListed),
      );
      expect(found.gaps, odd.length);
    });

    test('where what follows is all different, the line stays whole', () {
      const odd = ['a3', 'b3', 'c3', 'd3', 'f4', 'g3', 'h3', 'a4', 'b4', 'h4'];
      expect(
        rows([
          for (final san in odd) (1, '1. e4 e5 2. $san a5'),
          (2, '1. e4 g6 2. d4 Bg7'),
        ]),
        [('e4', 100)],
      );
    });
  });

  test('one gap on two ways is one gap', () {
    final found = likelyLines(
      alexPlays([
        for (final order in ['1. d4 Nf6 2. c4', '1. c4 Nf6 2. d4']) ...[
          (3, '$order g6 3. Nc3 Bg7 4. Bg5 d6'),
          for (final san in ['a3', 'b3', 'd5', 'e3', 'f3', 'g3', 'h3'])
            (1, '$order g6 3. $san Bg7'),
        ],
      ]),
      bookOf({
        'Indian': linesOf([
          '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7 4. e4 d6',
          '1. c4 Nf6 2. d4 g6 3. Nc3 Bg7 4. e4 d6',
        ]),
      }),
    );
    final gaps = {
      for (final line in found.lines)
        for (final gap in line.gaps) gap.san,
    };
    expect(found.gaps, gaps.length);
  });

  test('a way come to by two orders of moves is listed split or whole, not '
      'both', () {
    final found = likelyLines(
      alexPlays([
        (12, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7 4. e4 d6 5. Nf3 O-O'),
        (6, '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7 4. e4 d6 5. f3 O-O'),
        (5, '1. c4 Nf6 2. Nc3 g6 3. e4 d6 4. d4 Bg7 5. Nf3 O-O'),
      ]),
      bookOf({
        'Indian': linesOf([
          '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7 4. e4 d6 5. Nf3 O-O',
          '1. d4 Nf6 2. c4 g6 3. Nc3 Bg7 4. e4 d6 5. f3 O-O',
          '1. c4 Nf6 2. Nc3 g6 3. e4 d6 4. d4 Bg7',
        ]),
      }),
    );
    expect([
      for (final line in found.lines) line.sans.last,
    ], unorderedEquals(['Nf3', 'f3']));
  });

  test('a way that mostly comes out of another is on its line, whatever other '
      'order comes to it now and then', () {
    // 3.Nf3 is left whole: half of what follows is a move of its own.
    const odd = [
      'a3', 'b3', 'd5', 'e3', 'g3', 'h3', 'a4', 'b4', 'h4', 'Bd2', //
      'Bg5', 'Bf4', 'Be3', 'Nbd2', 'Na3', 'Qa4', 'Qb3', 'Qc2', 'Qd2', 'Qd3',
    ];
    final found = likelyLines(
      alexPlays([
        (150, '1. e4 e5'),
        (20, '1. d4 Nf6 2. c4 g6 3. Nf3 Bg7 4. Nc3 O-O'),
        for (final san in odd) (1, '1. d4 Nf6 2. c4 g6 3. Nf3 Bg7 4. $san O-O'),
        (2, '1. c4 Nf6 2. Nc3 g6 3. d4 Bg7 4. Nf3 O-O'),
        (8, '1. c4 Nf6 2. Nc3 g6 3. d4 Bg7 4. e4 O-O'),
      ]),
      bookOf({
        'All': linesOf([
          '1. e4 e5',
          '1. d4 Nf6 2. c4 g6 3. Nf3 Bg7 4. Nc3 O-O',
          '1. c4 Nf6 2. Nc3 g6 3. d4 Bg7 4. e4 O-O',
          '1. c4 Nf6 2. Nc3 g6 3. d4 Bg7 4. Nf3 O-O',
        ]),
      }),
    );
    expect(
      [for (final line in found.lines) (moves(line), percent(line))],
      [('e4', 75), ('d4 Nf6 c4 g6 Nf3', 20), ('c4 Nf6 Nc3 g6 d4 Bg7 e4', 4)],
    );
  });

  test('of a person with a few games, every one counts', () {
    final book = bookOf({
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
      bookOf({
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
      bookOf({
        'All': linesOf([for (final san in firsts) '1. $san Nf6']),
      }),
    );
    expect(found.lines, hasLength(likelyLinesListed));
  });

  test('nobody\'s games, or no book, go nowhere', () {
    final book = bookOf({
      'Open': linesOf(['1. e4 e5']),
    });
    expect(likelyLines(const NoGames(), book).lines, isEmpty);
    final games = alexPlays([(3, '1. e4 e5')]);
    final found = likelyLines(games, const []);
    expect((found.games, found.lines.length), (3, 0));
  });
}
