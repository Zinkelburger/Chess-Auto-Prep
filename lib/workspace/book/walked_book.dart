import '../../chess/fen.dart';
import '../../chess/generation/legal_moves.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/tree_edit.dart';
import '../../chess/repertoire_index.dart';
import '../../storage/chapter_files.dart';
import 'repertoire_tree.dart' show TreePlace;

/// Every move there is at [fen].
List<MoveNode> everyMove(Fen fen) {
  final position = positionOf(fen);
  return [
    if (position != null)
      for (final named in legalMovesOf(position)) ?moveNode(fen, named.move),
  ];
}

/// The chapters of one side the player's book holds, looked up by position
/// for the gap walk: the open chapter apart, whose moves come first, and the
/// rest, its own repertoire's before any other's.
final class WalkedBook {
  const WalkedBook({this.open, this.others = const []});

  final RepertoireIndex? open;
  final List<(ChapterRef, RepertoireIndex)> others;

  /// The moves of ours at [position]: the open chapter's where it has any
  /// ([own]), else those of every other chapter, most lines first.
  ({List<IndexedMove> moves, bool own}) movesAt(String position) {
    final own = open?.playedAt(position);
    if (own != null && own.isNotEmpty) {
      return (moves: own.values.toList(), own: true);
    }
    final found = <String, IndexedMove>{};
    for (final (_, index) in others) {
      final here = index.playedAt(position);
      if (here == null) continue;
      for (final MapEntry(key: uci, value: move) in here.entries) {
        final known = found[uci];
        if (known == null || move.lines > known.lines) found[uci] = move;
      }
    }
    final moves = found.values.toList();
    if (moves.length > 1) moves.sort((a, b) => b.lines.compareTo(a.lines));
    return (moves: moves, own: false);
  }

  /// Whether a line comes to [position], if only to stop there.
  bool holds(String position) =>
      open?.movesAt(position) != null ||
      others.any((chapter) => chapter.$2.movesAt(position) != null);

  /// Those of [choices], every move of ours at a position where no line has
  /// one ([movesAt]), that come to a line by another order of moves: with one,
  /// the position is answered all the same.
  List<MoveNode> comingBack(List<MoveNode> choices) => [
    for (final node in choices)
      if (holds(node.fen.position)) node,
  ];

  /// Whether a line of the open chapter comes to [position].
  bool opens(String position) => open?.movesAt(position) != null;

  /// The moves of the open chapter that first come to [position], none where
  /// it starts there; null when no line of it does.
  List<String>? sansInOpen(String position) =>
      opens(position) ? open!.into(position)?.sans ?? const [] : null;

  bool answers(String position) =>
      _has(open, position) || answeredBy(position) != null;

  /// The first other chapter with a move of ours at [position].
  ChapterRef? answeredBy(String position) {
    for (final (ref, index) in others) {
      if (_has(index, position)) return ref;
    }
    return null;
  }

  bool answersInOpen(String position) => _has(open, position);

  static bool _has(RepertoireIndex? index, String position) =>
      index?.playedAt(position)?.isNotEmpty ?? false;

  /// Where in another chapter [position] can be read; null when none comes
  /// to it.
  TreePlace? placeOf(String position) {
    for (final (ref, index) in others) {
      if (index.movesAt(position) == null) continue;
      return TreePlace(ref, index.into(position)?.sans ?? const []);
    }
    return null;
  }
}
