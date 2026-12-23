import 'chapter.dart';
import 'chapter_edit.dart';
import 'chapter_line.dart';
import 'game_tree.dart';
import 'games_written.dart';
import 'rewrite_gate.dart';
import 'tree_edit.dart';

/// Editing the shape of a chapter's moves: taking a branch out, and deciding
/// which branch is the main line.
///
/// **Why these are not edits to one tree.** The tree on screen is every game
/// of the chapter merged in file order, so two things decide its shape: the
/// order of the moves inside each game, and the order of the games in the
/// file. The first game that plays a move at a point puts that move first.
///
/// Take a chapter holding three games:
///
///     game 1   1. d4 d5 2. c4 e6
///     game 2   1. d4 Nf6
///     game 3   1. d4 d5 2. c4 c6
///
/// The tree shows `1. d4` with `d5` first, because game 1 gets there first,
/// and `Nf6` second. Making `Nf6` the main line moves game 2 in front of
/// game 1: no game is rewritten at all, and no other byte of the file moves.
/// Promoting a branch that sits inside one game — `3... Nf6` written as a
/// variation of `3... exd5` — instead rewrites that one game. Usually it is
/// both, so the answer is an arrangement: which game of the file each game of
/// the new file is, and which of them were written again.
///
/// Deleting from a move works the same way round: every game that plays it is
/// cut short there, and a game with nothing left is taken out of the file.
///
/// A study chapter or a game of the PGN Viewer is one game, not a merge, and
/// is edited where the cursor is (see [_inTheOneGame]).

/// [chapter] without the move at [at] and everything under it.
///
/// Every game that plays the move is cut short there; no game leaves the
/// file, because a game is where a line's name, id and review state live.
ChapterEdit movesDeleted(Chapter chapter, {required NodePath at}) {
  final sans = _sansTo(chapter, at);
  if (sans == null) return const ChapterUnchanged();
  if (chapter.game != null) {
    return _inTheOneGame(
      chapter,
      (tree) => withChildRemoved(tree, at.parent, at.indexes.last),
    );
  }
  final lines = <ChapterLine>[];
  final order = <int?>[];
  final written = <int>{};
  for (final (index, line) in chapter.lines.indexed) {
    final tree = chapter.treeInChapter(line);
    final paths = tree == null ? const <NodePath>[] : pathsOfSans(tree, sans);
    if (tree == null || paths.isEmpty) {
      lines.add(line);
      order.add(index);
      continue;
    }
    if (!line.isWhole) return const ChapterEditRefused(lineNotWholeReason);
    // A game whose every move was under that one stays in the file as a game
    // with no moves: its name, its id, its review state and the chapter's
    // introduction are on it, and a deletion of moves is not a reason to
    // lose the line those belong to. A game playing the moves twice loses
    // both copies, the merged tree showing them as one; the last goes first,
    // so the paths before it still name their moves.
    var cut = tree;
    for (final path in paths.reversed) {
      cut = withChildRemoved(cut, path.parent, path.indexes.last);
    }
    final result = rewritten(line, cut);
    if (result case LineRefused(:final reason)) {
      return ChapterEditRefused(reason);
    }
    lines.add((result as LineRewritten).line);
    order.add(index);
    written.add(index);
  }
  if (written.isEmpty) return const ChapterUnchanged();
  return ChapterEdited(
    withLines(chapter, spacedAsBefore(chapter, lines)),
    GamesArranged(
      order: order,
      rewritten: written,
      before: chapter.lines.length,
    ),
  );
}

/// [chapter] with the move at [at] first among the moves that share its
/// parent — one level, as a promoted variation is one level.
ChapterEdit variationPromoted(Chapter chapter, {required NodePath at}) {
  final sans = _sansTo(chapter, at);
  if (sans == null) return const ChapterUnchanged();
  final index = at.indexes.last;
  if (index == 0) return const ChapterUnchanged();
  if (chapter.game != null) {
    return _inTheOneGame(
      chapter,
      (tree) => withChildFirst(tree, at.parent, index),
    );
  }
  return _firstAtEach(chapter, [sans]);
}

