import 'fen.dart';
import 'pgn/tree_edit.dart' show nullMoveSan;

/// How a position came about: the [moves] played from [root], as UCI.
typedef PlayedFrom = ({Fen root, List<String> moves});

/// One move of a line and the position after it.
typedef HistoryMove = ({String san, String uci, Fen after});

/// The end of [line], played from [start], as far back as a position in it
/// could still come up again, which is all an engine needs to see a
/// repetition coming; null when nothing before the last position can.
///
/// It stops at the last capture, pawn move or castling, after which no
/// earlier position returns, and at a ply where nobody moved, which UCI
/// has no word for. So two move orders that meet at a pawn move have the
/// same history from there on.
PlayedFrom? repeatableMoves(Fen start, List<HistoryMove> line) {
  var from = line.length;
  while (from > 0 && _repeatable(line[from - 1])) {
    from--;
  }
  if (from == line.length) return null;
  return (
    root: from == 0 ? start : line[from - 1].after,
    moves: [for (final move in line.skip(from)) move.uci],
  );
}

bool _repeatable(HistoryMove move) =>
    move.after.halfMoves > 0 &&
    move.san != nullMoveSan &&
    !move.san.startsWith('O-O');
