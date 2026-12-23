import 'package:collection/collection.dart';

import 'board_shapes.dart';
import 'chapter.dart';
import 'chapter_edit.dart';
import 'chapter_edits.dart' show holdsOnlyIntroduction, withIntroductionGame;
import 'chapter_line.dart';
import 'comment_text.dart';
import 'game_tree.dart';
import 'games_written.dart';
import 'rewrite_gate.dart';
import 'tree_edit.dart';

/// Commenting a chapter: pure functions from one [Chapter] to the next.
///
/// A move is shared by every game that plays through it, so where the words
/// go is a decision, not a detail; [setComment] says which one.

sealed class CommentResult {
  const CommentResult();
}

/// The comment is in the chapter. [chapter] is the same object when the
/// words would have left the file exactly as it was.
final class CommentWritten extends CommentResult {
  const CommentWritten(this.chapter, {required this.written});

  final Chapter chapter;

  /// The games this edit wrote; a move several games play with the same
  /// note is written into all of them.
  final GamesWritten written;
}

/// Nothing was changed. The screen has to say so: an edit that silently
/// does nothing reads as a lost one.
sealed class CommentRefused extends CommentResult {
  const CommentRefused();
}

/// The comment belongs to a game reading could not finish, so writing that
/// game again would delete the moves reading dropped.
final class GameNotWhole extends CommentRefused {
  const GameNotWhole();
}

/// The words themselves cannot go into a PGN file. [reason] is one plain
/// English fragment saying which of them.
final class CommentUnwritable extends CommentRefused {
  const CommentUnwritable(this.reason);

  final String reason;
}

/// Writes [text] as the comment of the node at [at].
///
/// The root path is the chapter's introduction, the comment before the
/// first move; a chapter with no games gets a game of no moves to hold it.
/// Any other node is shared by every game that plays through it, so the
/// comment is written into every game holding the words shown
/// there, or into the first game when none holds any. A game holding other
/// words keeps them: the chapter shows the note of the first game that
/// holds one, so the user never saw those. Empty text removes the prose and keeps the move's
/// `[%…]` tokens.
///
/// Text that would leave the file as it is gives the same chapter back, so a
/// caller can tell an edit from a re-statement by identity.
///
/// A game that was not read whole cannot take the comment: writing it again
/// would delete the moves reading dropped. One such game among those playing
/// the move refuses the whole edit rather than letting the comment land in
/// some games and not others. Words a PGN file cannot hold are refused
/// before any game is touched.
CommentResult setComment(
  Chapter chapter, {
  required NodePath at,
  required String? text,
}) {
  final unwritable = text == null ? null : commentRefusal(text);
  if (unwritable != null) return CommentUnwritable(unwritable);
  if (at.isRoot) {
    return _withIntroduction(chapter, (comment) => withProse(comment, text));
  }
  // Games can hold different notes on one move, and the chapter shows the
  // first; the others were never on screen, so they are not the user's to
  // overwrite.
  final shown = displayComment(chapter.tree.nodeAt(at)?.comment ?? '');
  return _edited(
    chapter,
    at,
    (node) => _commented(node, withProse(node.comment, text)),
    holds: (node) =>
        node.comment != null && displayComment(node.comment!) == shown,
  );
}

/// Puts the glyph [nag] (`!`, `?`, `!!`, `??`, `!?` or `?!`, the numeric
/// annotations 1 to 6) on the move at [at], in place of any of those six it
/// had, or takes them all away when [nag] is null. Other annotation numbers
/// stay: they say things these six do not.
CommentResult setGlyph(
  Chapter chapter, {
  required NodePath at,
  int? nag,
  bool position = false,
}) {
  if (at.isRoot) return _unchanged(chapter);
  // As with notes, the glyphs shown are the first game's that has any; a
  // game with other glyphs on the move was never on screen, so it keeps
  // them. With none of this kind shown, the glyph joins the ones that are.
  final inGroup = position ? isPositionGlyph : isGlyph;
  final shown = chapter.tree.nodeAt(at)?.nags ?? const <int>[];
  final group = shown.where(inGroup).toList();
  return _edited(
    chapter,
    at,
    (node) => _glyphed(node, nag, position: position),
    holds: group.isEmpty
        ? (node) => shown.isNotEmpty && _sameGlyphs(node.nags, shown)
        : (node) => _sameGlyphs(node.nags.where(inGroup).toList(), group),
  );
}

/// Whether [nag] is one of the six glyphs a reader prints after a move.
bool isGlyph(int nag) => nag >= 1 && nag <= 6;

bool isPositionGlyph(int nag) =>
    const {10, 11, 12, 13, 14, 15, 16, 17, 18, 19}.contains(nag);

