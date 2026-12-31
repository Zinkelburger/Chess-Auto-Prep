import 'dart:math' as math;

import 'package:collection/collection.dart' show IterableIntegerExtension;
import 'package:dartchess/dartchess.dart' show NormalMove, Side;

import '../fen.dart';
import '../openings.dart';
import '../pgn/chapter.dart';
import '../pgn/chapter_edit.dart';
import '../pgn/chapter_edits.dart';
import '../pgn/chapter_heading.dart';
import '../pgn/game_text.dart';
import '../pgn/game_tree.dart';
import '../pgn/games_written.dart';
import '../pgn/line_id_pins.dart';
import '../pgn/move_label.dart';
import '../pgn/tree_edit.dart';
import '../uci_move.dart';
import 'draft_lines.dart';
import 'legal_moves.dart';

/// The text of a draft chapter: the heading with `// Draft` in it, then one
/// game per kept line, in the shape of every other chapter file, so its
/// lines can be dragged into the chapter it was made for.
///
/// [rootFen] and [rootMoves] are the source chapter's own root, so every
/// game here starts where that chapter's games do; [prefix] is the way from
/// there to the position the search started at.
///
/// Each line is named after the last position of it [openings] names —
/// `Ruy Lopez: Closed` — so the lines of a draft can be told apart in a
/// list; a line the book has no name for keeps the draft's [name]. Lines
/// that come out with one name add the replies that part them ([partedBy]).
String draftChapterText({
  required String name,
  required Side side,
  required Fen rootFen,
  required List<String> rootMoves,
  required List<MoveNode> prefix,
  required DraftPlan plan,
  required DateTime created,
  required Openings openings,
}) {
  final buffer = StringBuffer(
    draftHeading(
      name: name,
      side: side,
      rootMoves: rootMoves,
      created: created,
    ),
  );
  final taken = <String>{};
  final white = side == Side.white;
  final trees = [
    for (final entry in plan.entries)
      draftTree(entry, rootFen: rootFen, prefix: prefix),
  ];
  final named = [for (final tree in trees) openings.ofMainLine(tree)];
  final family = sharedFamily([for (final opening in named) opening?.name]);
  final events = partedBy([
    for (final opening in named)
      opening == null ? name : withoutFamily(opening.name, family),
  ], trees);
  for (final (index, entry) in plan.entries.indexed) {
    final tree = trees[index];
    final sans = mainlineSans(tree);
    final id = newLineId(sans, index, taken);
    taken.add(id);
    final opening = named[index];
    final tags = [
      PgnTag('Event', events[index]),
      PgnTag('White', white ? 'Me' : 'Training'),
      PgnTag('Black', white ? 'Training' : 'Me'),
      const PgnTag('Result', '*'),
      if (rootFen != Fen.initial) ...[
        PgnTag('FEN', rootFen.value),
        const PgnTag('SetUp', '1'),
      ],
      if (opening != null) PgnTag('ECO', opening.eco),
      PgnTag('LineID', id),
      PgnTag('CumProb', entry.line.reach.toStringAsFixed(4)),
      const PgnTag('Annotator', 'Chess Auto Prep'),
    ];
    buffer
      ..write(writeGameText(tags, tree, terminator: '*', separator: '\n'))
      ..write('\n\n');
  }
  return buffer.toString();
}

