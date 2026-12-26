import 'package:flutter/foundation.dart';

import '../../chess/pgn/chapter_line.dart';
import '../../chess/pgn/comment_text.dart';
import '../../chess/pgn/game_tree.dart';

/// What folds every side line and opens them again are called, at the heading
/// and in a move's menu.
const foldSideLines = 'Fold all side lines';
const openSideLines = 'Open all side lines';

/// The document whose side lines are read: its [file], or the board that is
/// in none, and which of its [games] is up when they are not one tree.
/// [arrangement] changes whenever a game may stand elsewhere than it did.
typedef FoldedIn = ({
  Object? file,
  int? game,
  List<ChapterLine> games,
  int arrangement,
});

/// Which side lines the reader has folded away, for each document read in
/// this window. Only how the moves are read: nothing of it is in the PGN.
///
/// A document starts with its lines open three deep, and the ones that leave
/// those folded: nobody follows a fourth line of lines without asking for it.
/// Where its side lines are longer than anyone reads through
/// ([longSideLines]), as in a course merged into one tree, it starts as its
/// main line, with every line leaving it folded. Going to a
/// move inside a folded line opens the way to it, and nothing folds by
/// itself after that.
///
/// A line is known by the moves that lead to it, not by where it stands, so
/// an edit elsewhere in the tree leaves it as it was; and a game by its
/// text, so its folds go with it when the games of its file are moved or
/// taken out ([follow]).
final class LineFolds extends ChangeNotifier {
  LineFolds(this._document, this._tree, this._cursor);

  /// The document on screen; what is folded in one is kept for it.
  final FoldedIn Function() _document;
  final GameTree? Function() _tree;
  final NodePath Function() _cursor;

  /// The documents last read, the one read longest ago first.
  final _kept = <_Folds>[];
  static const _documentsKept = 100;

  /// The games of the document last followed, and their arrangement.
  List<ChapterLine>? _followed;
  int? _arrangement;

  /// Counts the changes, for a view that keeps what it built.
  int get revision => _revision;
  int _revision = 0;

  _Folds get _here {
    follow();
    final (:file, :game, :games, arrangement: _) = _document();
    final at = _kept.indexWhere((kept) => kept.isOf(file, game));
    if (at >= 0) {
      final kept = _kept.removeAt(at);
      _kept.add(kept);
      return kept;
    }
    final tree = _tree();
    final folds = _Folds(
      file: file,
      game: game,
      games: games,
      allFolded: tree != null && longSideLines(tree),
    );
    if (tree != null && !folds.allFolded) {
      folds.others.addAll(_linesAt(_deepOpen + 1, tree));
    }
    // One with no side line has nothing to keep, and may get a course's.
    if (tree != null && tree.hasVariations) {
      _kept.add(folds);
      if (_kept.length > _documentsKept) _kept.removeAt(0);
      _openTo(folds, tree, _cursor());
    }
    return folds;
  }

  /// Finds every game of the file on screen that has folds where it is now.
  /// Called for each change of the document.
  void follow() {
    final (:file, :game, :games, :arrangement) = _document();
    if (game == null || identical(games, _followed)) return;
    final moved = arrangement != _arrangement;
    _followed = games;
    _arrangement = arrangement;
    _kept.removeWhere(
      (kept) => kept.file == file && !kept.follow(games, moved: moved),
    );
  }

  /// The document kept as [from] is [to] now: a file or a chapter of one was
  /// given another name or place.
  void renamed(Object from, Object to) {
    if (from == to) return;
    _kept.removeWhere((kept) => kept.file == to);
    for (final kept in _kept) {
      if (kept.file == from) kept.file = to;
    }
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

/// How many variations deep a document's lines start open.
const _deepOpen = 3;

/// Every variation of [tree] that is [depth] deep, by the moves to it.
Iterable<String> _linesAt(int depth, GameTree tree) sync* {
  final waiting = [(tree.children, const NodePath.root(), 0)];
  while (waiting.isNotEmpty) {
    var (siblings, parent, inside) = waiting.removeLast();
    while (siblings.isNotEmpty) {
      for (var branch = 1; branch < siblings.length; branch++) {
        final line = parent.child(branch);
        if (inside + 1 == depth) {
          yield _movesTo(tree, line);
        } else {
          waiting.add((siblings[branch].children, line, inside + 1));
        }
      }
      parent = parent.mainChild;
      siblings = siblings.first.children;
    }
  }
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
  _Folds({
    required this.file,
    required this.game,
    required List<ChapterLine> games,
    required this.allFolded,
  }) : _text = _textOf(games, game),
       _games = games.length;

  Object? file;
  int? game;

  /// The text of the game, and how many the file had with it.
  String? _text;
  int _games;

  bool allFolded;
  final others = <String>{};

  bool isOf(Object? file, int? game) => this.file == file && this.game == game;

  static String? _textOf(List<ChapterLine> games, int? game) =>
      game != null && game < games.length ? games[game].text : null;

  /// Goes with the game to where it is in [games], or stays in its place
  /// with the text it has now when none [moved]. False when it is gone.
  bool follow(List<ChapterLine> games, {required bool moved}) {
    final text = _text;
    if (moved && text != null && _textOf(games, game) != text) {
      var now = games.indexWhere((other) => other.text == text);
      if (now < 0) now = games.indexWhere((other) => _sameButId(other, text));
      if (now < 0 && games.length < _games) return false;
      if (now >= 0) game = now;
    }
    _text = _textOf(games, game);
    _games = games.length;
    return true;
  }

  /// Whether [other] is the game [text] but for its id: a game moved is
  /// given the one it was trained under where it stood.
  static bool _sameButId(ChapterLine other, String text) =>
      (other.text.length - text.length).abs() < _idLine &&
      other.text.replaceFirst(_id, '') == text.replaceFirst(_id, '');
  static const _idLine = 200;
  static final _id = RegExp(r'\[LineID [^\n]*\n');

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
