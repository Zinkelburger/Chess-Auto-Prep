/// A game's main line in about a byte a move, and the search for a position
/// in it. Two million games are looked through for a position by replaying
/// all of them, which is quick enough only because a move here is read
/// without a move generator: the byte names the piece and where it goes.
///
/// Each side's sixteen pieces have a fixed place, the same in every game: the
/// one that starts on b1 is White's 1 for the whole game, a pawn keeps its
/// place when it promotes, and the place of a piece that was taken is never
/// named again. A move is the place (high four bits) and where that piece
/// goes (low four), read by its kind:
///
/// * king: one of [_kingSteps], or 8 to castle short and 9 long;
/// * knight: one of [_knightSteps];
/// * rook: the file it goes to along its rank, or 8 plus the rank it goes to
///   along its file;
/// * bishop: the file it goes to, plus 8 when that is down the board to the
///   right or up it to the left;
/// * queen: 0, and the square in a byte of its own;
/// * pawn: 0 takes towards the a-file, 1 goes forward, 2 takes towards the
///   h-file, plus 3, 6, 9 or 12 when it becomes a queen, rook, bishop or
///   knight; 15 goes forward two.
///
/// Every game starts from the initial position.
library;

import 'dart:typed_data';

import 'package:dartchess/dartchess.dart';

import 'fen.dart';

// A piece on the board: its kind, plus [_black] for Black's; 0 is no piece.
const _pawn = 1;
const _knight = 2;
const _bishop = 3;
const _rook = 4;
const _queen = 5;
const _king = 6;
const _black = 8;

const _kingSteps = [-9, -8, -7, -1, 1, 7, 8, 9];
const _knightSteps = [-17, -15, -10, -6, 6, 10, 15, 17];
const _castleShort = 8;
const _castleLong = 9;
const _pawnDouble = 15;

/// What a pawn's code adds for the piece it becomes, over three.
const _promotions = [_pawn, _queen, _rook, _bishop, _knight];

const _back = [
  _rook, _knight, _bishop, _queen, _king, _bishop, _knight, _rook, //
];

final _initialBoard = Uint8List.fromList([
  ..._back,
  for (var file = 0; file < 8; file++) _pawn,
  for (var square = 16; square < 48; square++) 0,
  for (var file = 0; file < 8; file++) _pawn | _black,
  for (final piece in _back) piece | _black,
]);

/// Where each side's pieces start, by their place: White's 0–15, Black's
/// 16–31, the pieces a to h and then the pawns.
final _initialSquares = Uint8List.fromList([
  for (var square = 0; square < 16; square++) square,
  for (var file = 0; file < 8; file++) 56 + file,
  for (var file = 0; file < 8; file++) 48 + file,
]);

// Castling rights as bits, and what a move from or to a square leaves.
const _whiteShort = 1, _whiteLong = 2, _blackShort = 4, _blackLong = 8;
const _allRights = 15;
final _rightsLeft = Uint8List.fromList([
  for (var square = 0; square < 64; square++)
    _allRights &
        ~switch (square) {
          0 => _whiteLong,
          4 => _whiteShort | _whiteLong,
          7 => _whiteShort,
          56 => _blackLong,
          60 => _blackShort | _blackLong,
          63 => _blackShort,
          _ => 0,
        },
]);

/// A move read out of a packed line: where from, where to and the piece a
/// pawn became, as `from | to << 6 | role << 12`. Castling goes to the
/// rook's square, as the explorer's book has it.
extension type const PackedMove(int bits) {
  /// No move: the line ended.
  static const none = PackedMove(0);

  String get uci {
    const roles = ['', '', 'n', 'b', 'r', 'q'];
    return '${Square(bits & 63).name}${Square(bits >> 6 & 63).name}'
        '${roles[bits >> 12]}';
  }
}

/// A main line packed, and how many pieces were left at its end: a game that
/// ended with more than a position has never got to it.
typedef PackedLine = ({Uint8List moves, int pieces});

/// [moves], a legal main line from the initial position, packed.
PackedLine packLine(Iterable<Move> moves) {
  final out = BytesBuilder(copy: false);
  final board = _Replay()..reset();
  final placeOn = Uint8List(64);
  for (final (place, square) in _initialSquares.indexed) {
    placeOn[square] = place;
  }
  for (final move in moves) {
    if (move is! NormalMove) throw FormatException('Not a move', '$move');
    final place = placeOn[move.from];
    final kind = board.squares[move.from] & 7;
    final code = _codeOf(board.squares, move);
    final bytes = Uint8List.fromList([
      (place & 15) << 4 | code,
      if (kind == _queen) move.to,
    ]);
    out.add(bytes);
    board.play(bytes, 0);
    placeOn[board.squareOf[place]] = place;
    if (kind == _king && code >= _castleShort) {
      final rook = (place & 16) + (code == _castleShort ? 7 : 0);
      placeOn[board.squareOf[rook]] = rook;
    }
  }
  return (moves: out.takeBytes(), pieces: board.pieces);
}

