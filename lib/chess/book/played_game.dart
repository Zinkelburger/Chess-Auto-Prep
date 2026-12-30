import 'package:dartchess/dartchess.dart' show Side;

import '../pgn/game_text.dart';
import '../pgn/game_tree.dart';
import '../pgn/move_label.dart' show numberedMoves;
import '../pgn/pgn_reader.dart';
import '../tactics/game_headers.dart';
import '../tactics/game_ids.dart';
import '../tactics/own_side.dart';

/// How a game went for the user.
enum GameOutcome { won, lost, drawn, unfinished }

/// One of the user's own games, read for the book check: who they played
/// and how it went, and the main line as the positions it passed through.
///
/// [positions] has one more entry than [moves]: the position before each
/// move, then the one after the last. Both are [Fen.position] keys, so they
/// can be looked up in a `RepertoireIndex` as they are.
final class PlayedGame {
  const PlayedGame({
    required this.index,
    required this.id,
    required this.side,
    required this.opponent,
    required this.opponentElo,
    required this.outcome,
    required this.date,
    required this.playedAt,
    required this.moves,
    required this.positions,
  });

  /// Where the game is in the file it was read from, counting from zero.
  final int index;

  /// The id the game is filed under, or empty when it has none.
  final String id;

  /// The side the user played.
  final Side side;

  final String opponent;

  /// The opponent's rating as the site gave it, or empty.
  final String opponentElo;

  final GameOutcome outcome;

  /// `2026.09.20`, or empty when the game does not say.
  final String date;

  /// When it was played, as text that sorts: `2026.09.20 10:00:00`.
  final String playedAt;

  /// The main line, each move numbered as it would start a line: `6.f3`,
  /// `6...Nf6`.
  final List<LabelledMove> moves;

  /// The position before each move, then the one after the last.
  final List<String> positions;

  /// The words a search over the games looks through, lowercased.
  String get searchText => '$opponent $date'.toLowerCase();
}

/// One move of a [PlayedGame]'s main line.
typedef LabelledMove = ({String uci, String label});

/// Game [index] of a file of [username]'s games, or null when it is not
/// theirs to check: another player's, a variant, or one whose moves cannot
/// be read.
PlayedGame? readPlayedGame(
  String text, {
  required int index,
  required String username,
}) {
  final read = readGame(text);
  final tree = read.tree;
  final side = sideOf(read.tags, username);
  if (tree == null || side == null || !isStandardChess(read.tags)) {
    return null;
  }
  return playedGame(read.tags, tree, index: index, side: side, text: text);
}

/// The game [tags] and [tree] describe, as played by [side]: the game on
/// the board in the viewer, whose side is the one it is seen from. [text]
/// is the game's source, for its id and time.
PlayedGame playedGame(
  List<PgnHeader> tags,
  GameTree tree, {
  required int index,
  required Side side,
  String text = '',
}) {
  final opponentSide = side == Side.white ? 'Black' : 'White';
  final moves = <LabelledMove>[];
  final positions = [tree.rootFen.position];
  for (final node in tree.mainLine) {
    moves.add((uci: node.uci, label: numberedMoves([node])));
    positions.add(node.fen.position);
  }
  return PlayedGame(
    index: index,
    id: gameIdIn(text),
    side: side,
    opponent: _known(tagValue(tags, opponentSide)) ?? '?',
    opponentElo: _known(tagValue(tags, '${opponentSide}Elo')) ?? '',
    outcome: _outcome(tagValue(tags, 'Result'), side),
    date: _known(tagValue(tags, 'UTCDate') ?? tagValue(tags, 'Date')) ?? '',
    playedAt: playedAt(text),
    moves: List.unmodifiable(moves),
    positions: List.unmodifiable(positions),
  );
}

GameOutcome _outcome(String? result, Side side) =>
    switch ((result?.trim(), side)) {
      ('1-0', Side.white) || ('0-1', Side.black) => GameOutcome.won,
      ('0-1', Side.white) || ('1-0', Side.black) => GameOutcome.lost,
      ('1/2-1/2', _) => GameOutcome.drawn,
      _ => GameOutcome.unfinished,
    };

/// [value], or null when PGN says it is unknown: empty, `?`, or a date of
/// `????.??.??`.
String? _known(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed == '?' || trimmed == '????.??.??' ? null : trimmed;
}
