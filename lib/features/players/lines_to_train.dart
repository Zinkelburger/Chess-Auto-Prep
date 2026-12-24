import 'dart:math' as math;

import 'package:dartchess/dartchess.dart' show Side;

import '../../chess/training/training_line.dart';
import 'likely_lines.dart';
import 'their_games.dart';

/// How many lines of the book are trained for one opponent: a sitting for
/// the evening before a game.
const linesTrained = 20;

/// The lines of [book] to go over before playing the person of [games] as
/// [side]: those through the [likely] ways into it, at most [most].
///
/// Where there are more, every way gets one and the rest are shared by how
/// likely each way is; inside a way the same is done at every fork, by how
/// often they played each reply and evenly where they never had the choice.
/// So the first lines taken are the main lines of what they play, not twenty
/// ends of one variation. A line that ends on a move of theirs is one of them.
/// Of a reply the book does not have, one line that goes as far as the
/// position before it, unless another way takes the lines that do.
///
/// Example: two ways, 60% and 20%, with 100 lines each and room for ten:
/// seven lines of the first, three of the second.
List<TrainingLine> linesToTrain(
  LikelyLines likely,
  TheirGames games,
  List<TrainingLine> book, {
  required Side side,
  int most = linesTrained,
}) {
  final ways = <_Way>[];
  final taken = <TrainingLine>{};
  void take(Set<String> positions, double chance, {required bool one}) {
    final lines = [
      for (final line in book)
        // The same positions come up in the lines of the other colour.
        if (line.side == side)
          if (_plyAt(line, positions) case final ply?) (line, ply),
    ];
    if (one && lines.any((through) => taken.contains(through.$1))) return;
    lines.removeWhere((through) => !taken.add(through.$1));
    ways.add((
      lines: lines,
      chance: chance,
      most: one ? math.min(1, lines.length) : lines.length,
    ));
  }

  for (final way in likely.lines) {
    if (way.takenUp.isNotEmpty) take(way.takenUp, way.chance, one: false);
  }
  for (final way in likely.lines) {
    if (_before(way) case final at?) take({at}, way.chance, one: true);
  }
  final quotas = _shared(
    most,
    [for (final way in ways) way.chance],
    [for (final way in ways) way.most],
    eachFirst: true,
  );
  return [
    for (final (i, way) in ways.indexed) ..._pick(way.lines, quotas[i], games),
  ];
}

/// Lines to go over for one way, how likely it is, and how many of them at
/// most.
typedef _Way = ({List<_Onward> lines, double chance, int most});

/// The last ply at which [line] is at one of [positions]; null when it never
/// is.
int? _plyAt(TrainingLine line, Set<String> positions) {
  for (var ply = line.moves.length; ply >= 0; ply--) {
    if (positions.any(line.fenBefore(ply).isAt)) return ply;
  }
  return null;
}

/// Whether the book has any line to go over for [likely].
bool anythingToTrain(LikelyLines likely) =>
    likely.lines.any((way) => way.takenUp.isNotEmpty || _before(way) != null);

/// Where the book was last when [way] left it for a reply it does not have;
/// null where it never was, or only at the first move.
String? _before(LikelyLine way) =>
    way.takenUp.isNotEmpty || way.gaps.firstOrNull?.place == null
    ? null
    : way.gaps.first.before.position;

/// A line and how many of its moves are behind the fork being looked at.
typedef _Onward = (TrainingLine, int);

Iterable<TrainingLine> _pick(List<_Onward> lines, int most, TheirGames games) {
  if (most == 0) return const [];
  if (lines.length <= most) return [for (final (line, _) in lines) line];
  final forks = <String, List<_Onward>>{};
  for (final (line, ply) in lines) {
    final ends = ply == line.moves.length;
    (forks[ends ? '' : line.moves[ply].uci] ??= []).add((
      line,
      ends ? ply : ply + 1,
    ));
  }
  // The same moves in every line that is left: any of them will do.
  if (forks.length == 1 && forks.containsKey('')) {
    return [for (final (line, _) in lines.take(most)) line];
  }
  final (first, at) = lines.first;
  final played = forks.length == 1 || first.moverAt(at) == first.side
      ? const <String, int>{}
      : games.movesAt(first.fenBefore(at));
  final quotas = _shared(
    most,
    [for (final uci in forks.keys) 1.0 + (played[uci] ?? 0)],
    [for (final onward in forks.values) onward.length],
  );
  return [
    for (final (i, onward) in forks.values.indexed)
      ..._pick(onward, quotas[i], games),
  ];
}

/// [most] shared out by [weights], none getting more than its size: one at a
/// time to whoever has least for their weight. With [eachFirst] everyone gets
/// one before anyone gets two.
List<int> _shared(
  int most,
  List<double> weights,
  List<int> sizes, {
  bool eachFirst = false,
}) {
  final shares = List.filled(weights.length, 0);
  double claim(int i) => eachFirst && shares[i] == 0
      ? 1e9 + weights[i]
      : weights[i] / (shares[i] + 1);
  for (var left = most; left > 0; left--) {
    int? next;
    for (var i = 0; i < weights.length; i++) {
      if (shares[i] == sizes[i]) continue;
      if (next == null || claim(i) > claim(next)) next = i;
    }
    if (next == null) break;
    shares[next]++;
  }
  return shares;
}
