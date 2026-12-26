import 'dart:math' as math;

import 'package:dartchess/dartchess.dart' show Side;

import '../../chess/fen.dart';
import '../../chess/pgn/game_tree.dart' show MoveNode;
import '../../chess/pgn/tree_edit.dart' show moveNode;
import '../../chess/uci_move.dart';
import 'player_games.dart';

/// How many of their games reached a position, and how they went for them.
typedef LikelyRecord = ({int games, int wins, int draws, int losses});

/// A move: where it was played and what it was.
typedef PlayedMove = ({Fen from, String uci});

/// How the games came to a position in the order most of them had: the moves,
/// the last of them, and the first of those games.
typedef PlayedOrder = ({List<String> sans, PlayedMove last, int game});

/// How likely the person is to go on to one position from each on the way
/// there ([Fen.position]) when the user plays for it, and the move the user
/// plays for it at each of their own turns, by UCI.
typedef WayTo = ({Map<String, double> chances, Map<String, String> ours});

/// The person's games of one colour, as the walk through the book asks them.
abstract interface class TheirGames {
  /// How many of the games there are.
  int get count;

  /// The moves played at [fen], by UCI, with how many games played each, the
  /// most played first.
  Map<String, int> movesAt(Fen fen);

  /// The games that reached [fen].
  LikelyRecord at(Fen fen);

  /// How games from the first move come to [fen], by replies played [atLeast]
  /// so many times; null when none does.
  WayTo? wayTo(Fen fen, {int atLeast = 1});

  /// How games from the first move came to [fen], or those of them that came
  /// by the move [last]; null when none did.
  PlayedOrder? orderTo(Fen fen, {PlayedMove? last});
}

/// [uci] played from [fen].
MoveNode? played(Fen fen, String uci) {
  final move = parseUci(uci);
  return move == null ? null : moveNode(fen, move);
}

/// Nobody's games.
final class NoGames implements TheirGames {
  const NoGames();

  @override
  int get count => 0;
  @override
  Map<String, int> movesAt(Fen fen) => const {};
  @override
  LikelyRecord at(Fen fen) => (games: 0, wins: 0, draws: 0, losses: 0);
  @override
  WayTo? wayTo(Fen fen, {int atLeast = 1}) => null;
  @override
  PlayedOrder? orderTo(Fen fen, {PlayedMove? last}) => null;
}

/// The games of a corpus that the filters keep.
final class CorpusGames implements TheirGames {
  CorpusGames(this._corpus, this._side, Iterable<int> kept)
    : _kept = kept.toSet();

  final PlayerCorpus _corpus;
  final Side _side;
  final Set<int> _kept;

  /// How many plies later than its own a position may be come to.
  static const _detour = 4;

  @override
  int get count => _kept.length;

  @override
  Map<String, int> movesAt(Fen fen) => {
    for (final (uci, games) in _moves(fen, _kept)) uci: games.length,
  };

  /// The moves of [among] at [fen], the most played first.
  List<(String, List<int>)> _moves(Fen fen, Set<int> among) => [
    for (final MapEntry(key: uci, value: games)
        in _corpus.openings.gamesAt(fen).entries)
      if (games.where(among.contains).toList() case final own
          when own.isNotEmpty)
        (uci, own),
  ]..sort((a, b) => b.$2.length.compareTo(a.$2.length));

  @override
  LikelyRecord at(Fen fen) {
    final at = _corpus.at(fen, _side)?.among(_kept, _corpus.games);
    return (
      games: at?.count ?? 0,
      wins: at?.wins ?? 0,
      draws: at?.draws ?? 0,
      losses: at?.losses ?? 0,
    );
  }

  Set<int> _thatReached(Fen fen) =>
      _corpus.at(fen, _side)?.games.intersection(_kept) ?? const {};

  @override
  WayTo? wayTo(Fen fen, {int atLeast = 1}) {
    final there = _thatReached(fen);
    if (there.isEmpty) return null;
    final chances = <String, double>{};
    final ours = <String, String>{};
    double from(Fen at) {
      final position = at.position;
      if (fen.isAt(position)) return 1;
      if (at.ply >= fen.ply + _detour) return 0;
      if (chances[position] case final known?) return known;
      chances[position] = 0;
      final all = movesAt(at);
      final total = all.values.fold(0, (sum, games) => sum + games);
      final theirs = at.whiteToMove == (_side == Side.white);
      var chance = 0.0;
      for (final (uci, _) in _moves(at, there)) {
        if (theirs && all[uci]! < atLeast) continue;
        final after = played(at, uci)?.fen;
        final onward = after == null ? 0.0 : from(after);
        if (theirs) {
          chance += onward * all[uci]! / total;
        } else if (onward > 0) {
          // The one most of the games that came there had, not the one that
          // a few of them all came by.
          ours[position] = uci;
          chance = onward;
          break;
        }
      }
      return chances[position] = chance;
    }

    return from(Fen.initial) == 0 ? null : (chances: chances, ours: ours);
  }

  @override
  PlayedOrder? orderTo(Fen fen, {PlayedMove? last}) {
    final by = last == null
        ? null
        : _corpus.openings.gamesAt(last.from)[last.uci]?.toSet() ?? const {};
    final whole = {
      for (final game in _thatReached(fen))
        if (_corpus.games[game].tag('FEN').isEmpty)
          if (by == null || by.contains(game)) game,
    };
    bool isLast(PlayedMove move) =>
        last == null ||
        move.uci == last.uci && move.from.isAt(last.from.position);
    var most = const <int>[];
    PlayedOrder? order;
    void follow(Fen at, List<String> sans, PlayedMove? by, List<int> games) {
      if (games.length <= most.length) return;
      if (by != null && fen.isAt(at.position) && isLast(by)) {
        most = games;
        // The games are numbered the newest first.
        order = (sans: sans, last: by, game: games.reduce(math.min));
        return;
      }
      if (at.ply >= fen.ply + _detour) return;
      for (final (uci, own) in _moves(at, games.toSet())) {
        final node = played(at, uci);
        if (node == null) continue;
        follow(node.fen, [...sans, node.san], (from: at, uci: uci), own);
      }
    }

    follow(Fen.initial, const [], null, whole.toList());
    return order;
  }
}
