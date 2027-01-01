import 'package:collection/collection.dart' show HeapPriorityQueue;
import 'package:dartchess/dartchess.dart' show NormalMove, Side;

import '../../chess/fen.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/tree_edit.dart';
import '../../chess/uci_move.dart';
import 'walked_book.dart';

/// How likely the opponent is to play each legal move at [fen], as standard
/// UCI to a share summing to one, or null when the model cannot say.
typedef ReplyShares = Future<Map<String, double>?> Function(Fen fen);

/// A position the book reaches often enough to need an answer and has none
/// for.
///
/// [reach] is how often a game that starts at the chapter's root gets here:
/// the product of the opponent's shares along the way, our own moves
/// counting as certain because we choose them. Every position is a
/// [Fen.position], so the order of moves that led there does not matter.
sealed class Gap {
  const Gap({required this.at, required this.unanswered, required this.reach});

  /// The last position the book holds on the way to the gap.
  final String at;

  /// The position it is our move in and the book says nothing.
  final String unanswered;

  final double reach;
}

/// The opponent plays [uci] at [at] often enough, and the book has no line
/// for it.
final class MissingReply extends Gap {
  const MissingReply({
    required super.at,
    required super.unanswered,
    required super.reach,
    required this.uci,
    required this.san,
  });

  /// Standard UCI, as the model names moves.
  final String uci;

  final String san;
}

/// It is our move at [at], often enough, and every line there stops.
final class DeadEnd extends Gap {
  const DeadEnd({required super.at, required super.reach})
    : super(unanswered: at);
}

/// A move of the opponent's as it is written, `4.` and `O-O`, and how often
/// they play it where they do.
typedef Reply = ({String number, String san, double share});

/// What a walk over a book found, asked by position.
final class GapWalk {
  GapWalk._(this.book, this._root, this._spots, this._asked, this._unanswered);

  /// The chapters walked: what counted as an answer.
  final WalkedBook book;

  final String _root;
  final Map<String, _Spot> _spots;
  final int _asked;
  final int _unanswered;
  final _gapsFrom = <String, List<Gap>>{};

  /// How many positions the model was asked about, and how many of those it
  /// could not answer; their replies are not gaps, they are unknown.
  int get positionsAsked => _asked;
  int get positionsUnanswered => _unanswered;

  /// The gaps from where the chapter starts, and how much is covered there.
  List<Gap> get gaps => gapsFrom(_root);
  double? get covered => coveredAt(_root);

  /// How often each position the walk went through is reached, by the
  /// likeliest way there; a rarer one than the floor is not among them.
  Iterable<MapEntry<String, double>> get reached =>
      _spots.entries.map((entry) => MapEntry(entry.key, entry.value.reach));

  double? reachOf(String position) => _spots[position]?.reach;

  /// The reply that comes to [position] most often; null where the walk
  /// started there or never came.
  Reply? replyTo(String position) {
    final spot = _spots[position];
    final by = spot?.by;
    if (spot == null || by == null) return null;
    final fen = spot.fen;
    return (
      number: fen.whiteToMove ? '${fen.fullMove - 1}...' : '${fen.fullMove}.',
      san: by.$3,
      share: spot.reach / by.$1.reach,
    );
  }

  /// The move of ours at [position] that comes into the book by another order
  /// of moves, where the book has none written there; null for the rest.
  MoveNode? intoBook(String position) => _spots[position]?.into;

  /// How much of what the opponent plays on from [position] is answered.
  ///
  /// Where the open chapter has two moves of ours the weaker one counts,
  /// since both are there to be played; in the chapters it leads into, the
  /// best one does, since a gap another move of ours avoids is none.
  /// Replies below the floor are left out. Null where the walk did not go,
  /// and where the model left a position on the way unanswered.
  double? coveredAt(String position) => _spots[position]?.covered;

  /// The gap that is [position] unanswered, or null.
  Gap? gapAt(String position) => _spots[position]?.gap;

  /// The gaps on from [position], most reached first; none where the walk
  /// did not go.
  List<Gap> gapsFrom(String position) => _gapsFrom[position] ??= () {
    final found = <Gap>[];
    final seen = <_Spot>{};
    final ahead = [?_spots[position]];
    while (ahead.isNotEmpty) {
      final spot = ahead.removeLast();
      if (!seen.add(spot)) continue;
      if (spot.gap case final gap?) found.add(gap);
      ahead.addAll(spot.followed);
    }
    found.sort((a, b) {
      final often = b.reach.compareTo(a.reach);
      return often != 0 ? often : a.unanswered.compareTo(b.unanswered);
    });
    return List<Gap>.unmodifiable(found);
  }();
}