MoveNode _glyphed(MoveNode node, int? nag, {required bool position}) {
  final inGroup = position ? isPositionGlyph : isGlyph;
  final kept = [
    for (final old in node.nags)
      if (!inGroup(old)) old,
  ];
  final nags = position ? [...kept, ?nag] : [?nag, ...kept];
  return _sameNags(nags, node.nags) ? node : withNags(node, nags);
}

bool _sameNags(List<int> a, List<int> b) =>
    a.length == b.length && a.indexed.every((e) => b[e.$1] == e.$2);

/// Whether [a] and [b] show the same glyphs, in whatever order the file
/// wrote them.
bool _sameGlyphs(List<int> a, List<int> b) =>
    _sameNags([...a]..sort(), [...b]..sort());

/// [node] with [comment] in place of the one it had; the same node when it
/// already has those words.
MoveNode _commented(MoveNode node, String? comment) =>
    comment == node.comment ? node : withNodeComment(node, comment);

/// Puts the bare token [marker] on the move at [at], or takes it away.
///
/// A marker is not prose: it says something about the move to whoever reads
/// the file next — a quiz starts here, a quiz ends here — and the words the
/// user typed are left exactly as they are. The root has no move to mark.
CommentResult setMarker(
  Chapter chapter, {
  required NodePath at,
  required String marker,
  required bool on,
}) {
  if (at.isRoot) return _unchanged(chapter);
  return _edited(
    chapter,
    at,
    (node) => _commented(node, withToken(node.comment, marker, present: on)),
    holds: (node) => node.comment != null,
  );
}

/// The move at [at], put through [change], in every game the annotation
/// belongs in: the games that already hold one on that move ([holds]), or
/// the first game that plays it.
CommentResult _edited(
  Chapter chapter,
  NodePath at,
  MoveNode Function(MoveNode node) change, {
  required bool Function(MoveNode node) holds,
}) {
  final sans = [for (final node in chapter.tree.lineTo(at)) node.san];
  if (sans.isEmpty) return _unchanged(chapter);
  if (chapter.game case final game?) {
    return _inTheOneGame(chapter, game, at, change);
  }
  if (_playedByAPartialGame(chapter, sans)) return const GameNotWhole();
  final lines = [...chapter.lines];
  final written = <int>{};
  for (final index in _homes(chapter, sans, holds)) {
    switch (_changed(chapter, chapter.lines[index], sans, change)) {
      case LineRefused(:final reason):
        // Nothing is committed until every game the edit must write can be
        // written, so a note never lands in some games and not others.
        return CommentUnwritable(reason);
      case LineRewritten(:final line):
        lines[index] = line;
        written.add(index);
      case null:
        break;
    }
  }
  if (written.isEmpty) return _unchanged(chapter);
  return CommentWritten(
    withLines(chapter, lines),
    written: GamesWritten(rewritten: written),
  );
}

/// The move at [at] of the one game [chapter] shows, [game], put through
/// [change].
///
/// A study chapter or a game of the PGN Viewer is that game's own tree,
/// unmerged, so [at] is the move's own place in it. Its name is not enough:
/// a game can play one move twice, on the main line and again as a variation
/// beside it, and the note belongs on the one the user is on.
CommentResult _inTheOneGame(
  Chapter chapter,
  int game,
  NodePath at,
  MoveNode Function(MoveNode node) change,
) {
  if (game < 0 || game >= chapter.lines.length) return _unchanged(chapter);
  final line = chapter.lines[game];
  final tree = chapter.writableTree(line);
  if (tree == null) return const GameNotWhole();
  final node = tree.nodeAt(at);
  final changed = node == null ? null : change(node);
  if (changed == null || identical(changed, node)) return _unchanged(chapter);
  switch (rewritten(line, withNodeChanged(tree, at, (_) => changed))) {
    case LineRefused(:final reason):
      return CommentUnwritable(reason);
    case LineRewritten(line: final written):
      final lines = [...chapter.lines];
      lines[game] = written;
      return CommentWritten(
        withLines(chapter, lines),
        written: GamesWritten(rewritten: {game}),
      );
  }
}