int _codeOf(Uint8List board, NormalMove move) {
  final (from, to) = (move.from as int, move.to as int);
  final piece = board[from];
  final (file, rank) = (to & 7, to >> 3);
  switch (piece & 7) {
    case _king:
      final step = _kingSteps.indexOf(to - from);
      final castles = board[to] == (_rook | piece & _black);
      if (step >= 0 && !castles) return step;
      return to > from ? _castleShort : _castleLong;
    case _knight:
      return _knightSteps.indexOf(to - from);
    case _rook:
      return rank == from >> 3 ? file : 8 + rank;
    case _bishop:
      return (file > (from & 7)) == (to > from) ? file : 8 + file;
    case _queen:
      return 0;
    case _pawn:
      if ((to - from).abs() == 16) return _pawnDouble;
      final become = switch (move.promotion) {
        null => 0,
        Role.queen => 1,
        Role.rook => 2,
        Role.bishop => 3,
        _ => 4,
      };
      return file - (from & 7) + 1 + 3 * become;
  }
  throw FormatException('No piece there', move.uci);
}

/// A board that plays packed moves, comparing itself with [_target] as it
/// goes: [apart] is how many squares differ, so the position is found
/// without reading the board again after every move.
final class _Replay {
  _Replay([Uint8List? target]) : _target = target ?? _initialBoard {
    for (var square = 0; square < 64; square++) {
      if (_initialBoard[square] != _target[square]) _apartAtStart++;
    }
  }

  final Uint8List _target;
  int _apartAtStart = 0;

  final squares = Uint8List(64);
  final squareOf = Uint8List(32);
  int apart = 0;
  int pieces = 32;
  int rights = _allRights;

  /// 0 when White is to move, 16 when Black is.
  int side = 0;

  /// The move just played.
  int from = 0;
  int to = 0;
  int promoted = 0;

  /// The file of a pawn that has just gone two squares, else -1.
  int doubled = -1;

  void reset() {
    squares.setAll(0, _initialBoard);
    squareOf.setAll(0, _initialSquares);
    apart = _apartAtStart;
    pieces = 32;
    rights = _allRights;
    side = 0;
  }

  /// Reads the move at [at], without playing it; where the next one is.
  int read(Uint8List data, int at) {
    final byte = data[at++];
    final code = byte & 15;
    final from = squareOf[side + (byte >> 4)];
    this.from = from;
    promoted = 0;
    switch (squares[from] & 7) {
      case _pawn:
        final up = side == 0 ? 8 : -8;
        if (code == _pawnDouble) {
          to = from + 2 * up;
        } else {
          to = from + up + code % 3 - 1;
          if (code > 2) promoted = _promotions[code ~/ 3];
        }
      case _knight:
        to = from + _knightSteps[code & 7];
      case _bishop:
        final across = (code & 7) - (from & 7);
        to = from + (code < 8 ? 9 * across : -7 * across);
      case _rook:
        to = code < 8 ? (from & 56) + code : (code - 8) * 8 + (from & 7);
      case _queen:
        to = data[at++];
      default:
        to = code < _castleShort
            ? from + _kingSteps[code]
            // The rook's square, for both kings: h or a of their rank.
            : (from & 56) + (code == _castleShort ? 7 : 0);
    }
    return at;
  }

  /// Plays the move at [at]; where the next one is.
  int play(Uint8List data, int at) {
    final place = side + (data[at] >> 4);
    final code = data[at] & 15;
    final next = read(data, at);
    final piece = squares[from];
    final kind = piece & 7;
    doubled = -1;
    if (kind == _king && code >= _castleShort) {
      _castle(piece, code == _castleShort);
    } else {
      if (kind == _pawn) {
        if (code == _pawnDouble) {
          doubled = from & 7;
        } else if (code % 3 != 1 && squares[to] == 0) {
          // En passant: the pawn taken is beside, not on the square.
          _put((from & 56) + (to & 7), 0);
          pieces--;
        }
      }
      if (squares[to] != 0) pieces--;
      _put(from, 0);
      _put(to, promoted == 0 ? piece : promoted | piece & _black);
      squareOf[place] = to;
    }
    rights &= _rightsLeft[from] & _rightsLeft[to];
    side ^= 16;
    return next;
  }

  void _castle(int king, bool short) {
    final home = from & 56;
    final rook = squares[to];
    _put(from, 0);
    _put(to, 0);
    final (kingTo, rookTo) = short
        ? (home + 6, home + 5)
        : (home + 2, home + 3);
    _put(kingTo, king);
    _put(rookTo, rook);
    squareOf[side + 4] = kingTo;
    squareOf[side + (short ? 7 : 0)] = rookTo;
  }

  void _put(int square, int piece) {
    final want = _target[square];
    if (squares[square] == want) apart++;
    squares[square] = piece;
    if (piece == want) apart--;
  }
}

