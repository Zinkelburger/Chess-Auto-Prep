/// What a material, bishop or castling rule reads of a game: how its
/// material changed, move by move, and how each side castled. Pure values;
/// `game_filter.dart` decides which rule reads it, and the master games
/// database keeps one per game (`storage/master_shapes.dart`) so a search
/// of two million games replays none of them.
///
/// A position counts only when its material stayed on the board for
/// [lastingPlies] positions, so the middle of an exchange (queen takes
/// queen, rook takes back) is never found as "a queen up".
library;

import 'dart:typed_data';

/// The kinds of piece a shape counts, White's then Black's. Bishops are
/// counted by the colour of their square, which never changes, so a rule
/// can ask for bishops of opposite colours.
const _pawn = 0;
const _knight = 1;
const _lightBishop = 2;
const _darkBishop = 3;
const _rook = 4;
const _queen = 5;
const _kinds = 6;

/// How many positions a material balance must stay on the board to count:
/// two moves.
const lastingPlies = 4;

/// How a side castled, as a shape keeps it.
const castledShort = 1;
const castledLong = 2;

final _initialCounts = Int8List.fromList([8, 2, 1, 1, 2, 1, 8, 2, 1, 1, 2, 1]);

/// One game's material changes and castling. [events] is a run of pairs:
/// how many plies after the change before it (a varint), then which count
/// changed and which way (`kind * 2`, plus one when it grew, as a promotion
/// grows a queen).
final class GameShape {
  const GameShape({
    required this.plies,
    required this.castling,
    required this.events,
    this.start,
  });

  /// The twelve counts the game starts with; null for the initial position.
  final Int8List? start;

  /// Half-moves in the main line.
  final int plies;

  /// White's castling in the low two bits, Black's in the next two:
  /// 0, [castledShort] or [castledLong].
  final int castling;
  final Uint8List events;

  /// The shape of a main line: each move's SAN (`O-O`, `exd5`, `e8=Q`)
  /// and, asked only after a capture or promotion, the board part of the
  /// FEN after it (the whole FEN will do). [startBoard] is the same for
  /// the position a game set up from one starts with, and [blackFirst]
  /// whether Black is on move there.
  factory GameShape.ofMoves(
    Iterable<String> sans,
    String Function(int index) boardAfter, {
    String? startBoard,
    bool blackFirst = false,
  }) {
    final now = Int8List(_kinds * 2);
    Int8List? start;
    if (startBoard != null) {
      _count(startBoard, now);
      start = Int8List.fromList(now);
    }
    final counts = Int8List.fromList(start ?? _initialCounts);
    final events = BytesBuilder(copy: false);
    var castling = 0;
    var last = 0;
    var index = 0;
    for (final san in sans) {
      final white = index.isEven != blackFirst;
      if (san.startsWith('O-O')) {
        final side = san.startsWith('O-O-O') ? castledLong : castledShort;
        castling |= white ? side : side << 2;
      } else if (san.contains('x') || san.contains('=')) {
        _count(boardAfter(index), now);
        for (var kind = 0; kind < now.length; kind++) {
          for (var d = now[kind] - counts[kind]; d != 0; d -= d.sign) {
            _writeVarint(events, index + 1 - last);
            events.addByte(kind * 2 + (d > 0 ? 1 : 0));
            last = index + 1;
          }
          counts[kind] = now[kind];
        }
      }
      index++;
    }
    return GameShape(
      plies: index,
      castling: castling,
      events: events.takeBytes(),
      start: start,
    );
  }

  /// Whether some position of the game that lasted passes [test].
  bool anyLasting(bool Function(Int8List counts) test) =>
      anyLastingMaterial(events, 0, events.length, plies, test, from: start);
}

/// Whether some lasting position of the game whose events are
/// [bytes] from [start] to [end] passes [test], which is given the twelve
/// counts and must not keep them. [from] is the counts a game set up from a
/// position starts with.
bool anyLastingMaterial(
  Uint8List bytes,
  int start,
  int end,
  int plies,
  bool Function(Int8List counts) test, {
  Int8List? from,
}) {
  final counts = _scratch..setAll(0, from ?? _initialCounts);
  var since = 0;
  var at = start;
  while (at < end) {
    var gap = 0;
    for (var shift = 0; ; shift += 7) {
      final byte = bytes[at++];
      gap |= (byte & 0x7f) << shift;
      if (byte < 0x80) break;
    }
    if (gap >= lastingPlies && test(counts)) return true;
    final code = bytes[at++];
    counts[code >> 1] += code.isOdd ? 1 : -1;
    since += gap;
  }
  // The last balance also holds the position after the last move.
  return plies - since + 1 >= lastingPlies && test(counts);
}

