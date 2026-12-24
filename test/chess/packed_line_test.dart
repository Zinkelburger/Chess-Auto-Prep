// The position search over packed moves against playing every game through
// with dartchess: the same games, at the same ply, going on the same way.
import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/packed_line.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/props.dart';

/// A line played through: its moves and the position before each, and last
/// the one it ended in.
final class Played {
  Played(this.moves) : fens = [Fen.initial] {
    Position at = Chess.initial;
    for (final move in moves) {
      at = at.play(move);
      fens.add(fenOf(at));
    }
  }

  factory Played.sans(String line) {
    Position at = Chess.initial;
    final moves = <Move>[];
    for (final token in line.split(' ')) {
      if (token.endsWith('.')) continue;
      final move = at.parseSan(token)!;
      moves.add(move);
      at = at.play(move);
    }
    return Played(moves);
  }

  final List<Move> moves;
  final List<Fen> fens;
  late final packed = packLine(moves);

  /// Where the line first is at [fen] and what it plays there, asked of
  /// every position in turn.
  (int, String?) plainly(Fen fen) {
    final wanted = fen.position;
    final ply = fens.indexWhere((at) => at.isAt(wanted));
    return (ply, ply < 0 || ply == moves.length ? null : moves[ply].uci);
  }

  /// The same from the packed line.
  (int, String?) found(PositionFinder finder) {
    final bytes = packed.moves;
    final ply = finder.couldReach(packed.pieces)
        ? finder.find(bytes, 0, bytes.length)
        : -1;
    final next = ply < 0 ? PackedMove.none : finder.next;
    return (ply, next == PackedMove.none ? null : next.uci);
  }

  @override
  String toString() => moves.map((move) => move.uci).join(' ');
}

/// Any legal move, the rare kinds first when there are any: castling, taking
/// en passant, promoting, a pawn going two squares.
Move? _anyMove(Rand r, Position at) {
  final all = <NormalMove>[];
  final rare = <NormalMove>[];
  for (final MapEntry(key: from, value: tos) in at.legalMoves.entries) {
    final role = at.board.roleAt(from)!;
    for (final to in tos.squares) {
      final promotes =
          role == Role.pawn &&
          (to.rank == Rank.first || to.rank == Rank.eighth);
      final move = NormalMove(
        from: from,
        to: to,
        promotion: promotes
            ? r.pick(const [Role.queen, Role.rook, Role.bishop, Role.knight])
            : null,
      );
      all.add(move);
      final castles =
          role == Role.king && at.board.pieceAt(to)?.color == at.turn;
      final enPassant = role == Role.pawn && to == at.epSquare;
      final double = role == Role.pawn && (to - from).abs() == 16;
      if (promotes || castles || enPassant || double) rare.add(move);
    }
  }
  if (all.isEmpty) return null;
  return rare.isNotEmpty && r.chance(45) ? r.pick(rare) : r.pick(all);
}

final _games = listOf(
  Generator<Played>(
    (r) {
      final moves = <Move>[];
      Position at = Chess.initial;
      for (var ply = r.between(1, 240); ply > 0; ply--) {
        final move = _anyMove(r, at);
        if (move == null) break;
        moves.add(move);
        at = at.play(move);
      }
      return Played(moves);
    },
    shrinker: (game) sync* {
      for (final length in [game.moves.length ~/ 2, game.moves.length - 1]) {
        if (length > 0) yield Played(game.moves.sublist(0, length));
      }
    },
  ),
  min: 1,
);

/// [fen] with one of the things that make it another position changed.
Fen _other(Rand r, Fen fen) {
  final fields = fen.value.split(' ');
  switch (r.nextInt(3)) {
    case 0:
      fields[2] = r.pick(const ['-', 'KQkq', 'K', 'kq', 'Qk']);
    case 1:
      fields[3] = r.pick(const ['-', 'e3', 'd6', 'a6', 'h3']);
    default:
      fields[1] = fields[1] == 'w' ? 'b' : 'w';
  }
  return Fen(fields.join(' '));
}

void main() {
  forAll(
    'a packed line is where the game played through is, at the same ply',
    _games,
    (games) {
      final r = Rand(games.first.moves.length + games.length);
      for (var i = 0; i < 25; i++) {
        final from = r.pick(games);
        var fen = r.pick(from.fens);
        if (r.chance(30)) fen = _other(r, fen);
        final finder = PositionFinder.of(fen);
        // Rights the board does not allow make no position to look for.
        if (finder == null) continue;
        final setup = Chess.fromSetup(Setup.parseFen(fen.value));
        for (final game in games) {
          expect(
            game.found(finder),
            game.plainly(fenOf(setup)),
            reason: '${fen.value}\nin $game',
          );
        }
      }
    },
    runs: 300,
  );

  void reaches(String line, String target, int ply, String? next) {
    final finder = PositionFinder.of(Played.sans(target).fens.last)!;
    expect(Played.sans(line).found(finder), (ply, next));
  }

  test('another move order is the same position', () {
    reaches(
      '1. c4 e6 2. Nc3 d5 3. d4 Nf6 4. Nf3 Be7',
      '1. d4 Nf6 2. c4 e6 3. Nf3 d5 4. Nc3',
      7,
      'f8e7',
    );
  });

  test('a position reached twice is found where it was first', () {
    reaches('1. Nf3 Nf6 2. Ng1 Ng8 3. Nf3 d5', '1. Nf3', 1, 'g8f6');
  });

  test('a line that ends there plays nothing', () {
    reaches('1. e4 e5', '1. e4 e5', 2, null);
  });

  test('castling rights lost make another position', () {
    const moved = '1. e4 e5 2. Ke2 Ke7 3. Ke1 Ke8 4. Nf3';
    reaches(moved, '1. e4 e5 2. Nf3', -1, null);
    // A rook taken at home takes its king's right with it.
    const taken =
        '1. g3 b6 2. Bg2 Nc6 3. Bxc6 Bb7 4. Bxb7 e6 5. Bxa8 Qxa8 6. Nf3 h6';
    reaches(taken, taken, 12, null);
    expect(Played.sans(taken).fens.last.value, contains(' KQk '));
  });

  test('a pawn that can be taken en passant makes another position', () {
    const now = '1. e4 a6 2. e5 d5';
    expect(Played.sans(now).fens.last.value, contains(' d6 '));
    reaches(now, now, 4, null);
    final finder = PositionFinder.of(
      Fen(Played.sans(now).fens.last.value.replaceFirst(' d6 ', ' - ')),
    )!;
    expect(Played.sans(now).found(finder).$1, -1);
    // Nobody can take on e3, so a FEN that says so is the same position.
    final e4 = PositionFinder.of(
      const Fen('rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1'),
    )!;
    expect(Played.sans('1. e4 e5').found(e4), (1, 'e7e5'));
  });

  test('castling, promoting and taking en passant are read back', () {
    reaches(
      '1. e4 d5 2. e5 f5 3. exf6 Nc6 4. fxg7 Be6 5. gxh8=N Qd7 6. Nf3 O-O-O '
          '7. Be2 Nf6 8. O-O Ne5',
      '1. e4 d5 2. e5 f5 3. exf6 Nc6 4. fxg7 Be6 5. gxh8=N Qd7 6. Nf3',
      11,
      'e8a8',
    );
  });

  test('a FEN no game can be at finds nothing to look for', () {
    expect(PositionFinder.of(const Fen('8/8/8/8/8/8/8/8 w - - 0 1')), isNull);
    expect(PositionFinder.of(const Fen('not a position')), isNull);
  });
}
