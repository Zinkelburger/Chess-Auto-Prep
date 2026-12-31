import '../../chess/fen.dart';
import '../../storage/finds_store.dart';

/// One row of the Traps list: a heading over the lines that share its moves,
/// or a position at the end of one.
sealed class FindRow {
  const FindRow(this.depth);

  /// How many headings stand over it.
  final int depth;
}

final class FindHeading extends FindRow {
  const FindHeading(
    super.depth, {
    required this.id,
    required this.moves,
    required this.count,
    required this.open,
  });

  /// The same heading in the list as it is next shown.
  final String id;

  /// The moves every line under it plays after those of the headings over it,
  /// numbered: `3…c6 4.d4`.
  final String moves;

  /// How many positions are under it.
  final int count;

  /// Whether those are listed.
  final bool open;
}

final class FindEntry extends FindRow {
  const FindEntry(super.depth, this.kept, {required this.from});

  final KeptFind kept;

  /// How many of its line's first moves the headings over it say.
  final int from;
}

/// The most positions listed under one heading without telling them apart by
/// the move their lines part at.
const findsUndivided = 4;

/// The most headings one position stands under.
const findHeadings = 3;

/// [finds] as an outline of their lines: the moves lines share stand once, as
/// a heading, over the positions they lead to. The order is the one given,
/// where the first of a heading's positions comes; what is under a heading in
/// [closed] is left out.
///
/// Lines from other starting positions, or for the other side, share nothing.
List<FindRow> findTree(List<KeptFind> finds, {Set<String> closed = const {}}) {
  final rows = <FindRow>[];
  final starts = _by(
    finds,
    (kept) => '${kept.side.name} ${kept.rootFen.position}',
  );
  for (final MapEntry(key: start, value: lines) in starts.entries) {
    _under(lines, 0, 0, start, closed, rows);
  }
  return rows;
}

/// Adds [lines], which play the same first [from] moves, to [rows].
void _under(
  List<KeptFind> lines,
  int from,
  int depth,
  String id,
  Set<String> closed,
  List<FindRow> rows,
) {
  if (lines.length == 1) {
    return rows.add(FindEntry(depth, lines.single, from: from));
  }
  final parts = _shared(lines);
  var inside = depth;
  if (parts > from) {
    final first = lines.first;
    final heading = '$id ${first.find.sans.sublist(from, parts).join(' ')}';
    final open = !closed.contains(heading);
    rows.add(
      FindHeading(
        depth,
        id: heading,
        moves: lineWords(first.rootFen, first.find.sans, from, parts),
        count: lines.length,
        open: open,
      ),
    );
    if (!open) return;
    id = heading;
    inside = depth + 1;
  }
  if (lines.length <= findsUndivided ||
      inside >= findHeadings ||
      lines.every((kept) => kept.find.keyPly == parts)) {
    return rows.addAll([
      for (final kept in lines) FindEntry(inside, kept, from: parts),
    ]);
  }
  // A mistake stands apart from the lines that go on after it.
  String next(KeptFind kept) =>
      '${kept.find.keyPly == parts} ${kept.find.sans[parts]}';
  for (final part in _by(lines, next).values) {
    _under(part, parts, inside, id, closed, rows);
  }
}

/// How many first moves all of [lines] play before the move each is about.
int _shared(List<KeptFind> lines) {
  final first = lines.first.find.sans;
  var shared = lines
      .map((kept) => kept.find.keyPly)
      .reduce((a, b) => a < b ? a : b);
  for (final kept in lines.skip(1)) {
    var same = 0;
    while (same < shared && kept.find.sans[same] == first[same]) {
      same++;
    }
    shared = same;
  }
  return shared;
}

Map<String, List<KeptFind>> _by(
  List<KeptFind> finds,
  String Function(KeptFind) key,
) {
  final groups = <String, List<KeptFind>>{};
  for (final kept in finds) {
    (groups[key(kept)] ??= []).add(kept);
  }
  return groups;
}

/// The moves of [sans], a line from [root], from ply [from] to ply [to],
/// numbered: `1.e4 e5 2.Nf3`, or `3…c6 4.d4` where Black's comes first.
String lineWords(Fen root, List<String> sans, int from, int to) {
  final words = <String>[];
  for (var ply = from; ply < to; ply++) {
    final half = ply + (root.whiteToMove ? 0 : 1);
    final number = root.fullMove + half ~/ 2;
    words.add(
      half.isEven
          ? '$number.${sans[ply]}'
          : ply == from
          ? '$number…${sans[ply]}'
          : sans[ply],
    );
  }
  return words.join(' ');
}
