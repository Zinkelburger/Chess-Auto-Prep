import 'package:dartchess/dartchess.dart' show Side;

import 'chapter.dart';
import 'chapter_edit.dart';
import 'chapter_heading.dart';
import 'game_text.dart';
import 'game_tree.dart';
import 'games_written.dart';
import 'rewrite_gate.dart';
import 'tree_edit.dart';

/// Editing a chapter's lines as lines: what a line is called, whether it is
/// in the file at all, and which side the whole chapter is for.
///
/// A line is one game of the chapter file, so these are edits to whole games
/// — or, for the playing side, to the `//` heading above them. The edits to
/// the shape of the moves are in `branch_edits.dart`.

/// [chapter] with the line at [game] called [name].
///
/// A line's name is its `[Event]` tag, so this writes one header of one game
/// and nothing else; every other game of the file keeps its bytes.
ChapterEdit renamedLine(
  Chapter chapter, {
  required int game,
  required String name,
}) {
  if (game < 0 || game >= chapter.lines.length) {
    return const ChapterUnchanged();
  }
  final line = chapter.lines[game];
  if (tagValue(line.tags, 'Event') == name) return const ChapterUnchanged();
  // A game that was not read whole keeps its bytes, and its name is in them.
  final tree = line.isWhole ? line.tree : null;
  if (tree == null) return const ChapterEditRefused(lineNotWholeReason);
  final tags = _named(line.tags, name);
  if (tags == null) {
    return const ChapterEditRefused('that line has no name to change');
  }
  return gameRewritten(chapter, game, rewritten(line, tree, tags: tags));
}

/// [chapter] played from [side], which is also the side the board faces.
ChapterEdit sideSet(Chapter chapter, Side side) {
  if (chapter.side == side) return const ChapterUnchanged();
  return ChapterEdited(
    withSide(chapter, side),
    GamesArranged(
      order: [for (var index = 0; index < chapter.lines.length; index++) index],
      before: chapter.lines.length,
      heading: true,
    ),
  );
}

/// The moves [chapter] starts after, from the initial position: what its
/// `// Root:` line says, or where its games start; null for games that start
/// from a position no moves are known to.
List<String>? startMoves(Chapter chapter) {
  final heading = readHeading(chapter.preamble);
  if (movesToRoot(heading, chapter.tree.rootFen) == null) return null;
  return heading.rootMoves;
}

/// Where the move [chapter] starts after stands in its tree: the root, but for
/// one whose games are written from further back than it starts.
NodePath startPath(Chapter chapter) {
  if (chapter.game != null) return const NodePath.root();
  final heading = readHeading(chapter.preamble);
  final before = movesToRoot(heading, chapter.tree.rootFen);
  if (before == null) return const NodePath.root();
  return pathOfSans(
        chapter.tree,
        heading.rootMoves.skip(before.length).toList(),
      ) ??
      const NodePath.root();
}

/// [chapter] starting after [moves]: its `// Root:` line, which is where it
/// opens and what the lists say of it. Its games stay as they are, so a
/// chapter with lines starts somewhere they go through.
ChapterEdit startSet(Chapter chapter, List<String> moves) {
  final heading = readHeading(chapter.preamble);
  if (heading.rootMoves.join(' ') == moves.join(' ')) {
    return const ChapterUnchanged();
  }
  final wanted = ChapterHeading(rootMoves: moves);
  if (!chapter.tree.isEmpty) {
    final before = movesToRoot(wanted, chapter.tree.rootFen);
    if (before == null ||
        pathOfSans(chapter.tree, moves.skip(before.length).toList()) == null) {
      return const ChapterEditRefused('no line of this chapter goes there');
    }
  }
  return ChapterEdited(
    Chapter(
      name: chapter.name,
      side: chapter.side,
      preamble: preambleWithRoot(chapter.preamble, moves),
      lines: chapter.lines,
      tree: chapter.tree.isEmpty && chapter.lines.isEmpty
          ? GameTree(rootFen: wanted.rootFen)
          : chapter.tree,
    ),
    GamesArranged(
      order: [for (var index = 0; index < chapter.lines.length; index++) index],
      before: chapter.lines.length,
      heading: true,
    ),
  );
}

/// [tags] with the first `[Event]` tag holding [name], or null when there is
/// no such tag to change.
///
/// The tag is written in the standard form rather than the file's, because
/// its value is new; the rest of the header keeps the bytes it had.
List<PgnHeader>? _named(List<PgnHeader> tags, String name) {
  final at = tags.indexWhere((line) => line is PgnTag && line.key == 'Event');
  if (at < 0) return null;
  final was = tags[at] as PgnTag;
  final out = [...tags];
  out[at] = PgnTag('Event', name, trailer: was.trailer);
  return List.unmodifiable(out);
}