final _scratch = Int8List(_kinds * 2);

void _writeVarint(BytesBuilder out, int value) {
  var rest = value;
  while (rest >= 0x80) {
    out.addByte(rest & 0x7f | 0x80);
    rest >>= 7;
  }
  out.addByte(rest);
}

/// Counts the pieces of a FEN's board part into [counts]; what follows the
/// board is not read.
void _count(String board, Int8List counts) {
  counts.fillRange(0, counts.length, 0);
  var rank = 7;
  var file = 0;
  for (var i = 0; i < board.length; i++) {
    final c = board.codeUnitAt(i);
    if (c == 0x20) break;
    if (c == 0x2f) {
      rank--;
      file = 0;
      continue;
    }
    if (c >= 0x30 && c <= 0x39) {
      file += c - 0x30;
      continue;
    }
    // a1 is dark: a square is light when its file and rank differ in parity.
    final light = (file + rank).isOdd;
    final kind = switch (c | 0x20) {
      0x70 => _pawn,
      0x6e => _knight,
      0x62 => light ? _lightBishop : _darkBishop,
      0x72 => _rook,
      0x71 => _queen,
      _ => -1,
    };
    if (kind >= 0) counts[(c >= 0x61 ? _kinds : 0) + kind]++;
    file++;
  }
}

/// What a shape rule asks of a game: [state] of some lasting position, or
/// [castling] of how the sides castled.
final class ShapeTest {
  const ShapeTest.state(bool Function(Int8List counts) this.state)
    : castling = null;
  const ShapeTest.castling(bool Function(int castling) this.castling)
    : state = null;

  final bool Function(Int8List counts)? state;
  final bool Function(int castling)? castling;

  bool passes(GameShape shape) =>
      castling != null ? castling!(shape.castling) : shape.anyLasting(state!);
}

/// The pieces typed for `Material` or `Imbalance`: `R vs BN`, `RP v R`,
/// `2R - Q`, `KRPKR`. Each side lists its pieces by letter (`Q R B N P`,
/// and `M` for a bishop or a knight), repeated or after a digit; kings,
/// `+`, commas and spaces mean nothing. Pawns count only when some pawn is
/// typed: `R vs R` is every rook ending, `RP vs R` rook and one pawn
/// against rook.
final class MaterialSpec {
  const MaterialSpec._(this._left, this._right, this._pawns);

  /// [text] read as two sides; null when it does not name them.
  static MaterialSpec? parse(String text) {
    final sides = _sides(text.trim().toUpperCase());
    if (sides == null) return null;
    final left = _side(sides.$1);
    final right = _side(sides.$2);
    if (left == null || right == null) return null;
    return MaterialSpec._(left, right, left[_p] + right[_p] > 0);
  }

  // Queens, rooks, bishops, knights, pawns, minor pieces of either kind.
  static const _q = 0, _r = 1, _b = 2, _n = 3, _p = 4, _m = 5;
  final List<int> _left;
  final List<int> _right;
  final bool _pawns;

  static (String, String)? _sides(String text) {
    final split = _versus.firstMatch(text);
    if (split != null) {
      return (text.substring(0, split.start), text.substring(split.end));
    }
    // Tablebase spelling: `KRPKR` is the pieces after each king.
    final second = text.startsWith('K') ? text.indexOf('K', 1) : -1;
    if (second < 0) return null;
    return (text.substring(0, second), text.substring(second));
  }

  static final _versus = RegExp(r'\s*(?:\bVS?\b\.?|-|:)\s*');