/// [names] with the moves that part the lines of one name after it: two
/// lines named `Open Defense` that differ at the fifth move are `Open
/// Defense 5...a6` and `Open Defense 5...c5`. Only the last [partingMoves]
/// are given, those nearest what a line is about, and earlier ones where
/// lines would still share a name. [trees] hold the lines, by their main
/// line, in the same order.
List<String> partedBy(List<String> names, List<GameTree> trees) {
  final groups = <String, List<int>>{};
  for (final (index, name) in names.indexed) {
    groups.putIfAbsent(name, () => []).add(index);
  }
  final parted = [...names];
  for (final MapEntry(key: name, value: group) in groups.entries) {
    if (group.length < 2) continue;
    // The moves that follow each way into the group's lines.
    final next = <String, Set<String>>{};
    void walk(int index, void Function(String way, MoveNode move) visit) {
      var way = '';
      for (final move in trees[index].mainLine) {
        visit(way, move);
        way = '$way ${move.uci}';
      }
    }

    for (final index in group) {
      walk(index, (way, move) => (next[way] ??= {}).add(move.uci));
    }
    final forksOf = <int, List<String>>{};
    for (final index in group) {
      final forks = forksOf[index] = [];
      walk(index, (way, move) {
        if (next[way]!.length < 2) return;
        forks.add('${moveNumberLabel(move, startsLine: true)}${move.san}');
      });
    }
    String shown(int index, int moves) {
      final forks = forksOf[index]!;
      return forks.skip(math.max(0, forks.length - moves)).join(' ');
    }

    final longest = forksOf.values.map((forks) => forks.length).max;
    for (final index in group) {
      if (forksOf[index]!.isEmpty) continue;
      var moves = partingMoves;
      while (moves < longest &&
          group.any(
            (o) => o != index && shown(o, moves) == shown(index, moves),
          )) {
        moves++;
      }
      parted[index] = '$name ${shown(index, moves)}';
    }
  }
  return parted;
}

/// How many of the moves that part same-named lines a name holds, unless it
/// takes more to tell them apart.
const partingMoves = 2;

/// The opening family most of [names] belong to — `Italian Game` of
/// `Italian Game: Two Knights Defense` — when two or more lines, and more
/// than half of those that have a name, share it; null otherwise. A draft
/// is about one opening, and its name on every line only pushes what tells
/// the lines apart out of a narrow list.
String? sharedFamily(List<String?> names) {
  final counts = <String, int>{};
  var all = 0;
  for (final name in names) {
    if (name == null) continue;
    all++;
    final colon = name.indexOf(': ');
    if (colon > 0) {
      counts.update(name.substring(0, colon), (n) => n + 1, ifAbsent: () => 1);
    }
  }
  for (final MapEntry(key: family, value: count) in counts.entries) {
    if (count > 1 && count * 2 > all) return family;
  }
  return null;
}

/// [name] without [family] in front of it: `Two Knights Defense` for
/// `Italian Game: Two Knights Defense`. A name of another family, or the
/// family's own name with nothing after it, is left whole.
String withoutFamily(String name, String? family) =>
    family != null && name.startsWith('$family: ')
    ? name.substring(family.length + 2)
    : name;

/// The `//` heading of a draft chapter [name] for [side], starting after
/// [rootMoves]: a chapter heading with `// Draft` in it, which is what
/// marks a chapter file as a draft. Every draft starts with it, whatever
/// goes under it.
String draftHeading({
  required String name,
  required Side side,
  required List<String> rootMoves,
  required DateTime created,
}) =>
    '// $name\n'
    '// Draft\n'
    '// Color: ${side == Side.white ? 'White' : 'Black'}\n'
    '${rootLine(rootMoves)}'
    '// Created on ${created.toString().split('.').first}\n\n';

/// A new draft with no moves that starts where [source] does. A chapter
/// whose games bring their own `[FEN]` starts somewhere its heading cannot
/// say, so the draft is given one game of no moves from that position; a
/// draft from the start of the game would refuse every line of the chapter.
String emptyDraftText({
  required String name,
  required Chapter source,
  required DateTime created,
}) {
  final root = source.tree.rootFen;
  final heading = readHeading(source.preamble);
  final headingRoot = heading.rootFen;
  final preamble = draftHeading(
    name: name,
    side: source.side,
    rootMoves: headingRoot.position == root.position
        ? heading.rootMoves
        : const [],
    created: created,
  );
  if (headingRoot == root) return preamble;
  final white = source.side == Side.white;
  final tags = [
    const PgnTag('Event', 'Repertoire Line'),
    PgnTag('White', white ? 'Me' : 'Training'),
    PgnTag('Black', white ? 'Training' : 'Me'),
    const PgnTag('Result', '*'),
    PgnTag('FEN', root.value),
    const PgnTag('SetUp', '1'),
  ];
  final game = writeGameText(
    tags,
    GameTree(rootFen: root),
    terminator: '*',
    separator: '\n',
  );
  return '$preamble$game\n';
}