/// [chapter] with the move at [at] on the main line from the first move on,
/// which is every step of its path promoted in turn.
ChapterEdit madeMainLine(Chapter chapter, {required NodePath at}) {
  final sans = _sansTo(chapter, at);
  if (sans == null || _onMainLine(at)) return const ChapterUnchanged();
  if (chapter.game != null) {
    return _inTheOneGame(chapter, (tree) => _mainLineThrough(tree, at));
  }
  return _firstAtEach(chapter, [
    for (var depth = 1; depth <= sans.length; depth++) sans.sublist(0, depth),
  ]);
}

/// [tree] with each step of [at] made the first of its siblings, from the
/// first move down. Every step above one has been made first by then, so
/// its parent is the main line that far: `0/2/1` promotes child 2 of the
/// first move, then child 1 of `0/0`.
GameTree _mainLineThrough(GameTree tree, NodePath at) {
  var out = tree;
  for (final (depth, index) in at.indexes.indexed) {
    out = withChildFirst(out, NodePath.of(List.filled(depth, 0)), index);
  }
  return out;
}

/// [chapter]'s one game put through [edit], for a chapter that shows one
/// game of its file rather than every game merged.
///
/// That game is the tree on screen, taken unmerged, so the path the cursor
/// is on is the path in the game. A game can play one move twice — `1... e5`
/// on the main line and again as a variation beside it — and a path turned
/// into move names and back finds the first of the two, which would delete
/// or promote the main line when the user was in the variation.
ChapterEdit _inTheOneGame(
  Chapter chapter,
  GameTree Function(GameTree tree) edit,
) {
  final index = chapter.game;
  if (index == null || index < 0 || index >= chapter.lines.length) {
    return const ChapterUnchanged();
  }
  final line = chapter.lines[index];
  final tree = chapter.writableTree(line);
  if (tree == null) return const ChapterEditRefused(lineNotWholeReason);
  final result = rewritten(line, edit(tree));
  if (result case LineRefused(:final reason)) {
    return ChapterEditRefused(reason);
  }
  final lines = [...chapter.lines];
  lines[index] = (result as LineRewritten).line;
  return ChapterEdited(
    withLines(chapter, lines),
    GamesArranged.of(
      GamesWritten(rewritten: {index}),
      before: chapter.lines.length,
    ),
  );
}

/// Each of [steps] made the first move at its point, in turn, as one edit.
ChapterEdit _firstAtEach(Chapter chapter, List<List<String>> steps) {
  var current = chapter;
  GamesArranged? arranged;
  for (final (index, sans) in steps.indexed) {
    final step = _madeFirst(current, sans, isLast: index == steps.length - 1);
    if (step is ChapterEditRefused) return step;
    if (step is! ChapterEdited) continue;
    current = step.chapter;
    arranged = arranged == null
        ? step.games
        : composedArrangement(arranged, step.games);
    if (arranged == null) {
      return const ChapterEditRefused('the edit could not say what it wrote');
    }
  }
  return arranged == null
      ? const ChapterUnchanged()
      : ChapterEdited(current, arranged);
}

/// Where a game branches at a point, and where the wanted move is there.
typedef _Branch = ({int game, NodePath at, int child});