/// Draws [shapes] on the move at [at] in place of the arrows and circles
/// it had, leaving its words and other tokens alone. At the root they are
/// the starting position's and join the chapter's introduction, the one
/// comment that position has.
///
/// Answered as a [ChapterEdit], the shape of the session's one public edit
/// path, so a drawing goes to disk the way every other edit does.
ChapterEdit setShapes(
  Chapter chapter, {
  required NodePath at,
  required List<BoardShape> shapes,
}) {
  String? drawn(String? comment) => withShapes(comment, shapes);
  // A game made only to hold the arrows goes with the last of them, so the
  // chapter can start from any position again.
  if (at.isRoot &&
      holdsOnlyIntroduction(chapter) &&
      shapesIn(chapter.tree.rootComment).isNotEmpty &&
      (drawn(chapter.tree.rootComment) ?? '').isEmpty) {
    return ChapterEdited(
      withLines(chapter, const []),
      GamesArranged(order: const [], before: 1),
    );
  }
  // Only games drawing what the board shows are redrawn, as with words;
  // the order the shapes were written in does not matter.
  final shown = at.isRoot ? null : shapesIn(chapter.tree.nodeAt(at)?.comment);
  final result = at.isRoot
      ? _withIntroduction(chapter, drawn)
      : _edited(
          chapter,
          at,
          (node) => _commented(node, drawn(node.comment)),
          holds: (node) =>
              node.comment != null &&
              const UnorderedIterableEquality<BoardShape>().equals(
                shapesIn(node.comment),
                shown,
              ),
        );
  return switch (result) {
    CommentWritten(chapter: final edited) when identical(edited, chapter) =>
      const ChapterUnchanged(),
    CommentWritten(chapter: final edited, :final written) => ChapterEdited(
      edited,
      GamesArranged.of(written, before: chapter.lines.length),
    ),
    GameNotWhole() => const ChapterEditRefused(lineNotWholeReason),
    CommentUnwritable(:final reason) => ChapterEditRefused(reason),
  };
}

/// The games an annotation on [sans] belongs in: every game that already
/// holds the one shown on that move ([holds]), or, when none does, the first
/// game that plays it.
///
/// A move is shared by every game through it, and writing the note into all
/// of them rewrote 844 of the 930 games of one real course for one note.
/// The comment lives where it lived. Reading a chapter shows the note of
/// the first game that holds one on a move; a game holding a different one
/// keeps it, since the user never saw it to change it.
List<int> _homes(
  Chapter chapter,
  List<String> sans,
  bool Function(MoveNode node) holds,
) {
  final holders = <int>[];
  int? first;
  for (final (index, line) in chapter.lines.indexed) {
    final tree = chapter.writableTree(line);
    if (tree == null) continue;
    final path = pathOfSans(tree, sans);
    if (path == null) continue;
    first ??= index;
    final node = tree.nodeAt(path);
    if (node != null && holds(node)) holders.add(index);
  }
  if (holders.isNotEmpty) return holders;
  return [?first];
}

/// Whether a game reading could not finish plays [sans].
bool _playedByAPartialGame(Chapter chapter, List<String> sans) {
  for (final line in chapter.lines) {
    // Asked first, so that a game of a file shown game by game which is not
    // the one on the board is not read for this.
    final tree = chapter.treeInChapter(line);
    if (tree == null || line.isWhole) continue;
    if (pathOfSans(tree, sans) != null) return true;
  }
  return false;
}

/// [line] with the move on [sans] put through [change], the reason it
/// cannot be, or null when there is nothing there to change.
LineRewrite? _changed(
  Chapter chapter,
  ChapterLine line,
  List<String> sans,
  MoveNode Function(MoveNode node) change,
) {
  final tree = chapter.writableTree(line);
  if (tree == null) return null;
  final path = pathOfSans(tree, sans);
  final node = path == null ? null : tree.nodeAt(path);
  if (path == null || node == null) return null;
  final changed = change(node);
  if (identical(changed, node)) return null;
  return rewritten(line, withNodeChanged(tree, path, (_) => changed));
}

/// The introduction lives on the first game of the chapter, which is where
/// the merged tree takes its root comment from; it has to go into that game
/// or nothing shows it.
CommentResult _withIntroduction(
  Chapter chapter,
  String? Function(String? comment) change,
) {
  if (chapter.lines.isEmpty) {
    final words = change(null);
    if (words == null || words.isEmpty) return _unchanged(chapter);
    // A chapter with no games has nowhere to keep its introduction but a
    // game of no moves, which the first move played then extends.
    return CommentWritten(
      withIntroductionGame(chapter, words),
      written: GamesWritten(appended: 1),
    );
  }
  final first = chapter.lines.firstWhereOrNull(
    (line) => chapter.treeInChapter(line) != null,
  );
  if (first == null) return _unchanged(chapter);
  final tree = chapter.writableTree(first);
  if (tree == null) return const GameNotWhole();
  final comment = change(tree.rootComment);
  if (comment == tree.rootComment) return _unchanged(chapter);
  final written = rewritten(
    first,
    withComment(tree, const NodePath.root(), comment),
  );
  if (written case LineRefused(:final reason)) {
    return CommentUnwritable(reason);
  }
  final index = chapter.lines.indexOf(first);
  final lines = [...chapter.lines];
  lines[index] = (written as LineRewritten).line;
  return CommentWritten(
    withLines(chapter, lines),
    written: GamesWritten(rewritten: {index}),
  );
}

/// The chapter as it was, because the words would have left the file
/// exactly as it is.
CommentResult _unchanged(Chapter chapter) =>
    CommentWritten(chapter, written: GamesWritten.nothing);