/// [sans], played from [chapter]'s start, added to it as one edit — one
/// undo, and the cursor stays where it is. The moves it already holds are
/// followed and the rest written as the board writes a move ([addMove]),
/// so the chapter comes out as if the line had been played into it. A
/// move that is not legal where it falls, or that cannot be written, is a
/// refusal and nothing changes.
ChapterEdit lineAdded(Chapter chapter, List<String> sans, {String? seed}) {
  var edited = chapter;
  GamesArranged? arranged;
  var at = const NodePath.root();
  for (final san in sans) {
    final move = positionOf(edited.tree.fenAt(at))?.parseSan(san);
    if (move == null) return ChapterEditRefused('$san is not legal there');
    switch (addMove(edited, at: at, uci: move.uci, seed: seed)) {
      case MoveIllegal() || MoveNotWritten():
        return ChapterEditRefused('$san could not be written');
      case MoveRefused(:final reason):
        return ChapterEditRefused(reason);
      case MoveAdded(chapter: final next, :final path, :final written):
        final step = GamesArranged.of(written, before: edited.lines.length);
        arranged = arranged == null
            ? step
            : composedArrangement(arranged, step);
        if (arranged == null) {
          return ChapterEditRefused('$san could not be written');
        }
        edited = next;
        at = path;
    }
  }
  if (arranged == null || identical(edited, chapter)) {
    return const ChapterUnchanged();
  }
  return ChapterEdited(edited, arranged);
}

/// Each of [lines] added to [chapter] as [lineAdded] adds one, all as one
/// edit, and how many were new. One that cannot be added is left out; the
/// edit is refused when none of the new ones could be.
({ChapterEdit edit, int added}) linesAdded(
  Chapter chapter,
  List<List<String>> lines, {
  required String seed,
}) {
  var edited = chapter;
  GamesArranged? arranged;
  var added = 0;
  ChapterEditRefused? refused;
  for (final (at, sans) in lines.indexed) {
    switch (lineAdded(edited, sans, seed: '$seed-$at')) {
      case ChapterUnchanged():
        break;
      case final ChapterEditRefused why:
        refused ??= why;
      case ChapterEdited(chapter: final next, :final games):
        final both = arranged == null
            ? games
            : composedArrangement(arranged, games);
        if (both == null) continue;
        arranged = both;
        edited = next;
        added++;
    }
  }
  return (
    edit: arranged == null
        ? refused ?? const ChapterUnchanged()
        : ChapterEdited(edited, arranged),
    added: added,
  );
}

/// Every decision [chapter] already makes for its side, as
/// [DraftMove.decision] spells one, in both spellings of a castling move.
Set<String> chapterDecisions(Chapter chapter) => {
  for (final MapEntry(key: position, value: moves) in chapterPins(
    chapter,
  ).entries)
    for (final uci in moves) '$position|$uci',
};

/// The moves [chapter] already plays for its side, by the position each is
/// played from (four FEN fields), in both spellings of a castling move:
/// what a search of the chapter plays rather than choosing again.
Map<String, Set<String>> chapterPins(Chapter chapter) {
  final pins = <String, Set<String>>{};
  final ours = chapter.side == Side.white;
  void visit(Fen fen, List<MoveNode> children) {
    for (final child in children) {
      if (fen.whiteToMove == ours) {
        final moves = pins.putIfAbsent(fen.position, () => {})..add(child.uci);
        final standard = standardCastling(child.uci, fen);
        if (standard != null) moves.add(standard);
      }
      visit(child.fen, child.children);
    }
  }

  visit(chapter.tree.rootFen, chapter.tree.children);
  return pins;
}

/// The model's spelling of a castling move the tree spells king-to-rook,
/// or null for any other move: the name [legalMovesOf] gives it, so `e1h1`
/// with a white king on e1 is `e1g1`, and `e1f1` with the rook on f1 is too.
String? standardCastling(String uci, Fen fen) {
  // Only a castle from the e-file has a second name.
  if (!uci.startsWith('e1') && !uci.startsWith('e8')) return null;
  final position = positionOf(fen);
  final move = parseUci(uci);
  if (position == null || move is! NormalMove || !position.isLegal(move)) {
    return null;
  }
  final standard = searchUci(position, move);
  return standard == uci ? null : standard;
}