/// Finds one position in packed lines: the same pieces, side to move,
/// castling rights and en passant square, the last only where a pawn can
/// legally take on it — [Fen.position], as the PGN Viewer's `Reaching this
/// position` compares them. The first time a game reaches it counts.
///
/// A game is left as soon as it cannot get there any more: a piece fewer
/// than the position has, a castling right it needs lost, or a pawn gone
/// from a home square where the position has it still.
final class PositionFinder {
  PositionFinder._(
    this._replay,
    this._side,
    this._rights,
    this._pieces,
    this._pawnsHome,
    this._enPassant,
    this._doubles,
  );

  /// A finder for [fen], or null when it is no position a game could be in.
  static PositionFinder? of(Fen fen) {
    final Chess position;
    try {
      position = Chess.fromSetup(Setup.parseFen(fen.value));
    } on Object {
      return null;
    }
    final target = Uint8List(64);
    for (final (square, piece) in position.board.pieces) {
      final kind = switch (piece.role) {
        Role.pawn => _pawn,
        Role.knight => _knight,
        Role.bishop => _bishop,
        Role.rook => _rook,
        Role.queen => _queen,
        Role.king => _king,
      };
      target[square] = piece.color == Side.white ? kind : kind | _black;
    }
    final fields = fenOf(position).value.split(' ');
    final rights = _rightsOf(fields[2]);
    if (rights == null) return null;
    return PositionFinder._(
      _Replay(target),
      position.turn == Side.white ? 0 : 16,
      rights,
      position.board.occupied.size,
      [
        for (var file = 0; file < 8; file++) ...[
          if (target[8 + file] == _pawn) 1 << 8 + file,
          if (target[48 + file] == _pawn | _black) 1 << 48 + file,
        ],
      ].fold(0, (all, square) => all | square),
      fields[3] == '-' ? -1 : fields[3].codeUnitAt(0) - 0x61,
      [for (var file = 0; file < 8; file++) _canTake(position, file)],
    );
  }

  /// Null for the rights of a game that did not start as every one here did.
  static int? _rightsOf(String field) {
    var rights = 0;
    for (final letter in field == '-' ? const <String>[] : field.split('')) {
      switch (letter) {
        case 'K':
          rights |= _whiteShort;
        case 'Q':
          rights |= _whiteLong;
        case 'k':
          rights |= _blackShort;
        case 'q':
          rights |= _blackLong;
        default:
          return null;
      }
    }
    return rights;
  }

  /// Whether the pawn on [file] could be taken en passant in [position] had
  /// it just gone two squares: where it could, a game that has just played
  /// that is not in the position unless the position says so.
  static bool _canTake(Chess position, int file) {
    final passed = Square(file + (position.turn == Side.white ? 40 : 16));
    final pawn = Piece(color: position.turn.opposite, role: Role.pawn);
    final stands = position.turn == Side.white ? passed - 8 : passed + 8;
    if (position.board.pieceAt(Square(stands)) != pawn) return false;
    final after = position.copyWith(epSquare: passed);
    return fenOf(after).value.split(' ')[3] != '-';
  }

  final _Replay _replay;
  final int _side;
  final int _rights;
  final int _pieces;

  /// The home squares the position still has their pawn on, a bit each.
  final int _pawnsHome;
  final int _enPassant;
  final List<bool> _doubles;

  /// The move played from the position in the line [find] found it in;
  /// [PackedMove.none] when the line ended there.
  PackedMove next = PackedMove.none;

  /// Whether a game that ended with [pieces] left could have got there.
  bool couldReach(int pieces) => pieces <= _pieces;

  /// How many plies into the line in [data] from [start] to [end] the
  /// position is reached, or -1.
  int find(Uint8List data, int start, int end) {
    final replay = _replay..reset();
    replay.doubled = -1;
    var at = start;
    var ply = 0;
    if (_isHere()) return _found(data, at, end, ply);
    while (at < end) {
      at = replay.play(data, at);
      ply++;
      if (replay.apart == 0) {
        if (_isHere()) return _found(data, at, end, ply);
      } else if (_isPast()) {
        return -1;
      }
    }
    return -1;
  }

  int _found(Uint8List data, int at, int end, int ply) {
    if (at < end) {
      _replay.read(data, at);
      next = PackedMove(
        _replay.from | _replay.to << 6 | _replay.promoted << 12,
      );
    } else {
      next = PackedMove.none;
    }
    return ply;
  }

  bool _isHere() {
    final replay = _replay;
    if (replay.apart != 0 || replay.side != _side || replay.rights != _rights) {
      return false;
    }
    final doubled = replay.doubled;
    return (doubled >= 0 && _doubles[doubled] ? doubled : -1) == _enPassant;
  }

  bool _isPast() {
    final replay = _replay;
    if (replay.pieces < _pieces || replay.rights & _rights != _rights) {
      return true;
    }
    return (_pawnsHome >> replay.from | _pawnsHome >> replay.to) & 1 != 0;
  }
}