  static List<int>? _side(String text) {
    final counts = List.filled(6, 0);
    var times = 0;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      final digit = int.tryParse(c);
      if (digit != null) {
        times = times * 10 + digit;
        continue;
      }
      final kind = 'QRBNPM'.indexOf(c);
      if (kind >= 0) {
        counts[kind] += times == 0 ? 1 : times;
      } else if (!'K+, '.contains(c)) {
        return null;
      }
      times = 0;
    }
    return times == 0 ? counts : null;
  }

  /// Whether the two sides differ, so that the imbalance says something.
  bool get isImbalance {
    for (var kind = 0; kind < 6; kind++) {
      if (_left[kind] != _right[kind]) return true;
    }
    return false;
  }

  /// Whether the board holds exactly these pieces, either way round.
  bool isBoard(Int8List c) =>
      (_isSide(c, 0, _left) && _isSide(c, _kinds, _right)) ||
      (_isSide(c, 0, _right) && _isSide(c, _kinds, _left));

  bool _isSide(Int8List c, int at, List<int> want) {
    final bishops = c[at + _lightBishop] + c[at + _darkBishop] - want[_b];
    final knights = c[at + _knight] - want[_n];
    return c[at + _queen] == want[_q] &&
        c[at + _rook] == want[_r] &&
        bishops >= 0 &&
        knights >= 0 &&
        bishops + knights == want[_m] &&
        (!_pawns || c[at + _pawn] == want[_p]);
  }

  /// Whether what one side has more of is the left side and what the other
  /// has more of the right, whatever else is on the board.
  bool isDifference(Int8List c) => _differs(c, 1) || _differs(c, -1);

  bool _differs(Int8List c, int way) {
    int more(int kind) => way * (c[kind] - c[_kinds + kind]);
    int typed(int kind) => _left[kind] - _right[kind];
    final bishops = more(_lightBishop) + more(_darkBishop) - typed(_b);
    final knights = more(_knight) - typed(_n);
    final anyMinor = _left[_m] + _right[_m] > 0;
    return more(_queen) == typed(_q) &&
        more(_rook) == typed(_r) &&
        (anyMinor
            ? bishops + knights == typed(_m)
            : bishops == 0 && knights == 0) &&
        (!_pawns || more(_pawn) == typed(_p));
  }
}

/// `Material` values the box suggests: the endings people name.
const materialExamples = [
  'K vs K',
  'R vs R',
  'RP vs R',
  'RR vs RR',
  'Q vs Q',
  'B vs N',
  'B vs B',
  'N vs N',
  'RB vs RN',
  'Q vs R',
  'Q vs RR',
  'R vs M',
];

/// `Imbalance` values the box suggests.
const imbalanceExamples = [
  'R vs M',
  'R vs MM',
  'Q vs RR',
  'Q vs RM',
  'Q vs MMM',
  'B vs N',
  'BB vs BN',
  'M vs PPP',
];

const bishopsOpposite = 'opposite colours';
const bishopsSame = 'same colour';
const bishopChoices = [bishopsOpposite, bishopsSame];

const castlingOpposite = 'opposite sides';
const castlingSame = 'same side';
const castlingBothShort = 'both short';
const castlingBothLong = 'both long';
const castlingChoices = [
  castlingOpposite,
  castlingSame,
  castlingBothShort,
  castlingBothLong,
];

/// The pieces on the whole board: `Material is RP vs R`. Null when [value]
/// names no pieces.
ShapeTest? materialTest(String value) {
  final spec = MaterialSpec.parse(value);
  return spec == null ? null : ShapeTest.state(spec.isBoard);
}

/// What each side has that the other has not: `Imbalance is R vs BN`. Null
/// when [value] names no pieces or the same on both sides.
ShapeTest? imbalanceTest(String value) {
  final spec = MaterialSpec.parse(value);
  return spec == null || !spec.isImbalance
      ? null
      : ShapeTest.state(spec.isDifference);
}

/// One bishop each, on squares of opposite colours or of the same colour.
ShapeTest? bishopsTest(String value) {
  final wanted = value.trim().toLowerCase();
  final bool opposite;
  if (wanted.startsWith('opp')) {
    opposite = true;
  } else if (wanted.startsWith('same')) {
    opposite = false;
  } else {
    return null;
  }
  return ShapeTest.state((c) {
    final whiteLight = c[_lightBishop];
    final blackLight = c[_kinds + _lightBishop];
    return whiteLight + c[_darkBishop] == 1 &&
        blackLight + c[_kinds + _darkBishop] == 1 &&
        (whiteLight != blackLight) == opposite;
  });
}

/// How the two sides castled against each other.
ShapeTest? castlingTest(String value) {
  final wanted = value.trim().toLowerCase();
  bool Function(int white, int black)? test;
  if (wanted.startsWith('opp')) {
    test = (w, b) => w != 0 && b != 0 && w != b;
  } else if (wanted.startsWith('same')) {
    test = (w, b) => w != 0 && w == b;
  } else if (wanted.endsWith('short')) {
    test = (w, b) => w == castledShort && b == castledShort;
  } else if (wanted.endsWith('long')) {
    test = (w, b) => w == castledLong && b == castledLong;
  }
  if (test == null) return null;
  final passes = test;
  return ShapeTest.castling((c) => passes(c & 3, c >> 2 & 3));
}
