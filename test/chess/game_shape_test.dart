import 'package:chess_auto_prep/chess/game_filter.dart';
import 'package:chess_auto_prep/chess/game_shape.dart';
import 'package:flutter_test/flutter_test.dart';

/// A shape from material alone: each entry is how many plies a board
/// stays, the first being the board the game starts with. A change of
/// board is written as a capture, which is all [GameShape.ofMoves] asks.
GameShape lasting(List<(String board, int plies)> boards) {
  final sans = <String>[];
  final after = <String>[];
  for (final (index, (board, plies)) in boards.indexed) {
    for (var ply = 0; ply < plies; ply++) {
      if (index == 0 && ply == 0) continue;
      sans.add(ply == 0 ? 'x' : 'a');
      after.add(board);
    }
  }
  return GameShape.ofMoves(
    sans,
    (index) => after[index],
    startBoard: boards.first.$1,
  );
}

bool keeps(String field, String value, GameShape shape, {bool not = false}) =>
    HeaderRule(
      field: field,
      rule: not ? FilterRule.excludes : FilterRule.equals,
      value: value,
    ).keeps((_) => null, shape: shape);

const start = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR';
const rookEnding = '4k3/5ppp/8/8/8/8/4RPPP/4K2r';
const rookAndPawn = '4k3/8/8/8/8/8/4RP2/4K2r';
const queenEnding = '4k3/8/8/8/8/8/4Q3/4K2q';
// White rook for bishop.
const exchangeUp = 'rb1qk3/pppp4/8/8/8/8/PPPP4/R2QK2R';
// White rook for bishop and knight.
const rookForTwo = 'r2qkbn1/pppp4/8/8/8/8/PPPP4/R2QK2R';
// White bishop on c1 (dark), black bishop on c8 (light).
const oppositeBishops = '2b1k3/ppp5/8/8/8/8/PPP5/2B1K3';
// White bishop on c1 (dark), black bishop on f8 (dark).
const sameBishops = '4kb2/ppp5/8/8/8/8/PPP5/2B1K3';

