import 'dart:math' as math;

import 'game_tree.dart';

/// The number printed before a move: `5.` for White, `5...` for a Black move
/// that starts a line, nothing for a Black move that follows its White move.
///
/// Read off the position *after* the move: if Black is to move, White just
/// moved and the full-move number is still this move's; if White is to move,
/// Black just moved and the counter has already advanced.
String moveNumberLabel(MoveNode node, {required bool startsLine}) {
  final fen = node.fen;
  if (!fen.whiteToMove) return '${fen.fullMove}.';
  return startsLine ? '${fen.fullMove - 1}...' : '';
}

/// [plies] moves of [tree]'s main line, numbered, beginning at the move
/// after [skip]: `1.d4 d5 2.c4`, or `…7.Nge2 Nc6` for a line shown from
/// where it left another. An ellipsis stands for the moves not shown, at
/// either end, so a row says there is more without having to measure text.
String movesFrom(GameTree tree, {required int plies, int skip = 0}) {
  final words = <String>[];
  var siblings = tree.children;
  var at = 0;
  while (siblings.isNotEmpty && words.length < plies) {
    final node = siblings.first;
    if (at >= skip) {
      words.add(
        '${moveNumberLabel(node, startsLine: words.isEmpty)}${node.san}',
      );
    }
    siblings = node.children;
    at++;
  }
  final start = skip > 0 ? '…' : '';
  return siblings.isEmpty
      ? '$start${words.join(' ')}'
      : '$start${words.join(' ')} …';
}

/// [moves], one after another from where they start, numbered: `1.e4 e5
/// 2.Nf3`, or `5...Nc6 6.Bb5` for moves that begin with Black's.
String numberedMoves(Iterable<MoveNode> moves) => [
  for (final (i, move) in moves.indexed)
    '${moveNumberLabel(move, startsLine: i == 0)}${move.san}',
].join(' ');

/// How the main line goes on after [node], numbered, for [plies] plies, with
/// an ellipsis when it goes further: `4.Ba4 Nf6 5.O-O …`.
String continuation(MoveNode node, {required int plies}) {
  final words = <String>[];
  var next = node.children;
  while (next.isNotEmpty && words.length < plies) {
    final move = next.first;
    words.add('${moveNumberLabel(move, startsLine: words.isEmpty)}${move.san}');
    next = move.children;
  }
  if (next.isNotEmpty) words.add('…');
  return words.join(' ');
}

/// The moves of a game's plain main line as a database writes it, `1. e4 e5
/// 2. Nf3`: its words that are not move numbers.
List<String> plainSans(String movetext) => [
  for (final word in movetext.split(' '))
    if (word.isNotEmpty && !_digit.hasMatch(word)) word,
];

final _digit = RegExp('^[0-9]');

/// How a game from the start whose moves are [sans] goes on after its first
/// [from], numbered, for [plies] plies, with an ellipsis when it goes
/// further: `15.Nd5 Nxd5 16.exd5 …`.
String sansFrom(List<String> sans, int from, {required int plies}) {
  final end = math.min(from + plies, sans.length);
  return [
    for (var ply = from; ply < end; ply++)
      ply.isEven
          ? '${ply ~/ 2 + 1}.${sans[ply]}'
          : ply == from
          ? '${ply ~/ 2 + 1}...${sans[ply]}'
          : sans[ply],
    if (end > from && end < sans.length) '…',
  ].join(' ');
}

/// A line of [length] plies as [moves] writes those from one ply to another,
/// then the same with fewer and fewer in the middle, for a place with less
/// room: the first moves say which opening it is, the last ones where in it.
List<String> everShorter(int length, String Function(int from, int to) moves) =>
    length == 0
    ? const []
    : [
        moves(0, length),
        for (final head in const [3, 1])
          for (var from = head + 1; from < length; from++)
            '${moves(0, head)} … ${moves(from, length)}',
      ];
