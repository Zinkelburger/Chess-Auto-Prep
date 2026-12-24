import '../fen.dart';
import '../generation/eval.dart' show winningChances;
import '../uci_move.dart';
import 'chapter.dart';
import 'chapter_edit.dart';
import 'comment_text.dart';
import 'game_tree.dart';
import 'games_written.dart';
import 'rewrite_gate.dart';
import 'tree_edit.dart';

/// White's evaluation at a mainline position; PV uses UCI moves from there.
final class ReviewValue {
  const ReviewValue(this.cp, this.eval, this.pv);
  final int cp;
  final String eval;
  final List<String> pv;
}

/// How bad a move was, as the review marks it.
enum ReviewMark {
  inaccuracy(6, 'Inaccuracy'),
  mistake(2, 'Mistake'),
  blunder(4, 'Blunder');

  const ReviewMark(this.nag, this.label);
  final int nag;
  final String label;

  static ReviewMark? ofNag(int nag) =>
      values.where((mark) => mark.nag == nag).firstOrNull;
}

/// A move's mark and the words Lichess puts before "X was best.".
typedef ReviewJudgement = ({ReviewMark mark, String words});

/// An evaluation as the side that moved sees it: centipawns, a mate for it
/// a large number and one against it a large negative one, and whether it is
/// a mate.
typedef MoverScore = ({int cp, bool mate});

/// The one rule for which moves are mistakes: the marks a review writes, its
/// graph and counts, and the puzzles made of a game all ask it.
///
/// It is how Lichess judges a move by the evaluations before and after it
/// (`lila` `Advice`): by the winning chances its side gave away, 0.1 an
/// inaccuracy, 0.2 a mistake, 0.3 a blunder; and when a forced mate appears
/// against it or slips away, by how much was left. A mate missed at +7.5 is
/// a mistake though the winning chances hardly fell.
ReviewJudgement? judgeScores(MoverScore before, MoverScore after) {
  final (cp: was, mate: wasMate) = before;
  final (cp: now, mate: isMate) = after;
  if (!wasMate && !isMate) {
    final lost = winningChances(was) - winningChances(now);
    final mark = lost >= 0.3
        ? ReviewMark.blunder
        : lost >= 0.2
        ? ReviewMark.mistake
        : lost >= 0.1
        ? ReviewMark.inaccuracy
        : null;
    return mark == null ? null : (mark: mark, words: mark.label);
  }
  if (!wasMate && isMate && now < 0) {
    return (
      mark: was < -999
          ? ReviewMark.inaccuracy
          : was < -700
          ? ReviewMark.mistake
          : ReviewMark.blunder,
      words: 'Checkmate is now unavoidable',
    );
  }
  if (wasMate && was > 0 && (!isMate || now < 0)) {
    final left = isMate ? 0 : now;
    return (
      mark: left > 999
          ? ReviewMark.inaccuracy
          : left > 700
          ? ReviewMark.mistake
          : ReviewMark.blunder,
      words: 'Lost forced checkmate sequence',
    );
  }
  return null;
}

/// [judgeScores] of two evaluations as a review holds them, White's.
/// [whiteMoved] says whose move it was. Never overwrites a user's glyph; the
/// caller checks.
ReviewJudgement? judgeMove(
  ReviewValue before,
  ReviewValue after, {
  required bool whiteMoved,
}) {
  final side = whiteMoved ? 1 : -1;
  MoverScore seen(ReviewValue value) =>
      (cp: value.cp * side, mate: value.eval.startsWith('#'));
  return judgeScores(seen(before), seen(after));
}

/// The judgement a review gives [move], played from [from]; none when it is
/// the move the engine itself chose there, whatever two searches of
/// different positions made of it. The graph, the counts and the
/// annotations all ask this.
ReviewJudgement? moveJudgement(
  Fen from,
  MoveNode move,
  ReviewValue before,
  ReviewValue after,
) {
  final judged = judgeMove(before, after, whiteMoved: !move.fen.whiteToMove);
  if (judged == null) return null;
  return _san(from, before.pv.firstOrNull) == move.san ? null : judged;
}

/// [moveJudgement]'s mark.
ReviewMark? moveReviewMark(
  Fen from,
  MoveNode move,
  ReviewValue before,
  ReviewValue after,
) => moveJudgement(from, move, before, after)?.mark;

/// The mark a review wrote on [move], if it wrote one.
ReviewMark? writtenReviewMark(MoveNode move) => ReviewMark.ofNag(
  int.tryParse(_nagMarker.firstMatch(move.comment ?? '')?.group(1) ?? '') ?? 0,
);

