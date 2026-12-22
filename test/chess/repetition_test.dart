import 'package:chess_auto_prep/chess/fen.dart';
import 'package:chess_auto_prep/chess/pgn/pgn_reader.dart';
import 'package:chess_auto_prep/chess/repetition.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  PlayedFrom? played(String moves, {String tags = ''}) {
    final tree = readGame('[Event "x"]\n$tags\n$moves *').tree!;
    return repeatableMoves(tree.rootFen, [
      for (final move in tree.mainLine)
        (san: move.san, uci: move.uci, after: move.fen),
    ]);
  }

  test('moves no earlier position returns from are left out', () {
    expect(played(''), isNull);
    expect(played('1. e4 e5'), isNull);
    final all = played('1. Nf3 Nf6 2. Ng1 Ng8')!;
    expect(all.root, Fen.initial);
    expect(all.moves, ['g1f3', 'g8f6', 'f3g1', 'f6g8']);
    final sinceE5 = played('1. e4 e5 2. Nf3 Nc6 3. Ng1')!;
    expect(sinceE5.root.value, contains(' w KQkq - 0 2'));
    expect(sinceE5.moves, ['g1f3', 'b8c6', 'f3g1']);
    // A capture ends it as a pawn move does.
    expect(played('1. e4 d5 2. Nc3 Nf6 3. Nxd5'), isNull);
  });

  test('castling and a ply where nobody moved end it too', () {
    final castled = played('1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. O-O Nf6 5. Re1')!;
    expect(castled.moves, ['g8f6', 'f1e1']);
    expect(played('1. Nf3 Nf6 2. -- Ng8')!.moves, ['f6g8']);
    expect(played('1. Nf3 --'), isNull);
  });

  test('a game set up partway starts from its own position', () {
    const fen = '4k3/8/8/8/8/8/8/R3K3 w - - 7 40';
    final moves = played('40. Ra2 Ke7', tags: '[SetUp "1"]\n[FEN "$fen"]\n')!;
    expect(moves.root, const Fen(fen));
    expect(moves.moves, ['a1a2', 'e8e7']);
  });
}
