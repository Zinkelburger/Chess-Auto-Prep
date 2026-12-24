import 'package:flutter/foundation.dart';

import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_tree.dart';

/// Which side lines the reader has folded away, for each document read in
/// this window. Only how the moves are read: nothing of it is in the PGN.
///
/// A document starts with every line open, unless its side lines are longer
/// than anyone reads through ([longSideLines]): a course merged into one
/// tree starts as its main line, with the lines leaving it folded. Going to a
/// move inside a folded line opens the way to it, and nothing folds by
/// itself after that.
///
/// A line is known by the moves that lead to it, not by where it stands, so
/// an edit elsewhere in the tree leaves it as it was.
final class LineFolds extends ChangeNotifier {
  LineFolds(this._document, this._tree, this._cursor);

  /// Names the document on screen; what is folded in one is kept for it.
  final Object? Function() _document;
  final GameTree? Function() _tree;
  final NodePath Function() _cursor;

  /// The documents last read, the one read longest ago first.
  final _kept = <Object?, _Folds>{};
  static const _documentsKept = 100;

  /// Counts the changes, for a view that keeps what it built.
  int get revision => _revision;
  int _revision = 0;

  _Folds get _here {
    final document = _document();
    final kept = _kept.remove(document);
    if (kept != null) return _kept[document] = kept;
    final tree = _tree();
    final folds = _Folds(allFolded: tree != null && longSideLines(tree));
    if (tree != null) {
      _kept[document] = folds;
      if (_kept.length > _documentsKept) _kept.remove(_kept.keys.first);
      _openTo(folds, tree, _cursor());
    }
    return folds;
  }

  /// Whether the variation whose first move is at [line] is folded.
  bool isFolded(NodePath line) {
    final folds = _here;
    if (folds.others.isEmpty) return folds.allFolded;
    final tree = _tree();
    return tree != null && folds.isFolded(_movesTo(tree, line));
  }

  /// Whether no line is open at all.
  bool get allFolded => _here.allFolded && _here.others.isEmpty;

  /// Folds the variation whose first move is at [line], or opens it.
  void turn(NodePath line) {
    final tree = _tree();
    if (tree == null || tree.nodeAt(line) == null) return;
    _here.turn(_movesTo(tree, line));
    _changed();
  }

  /// Folds every side line, or opens every one.
  void turnAll({required bool folded}) {
    _here
      ..allFolded = folded
      ..others.clear();
    _changed();
  }

  /// Opens every line on the way to the move at [path].
  void openTo(NodePath path) {
    final tree = _tree();
    if (tree != null && _openTo(_here, tree, path)) _changed();
  }

  void _changed() {
    _revision++;
    notifyListeners();
  }
}

bool _openTo(_Folds folds, GameTree tree, NodePath path) {
  var opened = false;
  for (final line in linesTo(path)) {
    final moves = _movesTo(tree, line);
    if (!folds.isFolded(moves)) continue;
    folds.turn(moves);
    opened = true;
  }
  return opened;
}

/// The first move of every variation the move at [path] is in, the outermost
/// first; none on the main line.
Iterable<NodePath> linesTo(NodePath path) sync* {
  for (final (depth, branch) in path.indexes.indexed) {
    if (branch != 0) yield NodePath.of(path.indexes.take(depth + 1));
  }
}

/// The lines of one document: all of them folded or open, but for [others].
final class _Folds {
  _Folds({required this.allFolded});

  bool allFolded;
  final others = <String>{};

  bool isFolded(String line) => allFolded != others.contains(line);

  void turn(String line) {
    if (!others.remove(line)) others.add(line);
  }
}

/// The moves to [path], which name it whatever else the tree holds. A file
/// may write one move twice as two variations; the second is counted.
String _movesTo(GameTree tree, NodePath path) {
  final moves = StringBuffer();
  var siblings = tree.children;
  for (final branch in path.indexes) {
    if (branch >= siblings.length) break;
    final uci = siblings[branch].uci;
    moves.write(uci);
    for (var before = 0; before < branch; before++) {
      if (siblings[before].uci == uci) moves.write('+');
    }
    moves.write(' ');
    siblings = siblings[branch].children;
  }
  return moves.toString();
}

/// How many printed lines of side lines a document may have and still start
/// with all of them open: some ten pages. The most heavily annotated games
/// have a quarter of it; a course's lines in one tree have thousands.
const _printedLinesOpen = 300;
const _movesOnALine = 8;
const _lettersOnALine = 60;

/// Whether the variations of [tree] are together too long to read through.
/// Counts no further than it needs to answer.
bool longSideLines(GameTree tree) {
  var lines = 0.0;
  final waiting = [(tree.children, false)];
  while (waiting.isNotEmpty && lines < _printedLinesOpen) {
    var (siblings, aside) = waiting.removeLast();
    while (siblings.isNotEmpty) {
      waiting.addAll(siblings.skip(1).map((line) => ([line], true)));
      final move = siblings.first;
      if (aside) lines += _printedLines(move);
      siblings = move.children;
    }
  }
  return lines >= _printedLinesOpen;
}

double _printedLines(MoveNode move) {
  final letters = [
    move.startingComment,
    move.comment,
  ].nonNulls.fold(0, (sum, note) => sum + displayComment(note).length);
  return 1 / _movesOnALine + letters / _lettersOnALine;
}
