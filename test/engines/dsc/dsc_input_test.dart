import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/engines/dsc/dsc_input.dart';
import 'package:chess_auto_prep/engines/dsc/dsc_model.dart';
import 'package:crypto/crypto.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_test/flutter_test.dart';

/// What `chessds-dsc`, the package DSC is published with, encodes each of
/// these positions as: the sha256 of its uint8 token grid and the index of
/// every legal move (`tools/export_dsc_onnx.py` writes the file).
List<Map<String, Object?>> _published() =>
    ((jsonDecode(
                  File(
                    'test/fixtures/dsc/reference_answers.json',
                  ).readAsStringSync(),
                )
                as Map<String, Object?>)['positions']!
            as List<Object?>)
        .cast<Map<String, Object?>>();

DscInput _encode(String fen) => encodeForDsc(Fen(fen))!;

/// The channels of [square] (a1 is 0) that are not zero, with their values.
Map<int, double> _channels(DscInput input, int square) => {
  for (var channel = 0; channel < dscTokenWidth; channel++)
    if (input.tokens[square * dscTokenWidth + channel] != 0)
      channel: input.tokens[square * dscTokenWidth + channel],
};

void main() {
  test('every reference position is encoded byte for byte as the published '
      'package encodes it, with every legal move at its index', () {
    final published = _published();
    expect(published, hasLength(greaterThan(10)));
    for (final position in published) {
      final fen = position['fen']! as String;
      final input = _encode(fen);
      expect(input.tokens, hasLength(64 * dscTokenWidth), reason: fen);
      expect(
        sha256
            .convert(
              Uint8List.fromList([
                for (final value in input.tokens) value.toInt(),
              ]),
            )
            .toString(),
        position['tokens_sha256'],
        reason: fen,
      );
      expect(input.legal, hasLength(position['legal']! as int), reason: fen);
      expect(
        [for (final move in input.legal) move.index]..sort(),
        position['legal_indices'],
        reason: fen,
      );
    }
  });

  test('the board is seen from the side to move: its own pieces first, '
      'its own back rank on squares 0 to 7', () {
    const start = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
    const afterE4 =
        'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1';
    final white = _encode(start);
    final black = _encode(afterE4);
    // An own rook on a1, in all eight board slots, and all four rights.
    final ownRook = {
      for (var board = 0; board < 8; board++) board * 12 + 3: 1.0,
      for (var right = 96; right < 100; right++) right: 1.0,
    };
    expect(_channels(white, 0), ownRook);
    expect(_channels(black, 0), ownRook, reason: 'a8, flipped onto a1');
    // The opponent's king on e8 is channel 6 + 5 of each slot.
    final theirKing = {
      for (var board = 0; board < 8; board++) board * 12 + 11: 1.0,
      for (var right = 96; right < 100; right++) right: 1.0,
    };
    expect(_channels(white, 60), theirKing);
    expect(_channels(black, 60), theirKing, reason: 'e1, flipped onto e8');
    // White's pawn on e4 is the opponent's pawn on e5 as Black sees it.
    expect(_channels(black, 36).keys, containsAll([6, 18, 90]));
    expect(_channels(white, 36).keys, isNot(contains(6)));
  });

  test('castling rights are the mover\'s king side and queen side, then '
      'the opponent\'s, on every square', () {
    Iterable<int> rights(String fen, int square) =>
        _channels(_encode(fen), square).keys.where((c) => c >= 96 && c < 100);
    const kq = 'r3k2r/8/8/8/8/8/8/R3K2R w Kq - 0 1';
    expect(rights(kq, 0), [96, 99]);
    expect(rights(kq, 35), [96, 99], reason: 'an empty square says so too');
    expect(rights(kq.replaceFirst(' w ', ' b '), 35), [97, 98]);
    expect(rights('r3k2r/8/8/8/8/8/8/R3K2R w - - 0 1', 35), isEmpty);
  });

  test('the en-passant square is marked only when the capture is legal', () {
    int? marked(String fen) {
      final input = _encode(fen);
      final squares = [
        for (var square = 0; square < 64; square++)
          if (input.tokens[square * dscTokenWidth + 100] != 0) square,
      ];
      expect(squares.length, lessThan(2));
      return squares.firstOrNull;
    }

    // After 1.e4 no black pawn can take on e3.
    expect(
      marked('rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1'),
      isNull,
    );
    // White's e5 pawn takes on f6, square 45.
    expect(
      marked('rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3'),
      45,
    );
    // Black's e4 pawn takes on d3 (19), which Black sees as d6 (43).
    expect(
      marked('rnbqkbnr/pppp1ppp/8/8/3Pp3/5N2/PPP1PPPP/RNBQKB1R b KQkq d3 0 3'),
      43,
    );
  });

  test('the half-move clock is on every square, counted to 100, and the '
      'repetition channels are left empty', () {
    double clock(String halfmoves, int square) => _encode(
      '8/5pk1/6p1/8/3R4/6P1/r4PK1/8 w - - $halfmoves 61',
    ).tokens[square * dscTokenWidth + 103];
    expect(clock('37', 0), 37);
    expect(clock('37', 63), 37);
    expect(clock('0', 20), 0);
    expect(clock('100', 20), 100);
    expect(clock('140', 20), 100);
    final input = _encode('8/5pk1/6p1/8/3R4/6P1/r4PK1/8 w - - 37 61');
    for (var square = 0; square < 64; square++) {
      expect(input.tokens[square * dscTokenWidth + 101], 0);
      expect(input.tokens[square * dscTokenWidth + 102], 0);
    }
  });

  test('a move\'s index is from, to and promotion as the mover sees them', () {
    expect(dscMoveIndex('e2e4', Side.white), (12 * 64 + 28) * 4);
    expect(dscMoveIndex('e7e5', Side.black), (12 * 64 + 28) * 4);
    expect(dscMoveIndex('e1g1', Side.white), (4 * 64 + 6) * 4);
    expect(dscMoveIndex('e8g8', Side.black), (4 * 64 + 6) * 4);
    // b7 is 49 and b8 is 57: a queen shares the plain move's slot.
    expect(dscMoveIndex('b7b8q', Side.white), (49 * 64 + 57) * 4);
    expect(dscMoveIndex('b7b8r', Side.white), (49 * 64 + 57) * 4 + 1);
    expect(dscMoveIndex('b7b8b', Side.white), (49 * 64 + 57) * 4 + 2);
    expect(dscMoveIndex('b7b8n', Side.white), (49 * 64 + 57) * 4 + 3);
    expect(dscMoveIndex('b2b1n', Side.black), (49 * 64 + 57) * 4 + 3);
  });

  test('text that is not a position is refused', () {
    expect(encodeForDsc(const Fen('not a position')), isNull);
    expect(encodeForDsc(const Fen('8/8/8/8/8/8/8/8 w - - 0 1')), isNull);
  });

  test('shares are a softmax over the legal moves alone, most likely first, '
      'each under its own name', () {
    final logits = List<double>.filled(16384, 50);
    const legal = [(uci: 'a2a3', index: 7), (uci: 'e2e4', index: 3184)];
    logits[7] = 1;
    logits[3184] = 3;
    final shares = dscShares(logits, legal);
    expect(shares.keys, ['e2e4', 'a2a3']);
    expect(shares['e2e4'], closeTo(0.880797, 1e-6));
    expect(shares['a2a3'], closeTo(0.119203, 1e-6));
    // A move the network gave no number for is as good as never played.
    final short = dscShares([0, 0, 0, 0, 0, 0, 0, 2], legal);
    expect(short['a2a3'], closeTo(1, 1e-12));
    expect(short['e2e4'], closeTo(0, 1e-12));
    expect(dscShares(logits, const []), isEmpty);
  });
}