void main() {
  group('material', () {
    test('is every piece on the board, pawns counted only when typed', () {
      final ending = lasting([(start, 20), (rookEnding, 10)]);
      expect(keeps(materialField, 'R vs R', ending), isTrue);
      expect(keeps(materialField, 'KRKR', ending), isTrue);
      expect(keeps(materialField, 'r v r', ending), isTrue);
      expect(keeps(materialField, 'RPPP vs RPPP', ending), isTrue);
      expect(keeps(materialField, 'RP vs R', ending), isFalse);
      expect(keeps(materialField, 'Q vs Q', ending), isFalse);
      final pawnUp = lasting([(start, 20), (rookAndPawn, 10)]);
      expect(keeps(materialField, 'RP vs R', pawnUp), isTrue);
      expect(keeps(materialField, 'R vs RP', pawnUp), isTrue);
      expect(keeps(materialField, 'R+P - R', pawnUp), isTrue);
      expect(keeps(materialField, 'KRPKR', pawnUp), isTrue);
      expect(keeps(materialField, 'R vs R', pawnUp), isTrue);
      expect(keeps(materialField, 'RPP vs R', pawnUp), isFalse);
    });

    test('a balance that does not stay two moves is not found', () {
      expect(
        keeps(
          materialField,
          'R vs R',
          lasting([(start, 20), (rookEnding, 3), (queenEnding, 10)]),
        ),
        isFalse,
      );
      expect(
        keeps(
          materialField,
          'R vs R',
          lasting([(start, 20), (rookEnding, 4), (queenEnding, 10)]),
        ),
        isTrue,
      );
      // The last balance holds the final position too.
      expect(
        keeps(materialField, 'R vs R', lasting([(start, 20), (rookEnding, 4)])),
        isTrue,
      );
      expect(
        keeps(materialField, 'R vs R', lasting([(start, 20), (rookEnding, 3)])),
        isFalse,
      );
    });

    test('excludes keeps the games without it, and nothing unreadable', () {
      final ending = lasting([(start, 20), (rookEnding, 10)]);
      expect(keeps(materialField, 'R vs R', ending, not: true), isFalse);
      expect(keeps(materialField, 'Q vs Q', ending, not: true), isTrue);
      expect(keeps(materialField, 'pieces', ending), isFalse);
      expect(keeps(materialField, 'pieces', ending, not: true), isFalse);
      const rule = HeaderRule(field: materialField, value: 'R vs R');
      expect(rule.keeps((_) => null), isFalse, reason: 'no shape given');
    });
  });

  group('imbalance', () {
    test('is what each side has that the other has not', () {
      final exchange = lasting([(start, 20), (exchangeUp, 10)]);
      expect(keeps(imbalanceField, 'R vs B', exchange), isTrue);
      expect(keeps(imbalanceField, 'B vs R', exchange), isTrue);
      expect(keeps(imbalanceField, 'R vs M', exchange), isTrue);
      expect(keeps(imbalanceField, 'R vs N', exchange), isFalse);
      expect(keeps(imbalanceField, 'R vs BN', exchange), isFalse);
      final two = lasting([(start, 20), (rookForTwo, 10)]);
      expect(keeps(imbalanceField, 'R vs BN', two), isTrue);
      expect(keeps(imbalanceField, 'R vs MM', two), isTrue);
      expect(keeps(imbalanceField, 'R vs M', two), isFalse);
      expect(keeps(imbalanceField, 'R vs BB', two), isFalse);
    });

    test('the same pieces on both sides say nothing', () {
      final exchange = lasting([(start, 20), (exchangeUp, 10)]);
      expect(keeps(imbalanceField, 'R vs R', exchange), isFalse);
      expect(keeps(imbalanceField, 'R vs R', exchange, not: true), isFalse);
    });

    test('pawns count once one is typed', () {
      // Rook and pawn against rook: a pawn up, pieces level.
      final pawnUp = lasting([(start, 20), (rookAndPawn, 10)]);
      expect(keeps(imbalanceField, 'P vs K', pawnUp), isTrue);
      expect(keeps(imbalanceField, 'PP vs K', pawnUp), isFalse);
    });
  });

  test('bishops are one each, by the colour of their squares', () {
    final opposite = lasting([(start, 20), (oppositeBishops, 10)]);
    final same = lasting([(start, 20), (sameBishops, 10)]);
    expect(keeps(bishopsField, bishopsOpposite, opposite), isTrue);
    expect(keeps(bishopsField, bishopsSame, opposite), isFalse);
    expect(keeps(bishopsField, 'opposite colors', opposite), isTrue);
    expect(keeps(bishopsField, bishopsSame, same), isTrue);
    expect(keeps(bishopsField, bishopsOpposite, same), isFalse);
    // Two bishops each at the start is neither.
    final whole = lasting([(start, 30)]);
    expect(keeps(bishopsField, bishopsOpposite, whole), isFalse);
    expect(keeps(bishopsField, bishopsSame, whole), isFalse);
  });

  test('castling is told from the moves, by side', () {
    GameShape castled(List<String> sans) =>
        GameShape.ofMoves(sans, (_) => start);
    final opposite = castled(['e4', 'e5', 'O-O', 'O-O-O']);
    final short = castled(['e4', 'e5', 'O-O+', 'O-O']);
    final long = castled(['O-O-O', 'O-O-O#']);
    final one = castled(['e4', 'e5', 'O-O']);
    expect(keeps(castlingField, castlingOpposite, opposite), isTrue);
    expect(keeps(castlingField, castlingSame, opposite), isFalse);
    expect(keeps(castlingField, castlingSame, short), isTrue);
    expect(keeps(castlingField, castlingBothShort, short), isTrue);
    expect(keeps(castlingField, castlingBothLong, short), isFalse);
    expect(keeps(castlingField, castlingBothLong, long), isTrue);
    expect(keeps(castlingField, castlingOpposite, one), isFalse);
    expect(keeps(castlingField, castlingSame, one), isFalse);
    expect(keeps(castlingField, castlingOpposite, one, not: true), isTrue);
    // Black moves first in a game set up with Black to move.
    final blackFirst = GameShape.ofMoves(
      ['O-O', 'O-O-O'],
      (_) => start,
      blackFirst: true,
    );
    expect(blackFirst.castling, castledLong | castledShort << 2);
  });

  test('a promotion and a capture on one move are both counted', () {
    // White's pawn takes on b8 and queens: a knight gone, a queen more.
    const before = '1n2k3/P7/8/8/8/8/8/4K3';
    const after = '1Q2k3/8/8/8/8/8/8/4K3';
    final shape = GameShape.ofMoves(
      ['a', 'a', 'axb8=Q', 'a', 'a', 'a'],
      (_) => after,
      startBoard: before,
    );
    expect(keeps(materialField, 'Q vs K', shape), isTrue);
    expect(keeps(materialField, 'P vs N', shape), isFalse, reason: '3 plies');
  });

  test('every example the boxes suggest is read', () {
    for (final value in materialExamples) {
      expect(materialTest(value), isNotNull, reason: value);
    }
    for (final value in imbalanceExamples) {
      expect(imbalanceTest(value), isNotNull, reason: value);
    }
    for (final value in bishopChoices) {
      expect(bishopsTest(value), isNotNull, reason: value);
    }
    for (final value in castlingChoices) {
      expect(castlingTest(value), isNotNull, reason: value);
    }
    expect(MaterialSpec.parse('R vs X'), isNull);
    expect(MaterialSpec.parse('RR'), isNull);
    expect(MaterialSpec.parse('2R vs Q')!.isImbalance, isTrue);
  });
}
