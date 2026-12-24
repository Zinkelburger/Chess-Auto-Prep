import 'package:dartchess/dartchess.dart' show Side;

import '../fen.dart';
import '../pgn/chapter_line.dart';
import '../pgn/comment_text.dart';
import '../pgn/game_review.dart' show ReviewMark;
import '../pgn/game_text.dart';
import 'right_answers.dart';

/// How bad the move a puzzle was mined from was, as a review marks it `?!`,
/// `?` or `??` ([ReviewMark]); a puzzle with no `MistakeType` header was written by hand or imported, and is
/// custom.
enum MistakeKind {
  blunder('??', 'blunder', 'blunders'),
  mistake('?', 'mistake', 'mistakes'),
  inaccuracy('?!', 'inaccuracy', 'inaccuracies'),
  custom('', 'custom', 'custom');

  const MistakeKind(this.glyph, this.word, this.plural);

  /// What the file's `MistakeType` header holds.
  final String glyph;

  /// What a person calls one, and more than one.
  final String word;
  final String plural;

  /// The kind of a move a review gave [mark].
  static MistakeKind marked(ReviewMark mark) => switch (mark) {
    ReviewMark.blunder => blunder,
    ReviewMark.mistake => mistake,
    ReviewMark.inaccuracy => inaccuracy,
  };

  static MistakeKind of(String? glyph) => switch (glyph?.trim()) {
    '??' => blunder,
    '?' => mistake,
    '?!' => inaccuracy,
    _ => custom,
  };
}

/// Where a puzzle stands with the solver, in the order they are practised.
enum PuzzleStanding {
  unseen('Not tried'),
  failed('Failed'),
  solved('Solved');

  const PuzzleStanding(this.label);

  final String label;
}

/// How a puzzle has gone so far, from the headers written after each attempt; a
/// `HintsUsed` header is kept in the file and not read, as this app gives no
/// hints. Zero reviews means never tried.
final class PuzzleStats {
  const PuzzleStats({
    this.reviews = 0,
    this.successes = 0,
    this.lastReviewed,
    this.seconds,
    this.stars = 0,
    this.lastSolved,
  });

  final int reviews;
  final int successes;

  /// When it was last tried, in local time.
  final DateTime? lastReviewed;

  /// How long the last attempt took, not an average.
  final double? seconds;

  /// 1 to 5, or 0 when unrated. One star means "hide this puzzle".
  final int stars;

  /// Whether the last attempt found the answer; null when the file does not
  /// say, as after attempts made before it was written down.
  final bool? lastSolved;

  PuzzleStanding get standing => isNew
      ? PuzzleStanding.unseen
      : lastSolved ?? successes > 0
      ? PuzzleStanding.solved
      : PuzzleStanding.failed;

  bool get isNew => reviews == 0;
}

/// The note a mined puzzle carries before its first move:
/// `h5 +0.6 → -0.1, a6 +0.6` — the move played, the evaluation before and
/// after it, then the better move and its evaluation. Both numbers are from
/// the side to move's point of view, in pawns or `#N` for a mate.
final class PuzzleNote {
  const PuzzleNote({
    required this.played,
    required this.before,
    required this.after,
  });

  final String played;
  final String before;
  final String after;

  static final _shape = RegExp(r'^(\S+)\s+(\S+)\s+→\s+(\S+?),');

  /// The note in [comment], or null when it is not in this shape.
  static PuzzleNote? parse(String? comment) {
    final match = _shape.firstMatch(displayComment(comment ?? '').trim());
    if (match == null) return null;
    return PuzzleNote(played: match[1]!, before: match[2]!, after: match[3]!);
  }
}

/// One puzzle of a tactics set: a game of the set's file whose `[FEN]` is
/// the position to solve and whose main line is the answer. The side to move
/// is the solver; even plies of [answer] are theirs and odd plies are the
/// opponent's replies.
final class Puzzle {
  const Puzzle({
    required this.index,
    required this.fen,
    required this.answer,
    required this.kind,
    required this.stats,
    this.played,
    this.refutation,
    this.white = '',
    this.black = '',
    this.date = '',
    this.gameId = '',
    this.note,
    this.sourceMoves = '',
    this.right,
  });