/// [chapter] with the last move of [sans] first at the point above it.
ChapterEdit _madeFirst(
  Chapter chapter,
  List<String> sans, {
  required bool isLast,
}) {
  final prefix = sans.sublist(0, sans.length - 1);
  final branches = _branchesAt(chapter, prefix, sans.last);
  if (branches == null) return const ChapterEditRefused(_repeatedReason);
  final playing = branches.where((branch) => branch.child >= 0).toList();
  if (branches.isEmpty || playing.isEmpty) return const ChapterUnchanged();
  final first = branches.first;
  var mover = first;
  if (first.child < 0) {
    // The merged tree shows the move first only if a game that plays it comes
    // before [first]. Moving a game forward also puts its own main line first
    // above this point, so that is the same line only when both games reach
    // the point along their main lines.
    final candidate = playing
        .where((branch) => _onMainLine(branch.at))
        .firstOrNull;
    if (candidate == null || !_onMainLine(first.at)) {
      return const ChapterEditRefused(_underVariationReason);
    }
    mover = candidate;
  }
  final lines = [...chapter.lines];
  final written = <int>{};
  // A deeper step may need to bring another game forward along its main line.
  // At the selected move only the game supplying the first reply matters.
  final needed = isLast ? [mover] : playing;
  for (final branch in needed.where((branch) => branch.child > 0)) {
    final line = chapter.lines[branch.game];
    final tree = chapter.writableTree(line);
    if (tree == null) return const ChapterEditRefused(lineNotWholeReason);
    final moved = withChildFirst(tree, branch.at, branch.child);
    final result = rewritten(line, moved);
    if (result case LineRefused(:final reason)) {
      return ChapterEditRefused(reason);
    }
    lines[branch.game] = (result as LineRewritten).line;
    written.add(branch.game);
  }
  return _reordered(chapter, lines, written, first, mover);
}

bool _onMainLine(NodePath at) => at.indexes.every((index) => index == 0);

const _underVariationReason =
    'that move is reached through a variation of its game, so promoting it '
    'would change the main line above it; use Make main line';

/// The chapter with the game that plays the move moved in front of the first
/// game that branches at that point, so the merged tree shows it first.
ChapterEdit _reordered(
  Chapter chapter,
  List<ChapterLine> lines,
  Set<int> written,
  _Branch first,
  _Branch mover,
) {
  final order = [for (var index = 0; index < lines.length; index++) index];
  if (mover.game != first.game) {
    order
      ..remove(mover.game)
      ..insert(order.indexOf(first.game), mover.game);
  }
  if (written.isEmpty && mover.game == first.game) {
    return const ChapterUnchanged();
  }
  final moved = [for (final index in order) lines[index]];
  if (swallowsAGame(chapter, moved)) {
    return const ChapterEditRefused(openCommentReason);
  }
  return ChapterEdited(
    withLines(chapter, spacedAsBefore(chapter, moved)),
    GamesArranged(
      order: order,
      rewritten: written,
      before: chapter.lines.length,
    ),
  );
}

const _repeatedReason =
    'a game plays these moves twice, so which to move is not clear; '
    'delete the repeated copy first';

/// Every game of [chapter] that continues past [prefix], in file order, with
/// where [wanted] sits among that game's moves there — `-1` when that game
/// plays something else. Null when a game plays [prefix] twice: the merged
/// tree shows the copies as one, and which to reorder is not clear.
List<_Branch>? _branchesAt(
  Chapter chapter,
  List<String> prefix,
  String wanted,
) {
  final branches = <_Branch>[];
  List<MoveNode> childrenOf(GameTree tree, NodePath at) =>
      at.isRoot ? tree.children : tree.nodeAt(at)!.children;
  for (final (index, line) in chapter.lines.indexed) {
    final tree = chapter.treeInChapter(line);
    final ats = tree == null ? const <NodePath>[] : pathsOfSans(tree, prefix);
    if (tree == null || ats.isEmpty) continue;
    if (ats.length > 1) return null;
    final at = ats.single;
    final children = childrenOf(tree, at);
    if (children.isEmpty) continue;
    branches.add((
      game: index,
      at: at,
      child: children.indexWhere((node) => node.san == wanted),
    ));
  }
  return branches;
}

/// The moves from the first one down to [at], or null when [at] names no
/// move — the root, or a path this tree does not have.
List<String>? _sansTo(Chapter chapter, NodePath at) {
  if (at.isRoot) return null;
  final line = chapter.tree.lineTo(at);
  if (line.isEmpty) return null;
  return [for (final node in line) node.san];
}