/// The mark a review gave the move played, the first of [ways], read back
/// from the file: the one it wrote; or, where the move has a glyph of the
/// user's own, which a review leaves alone, what it makes of the evaluations
/// [before] and [after] the move, when it put a better line beside it. A
/// move with neither was the engine's own choice, or no mistake.
ReviewMark? reviewedMark(
  List<MoveNode> ways,
  ReviewValue? before,
  ReviewValue? after,
) {
  final move = ways.first;
  if (writtenReviewMark(move) case final written?) return written;
  if (before == null || after == null || betterLineIn(ways) == null) {
    return null;
  }
  return judgeMove(before, after, whiteMoved: !move.fen.whiteToMove)?.mark;
}

/// The better line a review put beside the move played, the first of
/// [ways]: the variation it marked, or the one there already that its note
/// says was best.
MoveNode? betterLineIn(List<MoveNode> ways) {
  final note = ways.first.comment ?? '';
  return ways
      .skip(1)
      .where(
        (way) =>
            _lineMarker.hasMatch(way.comment ?? '') ||
            note.contains('. ${way.san} was best.'),
      )
      .firstOrNull;
}

/// What the review writes is marked, so it can be taken out again without
/// touching anything the file had: an eval it added, a glyph and its
/// "Mistake. Nf3 was best." note, and a variation it added. A variation's
/// marker counts its moves.
const _evalMarker = '[%cap_review_eval]';
final _lineMarker = reviewLineMarker;
final _nagMarker = RegExp(r'\s*\[%cap_review_nag (\d+)\]');
final _eval = RegExp(r'\s*\[%eval\s+[^\]]*\]');
final _prose = RegExp(
  r'^(?:Inaccuracy|Mistake|Blunder|Checkmate is now unavoidable|'
  r'Lost forced checkmate sequence)\. \S+ was best\.\s*',
);

bool _marked(String? comment) =>
    comment != null &&
    (comment.contains(_evalMarker) ||
        _lineMarker.hasMatch(comment) ||
        _nagMarker.hasMatch(comment));

/// Whether [tree] carries annotations a review wrote.
bool hasReview(GameTree tree) {
  bool any(List<MoveNode> nodes) =>
      nodes.any((node) => _marked(node.comment) || any(node.children));
  return _marked(tree.rootComment) || any(tree.children);
}

/// [tree] without anything a review wrote.
GameTree withoutReview(GameTree tree) => GameTree(
  rootFen: tree.rootFen,
  rootComment: _unmarked(tree.rootComment),
  children: _unmarkedChildren(tree.children, main: true),
);

List<MoveNode> _unmarkedChildren(
  List<MoveNode> children, {
  required bool main,
}) => List.unmodifiable([
  for (final (index, node) in children.indexed)
    // A review line the user made the game's main line, played on or wrote
    // in is theirs now: only the marks come out.
    if ((main && index == 0) ||
        !_lineMarker.hasMatch(node.comment ?? '') ||
        !_pristineReviewLine(node))
      _unmarkedNode(node, main: main && index == 0),
]);

/// Whether the variation from [head] is still exactly as the review wrote it:
/// one move after another, as many as its marker counts, with no glyph or
/// note on any.
bool _pristineReviewLine(MoveNode head) {
  final marker = _lineMarker.firstMatch(head.comment!)!;
  final count = int.parse(marker.group(1)!);
  if (head.comment!.replaceAll(_lineMarker, '').trim().isNotEmpty) {
    return false;
  }
  var length = 0;
  MoveNode? node = head;
  while (node != null) {
    if (node.children.length > 1 ||
        node.nags.isNotEmpty ||
        node.startingComment != null ||
        (length > 0 && node.comment != null)) {
      return false;
    }
    length++;
    node = node.children.firstOrNull;
  }
  return length == count;
}

MoveNode _unmarkedNode(MoveNode node, {required bool main}) {
  final auto = int.tryParse(
    _nagMarker.firstMatch(node.comment ?? '')?.group(1) ?? '',
  );
  return MoveNode(
    san: node.san,
    uci: node.uci,
    fen: node.fen,
    spelling: node.spelling,
    startingComment: node.startingComment,
    comment: _unmarked(node.comment),
    nags: auto == null
        ? node.nags
        : List.unmodifiable(node.nags.where((nag) => nag != auto)),
    children: _unmarkedChildren(node.children, main: main),
  );
}

String? _unmarked(String? comment) {
  if (!_marked(comment)) return comment;
  var text = comment!;
  if (text.contains(_evalMarker)) {
    text = text.replaceAll(_evalMarker, '').replaceAll(_eval, '');
  }
  if (_nagMarker.hasMatch(text)) {
    text = text.replaceAll(_nagMarker, '').trim().replaceFirst(_prose, '');
  }
  text = text.replaceAll(_lineMarker, '').trim();
  return text.isEmpty ? null : text;
}

ChapterEdit removeReview(Chapter chapter) => _rewriteGame(
  chapter,
  (tree) => hasReview(tree) ? withoutReview(tree) : null,
);