  /// Which game of the file it is, counting from zero.
  final int index;

  final Fen fen;

  /// The answer's moves as SAN, the solver's first.
  final List<String> answer;

  /// Every move that answers at each of the solver's turns, from the
  /// `Answers` header; null when nobody has looked yet.
  final RightAnswers? right;

  final MistakeKind kind;
  final PuzzleStats stats;

  /// The move the user played in the game, as SAN; null for a custom one.
  final String? played;

  /// How the opponent punishes [played].
  final String? refutation;

  final String white;
  final String black;

  /// The game's date as PGN writes it, `2026.08.21`.
  final String date;

  /// The game it was mined from, as the review names it:
  /// `chesscom_173321420294`, `lichess_AbCd1234`.
  final String gameId;

  final PuzzleNote? note;

  /// The whole game it was mined from as numbered moves from the usual
  /// start (`SourceMovetext`), or empty when the set does not have it.
  final String sourceMoves;

  Side get toMove => fen.whiteToMove ? Side.white : Side.black;

  /// How many moves the solver has to find.
  int get movesToFind => (answer.length + 1) ~/ 2;

  /// The day the game was played, or null when the header does not say.
  DateTime? get playedOn {
    final parts = date.split('.');
    if (parts.length != 3) return null;
    final (y, m, d) = (
      int.tryParse(parts[0]),
      int.tryParse(parts[1]),
      int.tryParse(parts[2]),
    );
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  /// The move number of the position, as a reader counts it.
  int get moveNumber => fen.fullMove;

  /// The player the solver faced.
  String get opponent => toMove == Side.white ? black : white;

  /// Whether [query] names this puzzle's players, date or move played, as
  /// the list's search box reads it; every word must match somewhere.
  bool matches(String query) {
    final haystack = '$white $black $date ${played ?? ''}'.toLowerCase();
    return query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .every(haystack.contains);
  }

  /// `23... Nxe5??` — the move played, numbered from the position, with its
  /// glyph; for a custom puzzle, just the side to move.
  String get label {
    final side = toMove == Side.white;
    final move = played;
    if (move == null) return '${side ? 'White' : 'Black'} to play';
    final dots = side ? '.' : '...';
    return '$moveNumber$dots $move${kind.glyph}';
  }
}

/// The puzzle game [line] at [index] of its file holds, or null when it is
/// not one: no position it could be read from, or no answer to find.
Puzzle? puzzleOf(ChapterLine line, int index) {
  final tree = line.tree;
  if (tree == null || tree.children.isEmpty) return null;
  final answer = <String>[];
  for (var nodes = tree.children; nodes.isNotEmpty; nodes = nodes[0].children) {
    answer.add(nodes[0].san);
  }
  String? tag(String key) {
    final value = tagValue(line.tags, key)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  int count(String key) => int.tryParse(tag(key) ?? '') ?? 0;
  return Puzzle(
    index: index,
    fen: tree.rootFen,
    answer: answer,
    kind: MistakeKind.of(tag('MistakeType')),
    played: tag('UserMove'),
    refutation: tag('OpponentBestResponse'),
    white: tag('White') ?? '',
    black: tag('Black') ?? '',
    date: tag('Date') ?? '',
    gameId: tag('GameId') ?? '',
    note: PuzzleNote.parse(tree.rootComment ?? tree.children[0].comment),
    sourceMoves: tag('SourceMovetext') ?? '',
    right: readAnswers(tag('Answers'), answer),
    stats: PuzzleStats(
      reviews: count('ReviewCount'),
      successes: count('SuccessCount'),
      lastReviewed: DateTime.tryParse(tag('LastReviewed') ?? ''),
      seconds: double.tryParse(tag('TimeToSolve') ?? ''),
      stars: count('StarRating').clamp(0, 5),
      lastSolved: switch (tag('LastResult')) {
        'solved' => true,
        'failed' => false,
        _ => null,
      },
    ),
  );
}

/// Every puzzle of a set file's games, in file order.
List<Puzzle> puzzlesOf(List<ChapterLine> lines) => [
  for (final (index, line) in lines.indexed) ?puzzleOf(line, index),
];