/// What the model's moves lead to, kept between walks: a chapter walked
/// again after an edit plays no move it has played before.
final class PlayedReplies {
  final _after = <String, MoveNode?>{};
  final _over = <String, bool>{};
  final _ours = <String, List<MoveNode>>{};

  MoveNode? _play(_Spot spot, String uci) =>
      _after.putIfAbsent('${spot.position} $uci', () {
        final move = parseUci(uci);
        return move == null ? null : moveNode(spot.fen, move);
      });

  /// Every move of ours at [spot].
  List<MoveNode> _choices(_Spot spot) =>
      _ours[spot.position] ??= everyMove(spot.fen);

  bool _isOver(_Spot spot) => _over.putIfAbsent(
    spot.position,
    () => positionOf(spot.fen)?.isGameOver ?? false,
  );
}

/// Walks [book] as [side]'s from [root] and finds where it has no answer to
/// what comes up at least as often as [floor].
///
/// At our move the open chapter's moves are followed, and where it has none
/// those of the rest of the book, each with the reach it arrived with; where
/// nothing is written, a move that comes to a position the book holds by
/// another order of moves. A position with none is a gap. At the opponent's move each reply the model
/// gives is followed with its share of the reach, into whichever chapter
/// answers it. Each position is walked once, from the likeliest way there,
/// so a book of a thousand lines costs one model answer per opponent
/// position the player could plausibly meet, not one per line.
///
/// [overtaken] is asked after every model answer; once it says so the walk
/// stops and answers null, so a chapter edited mid-walk never gets a report
/// about the version before.
Future<GapWalk?> walkGaps({
  required Fen root,
  required WalkedBook book,
  required Side side,
  required double floor,
  required ReplyShares shares,
  required bool Function() overtaken,
  PlayedReplies? played,
}) => _Walk(
  book,
  side,
  floor,
  shares,
  overtaken,
  played ?? PlayedReplies(),
).from(root);

/// A position on the way, with what follows it.
final class _Spot {
  _Spot(this.fen, this.position, {required this.ours});

  final Fen fen;
  final String position;
  final bool ours;

  double reach = 0;
  bool walked = false;

  /// What each move leads to and its share: the opponent's, or one for a
  /// move of ours.
  final next = <(_Spot, double)>[];

  /// The moves of ours here are the open chapter's.
  bool own = false;

  /// The model could not say what is played here.
  bool unknown = false;

  Gap? gap;

  /// The moves of ours no line writes here that come to one all the same.
  List<MoveNode> transposing = const [];

  /// The one of those that counts.
  MoveNode? into;

  /// The reply that comes here most often, and from where.
  (_Spot, String, String)? by;

  double? covered;

  /// The spots after the moves that count.
  List<_Spot> followed = const [];
}

final class _Walk {
  _Walk(
    this.book,
    this.side,
    this.floor,
    this.shares,
    this.overtaken,
    this.played,
  );

  final WalkedBook book;
  final Side side;
  final double floor;
  final ReplyShares shares;
  final bool Function() overtaken;
  final PlayedReplies played;

  final spots = <String, _Spot>{};

  /// Most often reached first, then first come: a spot taken from here has
  /// its reach for good.
  final _ahead = HeapPriorityQueue<(double, int, _Spot)>((a, b) {
    final often = b.$1.compareTo(a.$1);
    return often != 0 ? often : a.$2.compareTo(b.$2);
  });
  var _queued = 0;
  var _asked = 0;
  var _unanswered = 0;

  Future<GapWalk?> from(Fen root) async {
    if (overtaken()) return null;
    final start = _reached(root, 1);
    while (_ahead.isNotEmpty) {
      final (_, _, spot) = _ahead.removeFirst();
      if (spot.walked) continue;
      spot.walked = true;
      if (spot.ours) {
        _ours(spot);
      } else if (!await _theirs(spot)) {
        return null;
      }
    }
    _cover();
    return GapWalk._(book, start.position, spots, _asked, _unanswered);
  }

  _Spot _reached(Fen fen, double reach, {(_Spot, String, String)? by}) {
    final position = fen.position;
    final spot = spots[position] ??= _Spot(
      fen,
      position,
      ours: fen.whiteToMove == (side == Side.white),
    );
    if (reach > spot.reach) {
      spot
        ..reach = reach
        ..by = by;
      _ahead.add((reach, _queued++, spot));
    }
    return spot;
  }

