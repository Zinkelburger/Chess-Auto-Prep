import '../fen.dart';
import 'game_text.dart';
import 'game_tree.dart';
import 'move_label.dart';
import 'tree_edit.dart';

/// What the `//` lines above a chapter's first game say about the chapter as
/// a whole, apart from its side: where it starts and whether it is finished.
///
/// A chapter made from a position rather than from the start carries
/// `// Root: 1. d4 d5 2. c4`, existing chapter files included. It is what
/// the outline prints under the chapter's name, so a user can
/// set a chapter up for the King's Gambit and see that it is one. It is also
/// where an empty chapter's board starts, since with no game there is no
/// `[FEN]` tag to start it from.
///
/// `// Draft` marks a chapter that holds proposed lines — a search's output,
/// a big import — rather than lines the user has accepted. The outline
/// shows it greyed as "Proposed", and the trainer leaves it alone.
final class ChapterHeading {
  const ChapterHeading({this.rootMoves = const [], this.draft = false});

  /// The moves from the initial position to where the chapter starts, as
  /// SAN, or empty for a chapter that starts at the start.
  final List<String> rootMoves;

  final bool draft;

  static const none = ChapterHeading();

  bool get startsAtTheStart => rootMoves.isEmpty;

  /// The root as a person reads it: `1.e4 e5 2.f4`, or empty.
  String get rootText => movesFrom(lineTree(Fen.initial, rootMoves), plies: 40);

  /// Where the chapter's games start: the position after [rootMoves].
  Fen get rootFen {
    final tree = lineTree(Fen.initial, rootMoves);
    return tree.fenAt(tree.endOfLineFrom(const NodePath.root()));
  }

  @override
  bool operator ==(Object other) =>
      other is ChapterHeading &&
      other.draft == draft &&
      other.rootMoves.join(' ') == rootMoves.join(' ');

  @override
  int get hashCode => Object.hash(draft, rootMoves.join(' '));
}

/// The heading of [text], which is a whole chapter or only the first
/// kilobyte of one: nothing below the first game is looked at either way.
///
/// The root line holds movetext, `1. d4 d5 2. c4`; the numbers are dropped
/// and what is left are the moves. A root line whose moves cannot be played
/// from the start reads as no root, which is what an empty root means too.
ChapterHeading readHeading(String text) {
  var draft = false;
  var root = const <String>[];
  var at = 0;
  while (at < text.length) {
    var end = text.indexOf('\n', at);
    if (end < 0) end = text.length;
    if (isEventLine(text, at, end)) break;
    final line = text.substring(at, end).trim();
    at = end + 1;
    if (line == '// Draft') draft = true;
    if (line.startsWith('// Root:')) {
      root = _sansOf(line.substring('// Root:'.length));
    }
  }
  return ChapterHeading(rootMoves: root, draft: draft);
}

/// The `// Root:` line for [rootMoves], with a newline, or nothing at all
/// for a chapter that starts at the start.
String rootLine(List<String> rootMoves) {
  if (rootMoves.isEmpty) return '';
  final numbered = <String>[];
  final tree = lineTree(Fen.initial, rootMoves);
  var siblings = tree.children;
  while (siblings.isNotEmpty) {
    final node = siblings.first;
    final label = moveNumberLabel(node, startsLine: numbered.isEmpty);
    numbered.add(label.isEmpty ? node.san : '$label ${node.san}');
    siblings = node.children;
  }
  return '// Root: ${numbered.join(' ')}\n';
}

/// The moves of [movetext] that can be played from the start, in order; none
/// when one of its words cannot.
List<String> _sansOf(String movetext) {
  final read = readMoves(movetext);
  return read.stuckAt == null ? read.sans : const [];
}

/// The moves in [movetext], `1. e4 e5 2. Nf3` with or without the numbers, as
/// far as they can be played from the initial position, and the word they stop
/// at; null when all of them can.
({List<String> sans, String? stuckAt}) readMoves(String movetext) {
  final words = [
    for (final word in movetext.trim().split(RegExp(r'\s+')))
      if (word.replaceFirst(RegExp(r'^\d+(\.+|$)'), '') case final move
          when move.isNotEmpty)
        // A castle is written with letters or with noughts.
        move.startsWith('0-0') ? move.replaceAll('0', 'O') : move,
  ];
  final sans = mainlineSans(lineTree(Fen.initial, words));
  return (
    sans: List.unmodifiable(sans),
    stuckAt: sans.length < words.length ? words[sans.length] : null,
  );
}

/// The moves from the initial position to [root], where a chapter's games
/// start: none for games from the initial position, and as far as needed of the
/// ones its `// Root:` line says. Null for a position neither names.
List<String>? movesToRoot(ChapterHeading heading, Fen root) {
  if (root == Fen.initial) return const [];
  var node = lineTree(Fen.initial, heading.rootMoves).children.firstOrNull;
  for (var played = 1; node != null; played++) {
    if (node.fen == root) return heading.rootMoves.sublist(0, played);
    node = node.children.firstOrNull;
  }
  return null;
}

/// [preamble] with its `// Root:` line saying [rootMoves], and without one for
/// a chapter that starts at the start. Everything else in it stays; a line it
/// did not have goes under the one for the side, or to the top.
String preambleWithRoot(String preamble, List<String> rootMoves) {
  final mark = preamble.startsWith('\uFEFF') ? '\uFEFF' : '';
  final lines = preamble.substring(mark.length).split('\n');
  final wanted = rootLine(rootMoves).trimRight();
  final at = lines.indexWhere((line) => line.trim().startsWith('// Root:'));
  if (at >= 0) {
    final end = lines[at].endsWith('\r') ? '\r' : '';
    wanted.isEmpty ? lines.removeAt(at) : lines[at] = '$wanted$end';
  } else if (wanted.isNotEmpty) {
    final side = lines.indexWhere(
      (line) => line.trim().startsWith('// Color:'),
    );
    final end = side >= 0 && lines[side].endsWith('\r') ? '\r' : '';
    lines.insert(side + 1, '$wanted$end');
  }
  return '$mark${lines.join('\n')}';
}
