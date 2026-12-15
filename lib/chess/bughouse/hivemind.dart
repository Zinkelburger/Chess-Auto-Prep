import 'dart:math' as math;

import '../generation/eval.dart' show centipawnsForChance;
import 'table.dart';

/// Hivemind 3's protocol as the Bughouse mode reads it: one search plays
/// for a whole team on both boards, and every move it names is a joint
/// action, `(e2e4,pass)`, board 1's half first. `pass` is no move on that
/// board: the team is not on move there, or would rather wait.
///
/// Its search lines carry `multipv`, `depth`, `nodes`, a score from the
/// searched team's side and a line of joint actions:
/// `info depth 5 multipv 1 score cp 35 nodes 348 … pv (e2e4,pass) (g8f6,d2d4)`.
/// Line 1 is the action `bestmove` would play; the rest follow by visits.
/// The whole set of lines is printed again every report interval.

/// One joint action: the move on each board as UCI, null where it passes.
typedef JointAction = ({String? one, String? two});

extension JointHalves on JointAction {
  /// The half on [board].
  String? on(BoardNumber board) => board == BoardNumber.one ? one : two;
}

/// `(e2e4,pass)` read; null when [token] is not a joint action.
JointAction? parseJointAction(String token) {
  final match = _joint.firstMatch(token);
  if (match == null) return null;
  String? half(String text) => text == 'pass' ? null : text;
  return (one: half(match[1]!), two: half(match[2]!));
}

final _joint = RegExp(r'^\(([^,()\s]+),([^,()\s]+)\)$');

/// What `bestmove` said: the action to play, or that the engine holds the
/// game over (`bestmove (none)`: a board is mated, drawn, or nobody can
/// move). Null when the line is not a joint `bestmove` at all.
sealed class JointBest {
  const JointBest();
}

final class JointPlay extends JointBest {
  const JointPlay(this.action);

  final JointAction action;
}

final class JointOver extends JointBest {
  const JointOver();
}

JointBest? parseJointBestMove(String line) {
  final words = line.trim().split(RegExp(r'\s+'));
  if (words.length < 2 || words.first != 'bestmove') return null;
  if (words[1] == '(none)') return const JointOver();
  final action = parseJointAction(words[1]);
  return action == null ? null : JointPlay(action);
}

/// One search line: its rank, how deep and how big the search was, the
/// score from the searched team's side (centipawns as Hivemind maps its
/// value, or moves to mate) and its joint actions.
typedef JointLine = ({
  int rank,
  int depth,
  int nodes,
  int? cp,
  int? mate,
  List<JointAction> pv,
});

/// A search line read; null when [line] is not one with a scored line.
JointLine? parseJointInfo(String line) {
  if (!line.startsWith('info ')) return null;
  final words = line.trim().split(RegExp(r'\s+'));
  int? number(String key) {
    final at = words.indexOf(key);
    return at < 0 || at + 1 >= words.length
        ? null
        : int.tryParse(words[at + 1]);
  }

  final pvAt = words.indexOf('pv');
  final scoreAt = words.indexOf('score');
  if (pvAt < 0 || scoreAt < 0 || scoreAt + 2 >= words.length) return null;
  final kind = words[scoreAt + 1];
  final value = int.tryParse(words[scoreAt + 2]);
  if (value == null || (kind != 'cp' && kind != 'mate')) return null;
  final pv = <JointAction>[];
  for (final token in words.skip(pvAt + 1)) {
    final action = parseJointAction(token);
    if (action == null) break;
    pv.add(action);
  }
  if (pv.isEmpty) return null;
  return (
    rank: number('multipv') ?? 1,
    depth: number('depth') ?? 0,
    nodes: number('nodes') ?? 0,
    cp: kind == 'cp' ? value : null,
    mate: kind == 'mate' ? value : null,
    pv: List.unmodifiable(pv),
  );
}

/// What a search shows at a moment: its lines in rank order and its size.
typedef HivemindReport = ({List<JointLine> lines, int nodes, int depth});

/// Reads a search's lines as they come. Each report interval prints the
/// whole set again from line 1; until the new set is complete its later
/// lines are the previous set's, so a row never blinks out.
final class HivemindReader {
  final _lines = <int, JointLine>{};
  int _nodes = 0;
  int _depth = 0;

  /// Takes [line]; whether what the search shows changed.
  bool read(String line) {
    final joint = parseJointInfo(line);
    if (joint == null) return false;
    if (joint.rank == 1) {
      _nodes = math.max(_nodes, joint.nodes);
      _depth = joint.depth;
    }
    _lines[joint.rank] = joint;
    return true;
  }

  HivemindReport get report {
    final ranks = _lines.keys.toList()..sort();
    return (
      lines: List.unmodifiable([for (final rank in ranks) _lines[rank]!]),
      nodes: _nodes,
      depth: _depth,
    );
  }
}

/// The searched team's chance of winning, 0 to 1, from a centipawn score
/// as Hivemind prints it: it maps its value q in −1…1 to `180·tan(1.56·q)`
/// centipawns, so q = atan(cp / 180) / 1.56 and the chance is (1 + q) / 2.
double winningChance(int cp) =>
    ((1 + math.atan(cp / 180) / 1.56) / 2).clamp(0.0, 1.0);

/// A score from A + B's side — White on board 1, Black on board 2 — as a
/// chance of winning, 0 to 1, or moves to mate (+ when A + B mate); empty
/// when there is none.
final class TableScore {
  const TableScore({this.chance, this.mate});

