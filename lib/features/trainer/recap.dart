import '../../chess/pgn/game_tree.dart' show MoveNode;
import '../../chess/training/schedule.dart';
import '../../chess/training/training_line.dart';

/// A move of a sitting the user did not know: [played] is what they tried, or
/// null when they asked for a hint.
typedef MissedMove = ({TrainingLine line, int ply, MoveNode? played});

/// What a sitting came to: the lines done, how many of them went without a
/// mistake, and the moves missed.
final class SittingRecap {
  Set<LineKey> _done = {};
  Set<LineKey> _missedIn = {};
  final _misses = <(String, String), MissedMove>{};

  /// The lines done, each once however often it came round.
  int get lines => _done.length;

  /// Those of them that never went with a mistake.
  int get clean => _done.difference(_missedIn).length;

  /// The moves missed, in the order they first were, each once whatever
  /// lines it was missed in.
  List<MissedMove> get misses => _misses.values.toList();

  void missed(TrainingLine line, int ply, MoveNode? played) {
    final move = (line.fenBefore(ply).position, line.moves[ply].fen.position);
    final before = _misses[move];
    _misses[move] = (line: line, ply: ply, played: played ?? before?.played);
  }

  void done(LineKey line, {required bool clean}) {
    _done.add(line);
    if (!clean) _missedIn.add(line);
  }

  /// The lines' files went elsewhere: the same lines, under their new keys.
  void relocated(LineKey Function(LineKey key) after) {
    _done = _done.map(after).toSet();
    _missedIn = _missedIn.map(after).toSet();
  }
}