/// [values] written into the game on the board, or into game [game] of
/// the file when given: a review of every chapter writes each as it ends.
ChapterEdit annotateGame(
  Chapter chapter,
  List<ReviewValue> values, {
  int? game,
}) => _rewriteGame(
  chapter,
  (tree) => _annotated(withoutReview(tree), values),
  game: game,
);

ChapterEdit _rewriteGame(
  Chapter chapter,
  GameTree? Function(GameTree) edit, {
  int? game,
}) {
  final index = game ?? chapter.game ?? 0;
  if (index >= chapter.lines.length ||
      (game == null && chapter.game == null && chapter.lines.length != 1)) {
    return const ChapterEditRefused('Open one game to review it.');
  }
  final line = chapter.lines[index];
  if (!line.isWhole || line.tree == null) {
    return const ChapterEditRefused('This game could not be read in full.');
  }
  final tree = edit(line.tree!);
  if (tree == null) return const ChapterUnchanged();
  final rewrittenLine = rewritten(line, tree);
  if (rewrittenLine case LineRefused(:final reason)) {
    return ChapterEditRefused(reason);
  }
  final lines = [...chapter.lines];
  lines[index] = (rewrittenLine as LineRewritten).line;
  return ChapterEdited(
    withLines(chapter, lines),
    GamesArranged.of(GamesWritten(rewritten: {index}), before: lines.length),
  );
}

GameTree _annotated(GameTree tree, List<ReviewValue> values) {
  var at = const NodePath.root();
  for (var ply = 0; ply < values.length; ply++) {
    final comment = at.isRoot ? tree.rootComment : tree.nodeAt(at)?.comment;
    // An evaluation the file already had is kept, not replaced.
    if (!(comment ?? '').contains('[%eval')) {
      tree = withComment(
        tree,
        at,
        _joined([comment, '[%eval ${values[ply].eval}]', _evalMarker]),
      );
    }
    if (ply > 0) tree = _reviewMove(tree, at, values[ply - 1], values[ply]);
    if (tree.nodeAt(at.mainChild) == null) break;
    at = at.mainChild;
  }
  return tree;
}

String? _joined(List<String?> parts) {
  final text = parts
      .map((part) => part?.trim() ?? '')
      .where((part) => part.isNotEmpty)
      .join(' ');
  return text.isEmpty ? null : text;
}

GameTree _reviewMove(
  GameTree tree,
  NodePath at,
  ReviewValue before,
  ReviewValue after,
) {
  final node = tree.nodeAt(at)!;
  final from = tree.fenAt(at.parent);
  final judged = moveJudgement(from, node, before, after);
  if (judged == null) return tree;
  final mark = judged.mark;
  final best = _san(from, before.pv.firstOrNull);
  if (!node.nags.any((n) => n >= 1 && n <= 6)) {
    tree = withNodeChanged(
      tree,
      at,
      (move) => withNodeComment(
        withNags(move, [...move.nags, mark.nag]),
        _joined([
          best == null ? null : '${judged.words}. $best was best.',
          move.comment,
          '[%cap_review_nag ${mark.nag}]',
        ]),
      ),
    );
  }
  return _withAlternative(tree, at.parent, before.pv);
}

String? _san(Fen fen, String? uci) {
  final move = uci == null ? null : parseUci(uci);
  return move == null ? null : moveNode(fen, move)?.san;
}

/// Reuse existing branches and their notes without replacing or promoting them.
GameTree _withAlternative(GameTree tree, NodePath path, List<String> pv) {
  NodePath? head;
  var added = 0;
  for (final uci in pv.take(8)) {
    final move = parseUci(uci);
    final child = move == null ? null : moveNode(tree.fenAt(path), move);
    if (child == null) break;
    final children = path.isRoot ? tree.children : tree.nodeAt(path)!.children;
    var found = children.indexWhere((n) => n.uci == child.uci);
    if (found < 0) {
      found = children.length;
      tree = withChildAdded(tree, path, child);
      head ??= path.child(found);
      added++;
    }
    path = path.child(found);
  }
  return head == null
      ? tree
      : withComment(tree, head, '[%cap_review_line $added]');
}

/// Stored PGN values are White's view and may optionally carry a depth.
ReviewValue? storedReviewValue(String? comment) {
  final token = RegExp(
    r'\[%eval\s+([+-]?(?:\d+(?:\.\d+)?|#-?\d+))(?:,[^\]]*)?\]',
  ).firstMatch(comment ?? '')?.group(1);
  if (token == null) return null;
  if (token.startsWith('#')) {
    final mate = int.tryParse(token.substring(1));
    return mate == null
        ? null
        : ReviewValue(token.startsWith('#-') ? -10000 : 10000, token, const []);
  }
  final pawns = double.tryParse(token);
  return pawns == null || !pawns.isFinite
      ? null
      : ReviewValue((pawns * 100).round(), token, const []);
}