  void _ours(_Spot spot) {
    final (:moves, :own) = book.movesAt(spot.position);
    spot.own = own;
    for (final move in moves) {
      spot.next.add((_reached(move.node.fen, spot.reach), 1));
    }
    if (moves.isNotEmpty || played._isOver(spot)) return;
    spot.transposing = book.comingBack(played._choices(spot));
    for (final node in spot.transposing) {
      spot.next.add((_reached(node.fen, spot.reach), 1));
    }
    if (spot.transposing.isNotEmpty) return;
    spot.gap = switch (spot.by) {
      (final before, final uci, final san) when !book.holds(spot.position) =>
        MissingReply(
          at: before.position,
          unanswered: spot.position,
          reach: spot.reach,
          uci: uci,
          san: san,
        ),
      _ => DeadEnd(at: spot.position, reach: spot.reach),
    };
  }

  /// False once overtaken.
  Future<bool> _theirs(_Spot spot) async {
    if (played._isOver(spot)) return true;
    _asked++;
    final answer = await shares(spot.fen);
    if (overtaken()) return false;
    if (answer == null) {
      _unanswered++;
      spot.unknown = true;
      return true;
    }
    for (final MapEntry(key: uci, value: share) in answer.entries) {
      final onward = spot.reach * share;
      if (onward < floor) continue;
      final node = played._play(spot, uci);
      if (node == null) continue;
      final next = _reached(node.fen, onward, by: (spot, uci, node.san));
      spot.next.add((next, share));
    }
    return true;
  }

  /// Works out what is covered at every spot from the spots after it.
  ///
  /// A line can come round to where it was, so the spots are no order in
  /// which each comes after all it depends on. Every spot therefore starts
  /// as covered whole, but for the gaps, and is worked out again from the
  /// spots after it until nothing changes. A gap takes from the spots that
  /// lead to it, so values only ever go down, and they are never below
  /// nothing: the rounds come to rest. Starting from covered is what makes a
  /// game that only repeats leave nothing open: with A leading to B and B
  /// back to A, neither can lose anything unless a gap takes it, whereas
  /// started from nothing each would wait for the other for good. Round a
  /// loop a loss shrinks each time by the share of games that go round it,
  /// so what is left under [_settled] is dropped rather than followed for
  /// ever.
  void _cover() {
    // A spot's moves mostly lead to ones found after it.
    final back = spots.values.toList().reversed.toList();
    for (final spot in back) {
      spot.covered = spot.unknown ? null : (spot.gap == null ? 1 : 0);
    }
    for (var changed = true; changed;) {
      changed = false;
      for (final spot in back) {
        final was = spot.covered;
        if (was == null || spot.gap != null || spot.next.isEmpty) continue;
        final now = _coveredAfter(spot);
        if (now != null && was - now < _settled) continue;
        spot.covered = now;
        changed = true;
      }
    }
    for (final spot in back) {
      final all = [for (final (next, _) in spot.next) next];
      spot.followed = spot.ours && !spot.own && all.isNotEmpty
          ? [_best(all)]
          : all;
      spot.into = spot.transposing
          .where((node) => node.fen.isAt(spot.followed.first.position))
          .firstOrNull;
    }
  }

  /// Less than any share the pane could show.
  static const _settled = 1e-9;

  double? _coveredAfter(_Spot spot) {
    if (spot.ours) {
      return spot.own
          ? _weakest(spot.next)
          : _best([for (final (next, _) in spot.next) next]).covered;
    }
    var open = 0.0;
    for (final (next, share) in spot.next) {
      final covered = next.covered;
      if (covered == null) return null;
      open += share * (1 - covered);
    }
    return (1 - open).clamp(0.0, 1.0);
  }

  double? _weakest(List<(_Spot, double)> choices) {
    var weakest = 1.0;
    for (final (choice, _) in choices) {
      final covered = choice.covered;
      if (covered == null) return null;
      if (covered < weakest) weakest = covered;
    }
    return weakest;
  }

  /// The first of the best covered; one the model cannot say of comes last.
  _Spot _best(List<_Spot> choices) => choices.reduce(
    (best, choice) =>
        (choice.covered ?? -1) > (best.covered ?? -1) ? choice : best,
  );
}

/// Which of [siblings] plays the model's move [uci] from [fen], or −1.
///
/// The model names castling king to destination (`e1g1`); the tree, through
/// dartchess, names it king to rook (`e1h1`). The position knows which is
/// which, so the model's spelling is normalised before the two are compared.
int indexOfReply(Fen fen, List<MoveNode> siblings, String uci) {
  final move = parseUci(uci);
  final position = positionOf(fen);
  if (move == null || position == null) return -1;
  final spelled = move is NormalMove ? position.normalizeMove(move).uci : uci;
  return siblings.indexWhere((node) => node.uci == spelled || node.uci == uci);
}
