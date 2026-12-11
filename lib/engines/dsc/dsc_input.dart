import 'dart:typed_data';

import 'package:dartchess/dartchess.dart';

import '../../chess/fen.dart';
import '../../chess/generation/legal_moves.dart';

/// Channels per square: eight boards of twelve pieces, then four castling
/// rights, the en-passant square, two repetition flags and the clock.
const int dscTokenWidth = 104;

/// The boards the network has room for: the position and seven before it.
const int _boards = 8;
const int _pieces = 12;
const int _castling = _boards * _pieces;
const int _enPassant = _castling + 4;
const int _halfmoves = _castling + 7;

/// How far the half-move clock is counted; the network scales it by 1/100.
const int _clockLimit = 100;
const int _squares = 64;

/// The piece order of one board's twelve channels: the mover's six, then
/// the opponent's six.
const List<Role> _roles = [
  Role.pawn,
  Role.knight,
  Role.bishop,
  Role.rook,
  Role.queen,
  Role.king,
];

/// One position as the DSC network takes it in.
final class DscInput {
  const DscInput({required this.tokens, required this.legal});

  /// The `[1, 64, 104]` input flattened: [dscTokenWidth] floats per square,
  /// a1 first, every square seen from the side to move.
  final Float32List tokens;

  /// Every legal move by its standard UCI name, with where the network
  /// scores it.
  final List<({String uci, int index})> legal;
}

/// [fen] as the network takes it, or null when it is not a position.
///
/// Everything is seen from the side to move: with Black to move the board
/// is flipped top to bottom (square `s` becomes `s ^ 56`) and "own" pieces
/// are Black's. Each square's channels are
///
/// * 0–95: the piece standing there, one of twelve, written into all eight
///   board slots. The slots are the position and the seven before it; a
///   FEN has no earlier positions, and the FEN model was trained with the
///   position repeated in every slot;
/// * 96–99: the mover's king-side and queen-side castling rights, then the
///   opponent's, the same on every square;
/// * 100: 1 on the square of an en-passant capture that is legal;
/// * 101–102: whether the position has occurred before, which a FEN does
///   not say and is left 0;
/// * 103: the half-move clock, at most 100, the same on every square.
///
/// This is `dsc-encoding-v1` as the `chessds-dsc` package writes it; the
/// tests compare the two byte for byte.
DscInput? encodeForDsc(Fen fen) {
  final position = _positionOf(fen);
  if (position == null) return null;
  final mover = position.turn;
  final tokens = Float32List(_squares * dscTokenWidth);
  for (final (square, piece) in position.board.pieces) {
    final channel =
        (piece.color == mover ? 0 : _roles.length) + _roles.indexOf(piece.role);
    final at = _seenBy(mover, square) * dscTokenWidth;
    for (var board = 0; board < _boards; board++) {
      tokens[at + board * _pieces + channel] = 1;
    }
  }
  final rights = [
    for (final side in [mover, mover.opposite])
      for (final wing in [CastlingSide.king, CastlingSide.queen])
        position.castles.rookOf(side, wing) != null,
  ];
  final clock = position.halfmoves.clamp(0, _clockLimit).toDouble();
  for (var square = 0; square < _squares; square++) {
    final at = square * dscTokenWidth;
    for (var right = 0; right < rights.length; right++) {
      if (rights[right]) tokens[at + _castling + right] = 1;
    }
    tokens[at + _halfmoves] = clock;
  }
  final capture = position.epSquareOf(EnPassantMode.legal);
  if (capture != null) {
    tokens[_seenBy(mover, capture) * dscTokenWidth + _enPassant] = 1;
  }
  return DscInput(
    tokens: tokens,
    legal: [
      for (final named in legalMovesOf(position))
        (uci: named.uci, index: dscMoveIndex(named.uci, mover)),
    ],
  );
}

/// Where the network scores the move named [uci] when [mover] plays it:
/// `(from * 64 + to) * 4 + promotion`, both squares seen from the mover,
/// with 0 for no promotion or a queen, 1 a rook, 2 a bishop and 3 a knight.
/// A pawn reaching the last rank always promotes, so sharing 0 between
/// "none" and "queen" is never ambiguous.
///
/// Castling is the king's own move (`e1g1`). Example: White's `e2e4` is
/// (12 × 64 + 28) × 4 = 3184, and so is Black's `e7e5`.
int dscMoveIndex(String uci, Side mover) {
  final from = _seenBy(mover, Square.fromName(uci.substring(0, 2)));
  final to = _seenBy(mover, Square.fromName(uci.substring(2, 4)));
  final promotion = switch (uci.length > 4 ? uci[4] : '') {
    'r' => 1,
    'b' => 2,
    'n' => 3,
    _ => 0,
  };
  return (from * _squares + to) * 4 + promotion;
}

/// The index of [square] on the board as [mover] sees it: Black's is
/// flipped top to bottom, so each side's own back rank is squares 0 to 7.
int _seenBy(Side mover, Square square) =>
    mover == Side.white ? square.value : square.value ^ 56;

Position? _positionOf(Fen fen) {
  try {
    return Chess.fromSetup(Setup.parseFen(fen.value));
  } on FenException {
    return null;
  } on PositionSetupException {
    return null;
  }
}