  /// A score read from [team]'s side, as a search for that team prints it.
  factory TableScore.forTeam({int? cp, int? mate, required Team team}) {
    if (mate != null) return TableScore(mate: team == Team.ab ? mate : -mate);
    if (cp == null) return const TableScore();
    final chance = winningChance(cp);
    return TableScore(chance: team == Team.ab ? chance : 1 - chance);
  }

  /// Several searches of one table, one per team on move, as one score: a
  /// mate any of them proves (of two, the quicker), else the mean of their
  /// chances. Empty when none holds anything.
  factory TableScore.combined(Iterable<TableScore> scores) {
    final mates = [for (final score in scores) ?score.mate]
      ..sort((a, b) => a.abs().compareTo(b.abs()));
    if (mates.isNotEmpty) return TableScore(mate: mates.first);
    final chances = [for (final score in scores) ?score.chance];
    if (chances.isEmpty) return const TableScore();
    return TableScore(chance: chances.reduce((a, b) => a + b) / chances.length);
  }

  final double? chance;
  final int? mate;

  bool get isEmpty => chance == null && mate == null;

  /// [team]'s chance: a mate counts as all or nothing.
  double? chanceFor(Team team) {
    final forAb = switch ((chance, mate)) {
      (_, final int mate) => mate > 0 ? 1.0 : 0.0,
      (final double chance, _) => chance,
      _ => null,
    };
    if (forAb == null) return null;
    return team == Team.ab ? forAb : 1 - forAb;
  }

  /// `+1.33`, `#3`, `#-2`, or `—` when there is nothing. The pawns are the
  /// ones Lichess gives the same chance: Hivemind's own centipawns are not
  /// pawns.
  String get text => switch ((chance, mate)) {
    (_, final int mate) => mate >= 0 ? '#$mate' : '#-${-mate}',
    (final double chance, _) => _pawns(centipawnsForChance(chance)),
    _ => '—',
  };

  static String _pawns(int cp) =>
      '${cp < 0 ? '' : '+'}${(cp / 100).toStringAsFixed(2)}';

  @override
  bool operator ==(Object other) =>
      other is TableScore && other.chance == chance && other.mate == mate;

  @override
  int get hashCode => Object.hash(chance, mate);

  @override
  String toString() => text;
}

/// What each seat's clock reads.
final class TableClocks {
  const TableClocks({
    required this.a,
    required this.b,
    required this.c,
    required this.d,
  });

  /// Every clock at [time]: what is sent when the table has no clocks.
  const TableClocks.level(Duration time)
    : this(a: time, b: time, c: time, d: time);

  final Duration a;
  final Duration b;
  final Duration c;
  final Duration d;

  /// How far [team] is ahead on time as Hivemind and the arena count it,
  /// in milliseconds: its player on board 1 against the same colour on
  /// board 2, A against D for A + B, C against B for C + D.
  int leadMs(Team team) => team == Team.ab
      ? a.inMilliseconds - d.inMilliseconds
      : c.inMilliseconds - b.inMilliseconds;

  @override
  bool operator ==(Object other) =>
      other is TableClocks &&
      other.a == a &&
      other.b == b &&
      other.c == c &&
      other.d == d;

  @override
  int get hashCode => Object.hash(a, b, c, d);

  @override
  String toString() =>
      [a, b, c, d].map((clock) => clock.inMilliseconds).join(',');
}

/// Hivemind's `Team` value for [team]: `white` is White on board 1 and
/// Black on board 2, which is A + B.
String teamOption(Team team) => team == Team.ab ? 'white' : 'black';

/// One of a board's rows from a team's search: the move — null when the
/// team would wait on that board — the line's score from the team's side,
/// and that board's moves along the line.
typedef BoardRow = ({String? move, int? cp, int? mate, List<String> pv});

/// [report]'s rows for [board], at most [count]: each distinct first move
/// there in rank order, the line the engine would play first. With
/// [decision], the action `bestmove` chose leads, whatever the last report
/// ranked first.
List<BoardRow> boardRows(
  HivemindReport report,
  BoardNumber board, {
  JointAction? decision,
  int count = 3,
}) {
  final lines = [...report.lines];
  if (decision != null) {
    final at = lines.indexWhere(
      (line) =>
          line.pv.first.one == decision.one &&
          line.pv.first.two == decision.two,
    );
    if (at > 0) lines.insert(0, lines.removeAt(at));
  }
  final rows = <BoardRow>[];
  final seen = <String?>{};
  for (final line in lines) {
    if (rows.length >= count) break;
    final move = line.pv.first.on(board);
    if (!seen.add(move)) continue;
    rows.add((
      move: move,
      cp: line.cp,
      mate: line.mate,
      pv: [for (final action in line.pv) ?action.on(board)],
    ));
  }
  return rows;
}

/// How far each of [chances] falls behind the first, 0 to 1, for the
/// width of its arrow: the lost chance of winning, as lila thins an engine
/// arrow by half the difference in its −1…1 winning chances. A row without
/// a chance is 1, beyond any arrow; the first is 0.
List<double> rowShifts(List<double?> chances) {
  final best =
      chances.firstOrNull ??
      chances.nonNulls.fold<double?>(
        null,
        (best, c) => best == null || c > best ? c : best,
      );
  return [
    for (final (i, chance) in chances.indexed)
      i == 0
          ? 0
          : chance == null || best == null
          ? 1
          : (best - chance).clamp(0.0, 1.0),
  ];
}
