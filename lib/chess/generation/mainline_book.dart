import 'dart:math' as math;

import 'package:collection/collection.dart' show HeapPriorityQueue, mergeSort;
import 'package:dartchess/dartchess.dart' show Position, Side;

import '../fen.dart';
import 'eval.dart';
import 'legal_moves.dart';
import 'search.dart'
    show CancelSignal, LastPly, SearchProgress, SearchSnapshot, snapshotEvery;
import 'search_node.dart';
import 'search_result.dart';
import 'terminal.dart';

/// The ChessDB mainline book: the objectively best line, not the practical
/// one.
///
/// Nothing here weighs how likely anyone is to go wrong. At each of our
/// positions the book plays the move ChessDB scores best (a tie goes to the
/// move masters played most), but where the chapter it is for already has a
/// move ([MainlineConfig.pins]) it plays that one. At the opponent's it follows the replies
/// masters actually play there: the most played, and every other one met in
/// at least [MainlineConfig.replyFloor] of the games from the start, so a
/// King's Gambit is answered while the fifth choice at a side line's end is
/// not. It does so while the line is within [MainlineConfig.branchPlies] of
/// the start; past that it follows the most played alone, and where masters
/// never went the opponent too plays ChessDB's best, so each line runs on as
/// a single mainline until ChessDB knows no more or it is
/// [MainlineConfig.linePlies] long.
///
/// The result is a search tree like the expectimax search's, so the table,
/// Make lines and the saved tree read it the same way: one candidate at each
/// of our positions, the replies weighted by their share of the masters'
/// games (a lone ChessDB reply is all of it), and a position's value the
/// expected score of ChessDB's verdict — or the engine's, where ChessDB does
/// not know the position ([_Sources]). A masters' reply joins the book only
/// with a score, so none is ever counted as level for want of one. Example: after 1.e4 masters played
/// c5 in 600 games and e5 in 400 → replies at 0.6 and 0.4; each continues
/// with ChessDB's best for us.
///
/// It goes level by level, as the search does, so a stop — asked for,
/// ChessDB no longer answering ([StopReason.sourceUnavailable]) or the run
/// out of requests ([StopReason.nodeBudget]), which the result says —
/// leaves every line to the same depth and unexpanded positions a resume
/// goes on from. One position ChessDB did not answer is not an outage: it is
/// asked about up to [_asksEach] times, then left unexpanded while the rest is
/// built ([StopReason.unanswered]). Each position is walked with its [SearchPath], so a repetition is found against the whole line
/// that led to it, as the search finds one.

/// One move a database scores, from the side to move, packed centipawns.
typedef ScoredBookMove = ({String uci, int cp});

/// One reply masters played and in how many games.
typedef PracticeMove = ({String uci, int games});

/// What ChessDB said when asked about one position.
sealed class BookAnswer {
  const BookAnswer();
}

/// Its moves there, best first; none where it knows none.
final class BookMoves extends BookAnswer {
  const BookMoves(this.moves);

  final List<ScoredBookMove> moves;
}

/// This position went unanswered — a slow or refused request — while
/// ChessDB still answers the run: the position is left to do.
final class BookMissed extends BookAnswer {
  const BookMissed();
}

/// ChessDB stopped answering the run: the build stops with what it has.
final class BookLost extends BookAnswer {
  const BookLost();
}

/// ChessDB does not know the position and the engine could not answer
/// either: the position is left to do.
final class BookUnscored extends BookAnswer {
  const BookUnscored();
}

/// The run asked every question it was allowed: the build stops as a
/// search stops at its node budget.
final class BookSpent extends BookAnswer {
  const BookSpent();
}

final class MainlineConfig {
  const MainlineConfig({
    required this.side,
    this.branchPlies = defaultBranchPlies,
    this.linePlies = fullLinePlies,
    this.replyFloor = 0.01,
    this.minGames = 10,
    this.pins = const {},
  });

  /// How far the book branches on the opponent's choices when nobody said.
  static const defaultBranchPlies = 8;

  /// How long a line runs, in half-moves from the start.
  static const fullLinePlies = 40;

  /// The least branching depth past [plies] that follows a choice of the
  /// opponent's more, from a start with us to move when [oursToMove].
  static int nextBranch(int plies, {required bool oursToMove}) {
    final theirs = oursToMove ? 1 : 0;
    return plies + 1 + (plies - theirs).abs() % 2;
  }

  final Side side;

  /// More than one of the opponent's replies is followed only this many
  /// half-moves from the start.
  final int branchPlies;

  /// No line runs past this many half-moves from the start.
  final int linePlies;

  /// A reply met in a smaller share of the games from the start than this is
  /// followed only as the most played one of its position. The share is of
  /// all the masters' games there, not of the replies followed, and our own
  /// moves count as certain.
  final double replyFloor;

  /// A reply played fewer times than this is not a choice anyone recorded.
  final int minGames;

  /// The moves we have already decided on, by the position they are played
  /// from ([Fen.position]), in either spelling of a castle. Of several the
  /// one ChessDB scores best is played; one that names no legal move is
  /// ignored.
  final Map<String, Set<String>> pins;
}

/// Builds the book from [root], or goes on from [seed], a book built from
/// the same position before. [movesAt] is ChessDB's [BookAnswer] at a
/// position; one it could not give either leaves that position to do or
/// stops the build, keeping what it has, and the result says which.
/// [practiceAt] is the masters' replies, most played first. [engineAt] is
/// an engine's best move and its score where ChessDB knows nothing, null
/// where it could not say; without one a line ends there.
Future<SearchResult> buildMainlineBook({
  required Position root,
  required MainlineConfig config,
  required Future<BookAnswer> Function(Fen fen) movesAt,
  required Future<List<PracticeMove>> Function(Fen fen) practiceAt,
  Future<ScoredBookMove?> Function(Position position)? engineAt,
  SearchNode? seed,
  CancelSignal? isCancelled,
  LastPly? lastPly,
  void Function(SearchProgress progress)? onProgress,
  SearchSnapshot? onSnapshot,
}) async {
  final start = SearchPath.root(root);
  final top = seed == null ? _Node(start, null) : _adopt(seed, start);
  final sources = _Sources(config, movesAt, practiceAt, engineAt);
  await _markOwed(top, sources);
  final queue = HeapPriorityQueue(_nearestFirst)..addAll(top.unexpanded());
  var shown = DateTime.now();
  var level = queue.isEmpty ? 0 : queue.first.ply;
  var nodes = top.count();
  StopReason? stopped;
  var skipped = false;
  StopReason? missing;
  while (queue.isNotEmpty) {
    final node = queue.removeFirst();
    if (node.dropped) continue;
    if (isCancelled?.call() ?? false) {
      stopped = StopReason.cancelled;
      break;
    }
    if (lastPly?.call() case final last? when node.ply >= last) {
      skipped = true;
      continue;
    }
    if (node.ply > level) {
      level = node.ply;
      onSnapshot?.call(top.tree(config.side));
      shown = DateTime.now();
    }
    final held = node.count();
    final answer = await _expand(node, sources);
    if (answer is BookMissed && ++node.missed < _asksEach) {
      queue.add(node);
      continue;
    }
    if (answer is! BookMoves && !node.expanded && identical(node, top)) {
      return _noRoot(root, answer);
    }
    final gap = _gapIn(answer);
    if (answer is BookMissed || answer is BookUnscored) {
      missing = gap;
      continue;
    }
    stopped = gap;
    if (stopped != null) break;
    queue.addAll([
      for (final child in node.children)
        if (!child.node.adopted) child.node,
    ]);
    nodes += node.count() - held;
    onProgress?.call((
      nodes: nodes,
      depth: math.min(node.ply + 1, config.linePlies),
    ));
    if (DateTime.now().difference(shown) >= snapshotEvery) {
      onSnapshot?.call(top.tree(config.side));
      shown = DateTime.now();
    }
  }
  // An engine quit under its question by a pause has not failed.
  final paused = missing != null && (isCancelled?.call() ?? false);
  final reason =
      stopped ??
      (skipped ? StopReason.levelDone : null) ??
      (paused ? StopReason.cancelled : missing);
  final tree = top.tree(config.side);
  return reason == null
      ? SearchComplete(tree)
      : SearchIncomplete(tree: tree, reason: reason);
}

/// How often ChessDB is asked about one position before the build goes on
/// without it: an answer is late now and then.
const _asksEach = 3;

/// Shallowest first, so the build goes level by level from wherever a seed
/// left off, and within a level where most games come, so a stop leaves the
/// likeliest lines done.
int _nearestFirst(_Node a, _Node b) {
  final byPly = a.ply.compareTo(b.ply);
  return byPly != 0 ? byPly : b.reach.compareTo(a.reach);
}

/// Why [answer] leaves its position to do; null when it does not.
StopReason? _gapIn(BookAnswer answer) => switch (answer) {
  BookMoves() => null,
  BookLost() => StopReason.sourceUnavailable,
  BookSpent() => StopReason.nodeBudget,
  BookMissed() => StopReason.unanswered,
  BookUnscored() => StopReason.unscored,
};

/// A book with nothing in it: [answer] is why its first position has no move.
EvaluationFailed _noRoot(Position root, BookAnswer answer) => EvaluationFailed(
  fen: Fen(root.fen),
  reason: answer is BookUnscored
      ? 'ChessDB does not know it and Stockfish gave no answer.'
      : 'ChessDB did not answer.',
  tree: null,
);

/// Where the book's moves and scores come from.
final class _Sources {
  _Sources(this.config, this._movesAt, this.practiceAt, this._engineAt);

  final MainlineConfig config;
  final Future<BookAnswer> Function(Fen fen) _movesAt;
  final Future<List<PracticeMove>> Function(Fen fen) practiceAt;
  final Future<ScoredBookMove?> Function(Position position)? _engineAt;

  /// The engine's answers by position: a position scored and then played on
  /// from, or reached by another move order, asks nothing new.
  final _thought = <String, BookMoves>{};

  /// Our move by position, the first the book chose there. Another move
  /// order gets the same one, whatever ChessDB names first today among moves
  /// it scores the same.
  final _ourMoves = <String, String>{};

  /// Our move at [node]'s position as the book already has it.
  String? ourMove(_Node node) => _ourMoves[node.path.fen.position];

  /// Notes the move held at [node] when it is ours.
  void keep(_Node node) {
    if (!ours(node) || node.children.isEmpty) return;
    _ourMoves.putIfAbsent(
      node.path.fen.position,
      () => node.children.first.move.uci,
    );
  }

  /// The moves at [node], best first: ChessDB's, or the engine's one move
  /// where ChessDB knows none and the book [needs] one.
  Future<BookAnswer> at(_Node node) async {
    final answer = await _movesAt(node.path.fen);
    if (answer is! BookMoves || answer.moves.isNotEmpty) return answer;
    final ask = _engineAt;
    if (ask == null || !needs(node)) return answer;
    final key = node.path.fen.position;
    if (_thought[key] case final known?) return known;
    final move = await ask(node.position);
    if (move == null) return const BookUnscored();
    return _thought[key] = BookMoves([move]);
  }

  /// Whether a position ChessDB knows nothing of is the engine's to answer:
  /// one nothing has scored, the one the book starts from, and one the
  /// masters' replies lead to, where we need a move and have none. Past
  /// those a line ends where ChessDB does.
  bool needs(_Node node) =>
      _engineAt != null &&
      (node.eval == null ||
          (node.ply < config.linePlies &&
              pinned(node).isEmpty &&
              (node.ply == 0 ||
                  (ours(node) && node.ply <= config.branchPlies))));

  /// The moves already decided on at [node], by the tree's names.
  List<String> pinned(_Node node) {
    final pins = ours(node) ? config.pins[node.path.fen.position] : null;
    if (pins == null || pins.isEmpty) return const [];
    return [
      for (final move in legalMovesOf(node.position))
        if (pins.contains(move.uci) || pins.contains(move.move.uci)) move.uci,
    ];
  }

  bool ours(_Node node) => node.position.turn == config.side;

  /// The score of [node] from our side by [moves], best first.
  Eval scored(_Node node, ScoredBookMove move) =>
      Eval(move.cp).forUs(config.side, node.position.turn);
}

/// Works out [node]'s moves. Anything but [BookMoves] when a position could
/// not be answered; the node is left as it was, to do.
Future<BookAnswer> _expand(_Node node, _Sources sources) async {
  final config = sources.config;
  final over = terminalKind(node.position, node.path.history);
  if (over != null) {
    node
      ..terminal = over
      ..finish();
    return const BookMoves([]);
  }
  if (node.ply >= config.linePlies) {
    if (node.eval == null) {
      final answer = await _score(node, sources);
      if (answer is! BookMoves) return answer;
    }
    node.finish();
    return const BookMoves([]);
  }
  final answer = await sources.at(node);
  if (answer is! BookMoves) return answer;
  final moves = answer.moves;
  final chosen = await _chosen(node, moves, sources);
  if (chosen.isEmpty) {
    node.finish();
    return answer;
  }
  final before = {
    for (final child in node.children) child.move.uci: child.node,
  };
  final grown = [
    for (final reply in chosen)
      ?node.child(
        reply,
        // A masters' reply ChessDB does not score here is not worth what
        // the best move is: its own position is asked about below.
        switch (moves.where((m) => m.uci == reply.uci).firstOrNull) {
          final move? => sources.scored(node, move),
          null => null,
        },
        held: before,
      ),
  ];
  for (final child in grown) {
    if (child.node.eval != null) continue;
    final scored = await _score(child.node, sources);
    if (scored is! BookMoves) return scored;
  }
  if (moves.isNotEmpty) node.eval = sources.scored(node, moves.first);
  node
    ..children.clear()
    ..children.addAll(grown)
    ..finish();
  sources.keep(node);
  for (final gone in before.values) {
    gone.drop();
  }
  return answer;
}

/// Gives [node] the score of its own best move. One whose game is over needs
/// none.
Future<BookAnswer> _score(_Node node, _Sources sources) async {
  if (terminalKind(node.position, node.path.history) != null) {
    return const BookMoves([]);
  }
  final answer = await sources.at(node);
  if (answer case BookMoves(moves: [final best, ...])) {
    node.eval = sources.scored(node, best);
  }
  return answer;
}

/// A move the book follows: its [share] of the ones followed there, and the
/// share of all the games there it is [met] in.
typedef _Reply = ({String uci, double share, double met});

/// The moves the book follows at [node]: the move already decided on, or the
/// masters' replies where they have any, whether or not ChessDB knows the
/// position; else the best of [moves] alone; none where there are neither.
Future<List<_Reply>> _chosen(
  _Node node,
  List<ScoredBookMove> moves,
  _Sources sources,
) async {
  final pinned = sources.pinned(node);
  if (pinned.isNotEmpty) {
    final best = moves.where((move) => pinned.contains(move.uci)).firstOrNull;
    return [(uci: best?.uci ?? pinned.first, share: 1, met: 1)];
  }
  final replies = await _followed(node, sources);
  if (replies.isNotEmpty || moves.isEmpty) return replies;
  final fen = node.path.fen;
  final held = sources.ourMove(node);
  if (held != null && moves.any((move) => move.uci == held)) {
    return [(uci: held, share: 1, met: 1)];
  }
  final best = await _best(moves, node.position, fen, sources.practiceAt);
  return [(uci: best, share: 1, met: 1)];
}

/// The masters' replies the book follows at [node], most played first, past
/// the branching depth the first of them alone; none at our own position, at a
/// line's full length or where masters never went.
Future<List<_Reply>> _followed(_Node node, _Sources sources) async {
  final config = sources.config;
  if (sources.ours(node) || node.ply >= config.linePlies) return const [];
  final branches = node.ply < config.branchPlies;
  final practice = legalPractice(
    node.position,
    await sources.practiceAt(node.path.fen),
  );
  int games(Iterable<PracticeMove> moves) =>
      moves.fold(0, (sum, move) => sum + move.games);
  final all = games(practice);
  final taken = [
    for (final (index, move) in practice.indexed)
      if (move.games >= config.minGames &&
          (index == 0 ||
              branches && node.reach * (move.games / all) >= config.replyFloor))
        move,
  ];
  final followed = games(taken);
  return [
    for (final move in taken)
      (uci: move.uci, share: move.games / followed, met: move.games / all),
  ];
}

/// Marks the positions of an adopted book that this one goes further at: an
/// opponent's position where the masters play a reply it does not hold, being
/// deeper than it branched or met less often than it followed; one of ours
/// where a move has been decided on since; and a line's end the engine now
/// answers ([_Sources.needs]). Such a position is asked
/// about again in its turn, and until then keeps what it has. Works out how
/// often each position is met on the way, which a saved book does not say.
Future<void> _markOwed(_Node node, _Sources sources) async {
  final replies = await _followed(node, sources);
  final held = {for (final child in node.children) child.move.uci};
  final pinned = sources.pinned(node);
  sources.keep(node);
  if (node.expanded && node.terminal == null) {
    node.owed = pinned.isNotEmpty
        ? !pinned.any(held.contains)
        : replies.isEmpty
        ? held.isEmpty && sources.needs(node)
        : replies.any((reply) => !held.contains(reply.uci));
  }
  for (final child in node.children) {
    final reply = replies.where((r) => r.uci == child.move.uci).firstOrNull;
    final met = replies.isEmpty ? 1.0 : reply?.met ?? 0;
    child.node.reach = node.reach * met;
    await _markOwed(child.node, sources);
  }
}

/// [node], a position [plies] half-moves into a book whose lines ran to
/// [linePlies], as a book of its own goes on from it: a line that ended
/// there only for its length has more to follow from here, so its end is a
/// position still to do. One ChessDB knew nothing after stays an end.
SearchNode withLinesReopened(
  SearchNode node, {
  required int plies,
  int linePlies = MainlineConfig.fullLinePlies,
}) {
  if (plies <= 0) return node;
  SearchNode walk(SearchNode node, int ply) => switch (node) {
    HorizonNode(:final fen) when ply >= linePlies => FrontierNode(
      fen: fen,
      evalForUs: node.evaluated ? node.evalForUs : null,
    ),
    OurNode(:final candidates) => OurNode.over(
      fen: node.fen,
      evalForUs: node.evaluated ? node.evalForUs : null,
      candidates: [
        for (final c in candidates)
          CandidateMove(move: c.move, child: walk(c.child, ply + 1)),
      ],
    ),
    OpponentNode(:final replies) => OpponentNode.over(
      fen: node.fen,
      evalForUs: node.evaluated ? node.evalForUs : null,
      replies: [
        for (final r in replies)
          ReplyMove(
            move: r.move,
            probability: r.probability,
            child: walk(r.child, ply + 1),
          ),
      ],
    ),
    _ => node,
  };
  return walk(node, plies);
}

/// ChessDB's best move; of several it scores the same, the one masters
/// played most, then the first it named.
Future<String> _best(
  List<ScoredBookMove> moves,
  Position position,
  Fen fen,
  Future<List<PracticeMove>> Function(Fen fen) practiceAt,
) async {
  final tied = moves.where((m) => m.cp == moves.first.cp).toList();
  if (tied.length < 2) return moves.first.uci;
  final practice = legalPractice(position, await practiceAt(fen));
  int games(String uci) =>
      practice.where((p) => p.uci == uci).firstOrNull?.games ?? 0;
  tied.sort((a, b) => games(b.uci).compareTo(games(a.uci)));
  return tied.first.uci;
}

/// [practice] under the names ChessDB and the tree use, most played first.
/// Masters spell castling king onto rook (`e8h8`), ChessDB king to its square
/// (`e8g8`); both spellings are one move, their games added. A move not legal
/// here is dropped, so it takes no share of the replies.
List<PracticeMove> legalPractice(
  Position position,
  List<PracticeMove> practice,
) {
  final legal = legalMovesOf(position);
  final games = <String, int>{};
  for (final move in practice) {
    final named = _legal(legal, move.uci);
    if (named == null) continue;
    games.update(
      named.uci,
      (sum) => sum + move.games,
      ifAbsent: () => move.games,
    );
  }
  final named = [
    for (final MapEntry(:key, :value) in games.entries)
      (uci: key, games: value),
  ];
  mergeSort(named, compare: (a, b) => b.games.compareTo(a.games));
  return named;
}

/// The legal move [uci] names, castling spelled either way.
NamedMove? _legal(List<NamedMove> legal, String uci) =>
    legal.where((m) => m.uci == uci || m.move.uci == uci).firstOrNull;

/// A move of the book and where it leads.
typedef _Step = ({MoveRef move, double share, _Node node});

/// A position of the book while it is being built, with the way to it.
final class _Node {
  _Node(this.path, this.eval, {this.adopted = false});

  final SearchPath path;

  /// How often the masters' games from the start come here, our own moves
  /// and a reply only ChessDB gives counting as certain.
  double reach = 1;
  Position get position => path.position;
  int get ply => path.ply;

  /// ChessDB's verdict from our side, or the engine's, once known.
  Eval? eval;

  bool expanded = false;
  TerminalKind? terminal;

  /// Whether the node came with the book gone on from.
  final bool adopted;

  /// Whether the position is still to be given the replies this book
  /// branches at, though it holds one already.
  bool owed = false;

  /// How often ChessDB left this position unanswered.
  int missed = 0;

  /// Nothing is left to do here.
  void finish() {
    expanded = true;
    owed = false;
  }

  /// Whether the book no longer comes here.
  bool dropped = false;

  void drop() {
    dropped = true;
    for (final child in children) {
      child.node.drop();
    }
  }

  final children = <_Step>[];

  /// [reply] played here, going on from where the book is when it is one of
  /// the moves [held], and taking it from them. Null when it is not legal.
  _Step? child(_Reply reply, Eval? eval, {required Map<String, _Node> held}) {
    final legal = _legal(legalMovesOf(position), reply.uci);
    if (legal == null) return null;
    final (next, san) = position.makeSan(legal.move);
    final node = held.remove(legal.uci) ?? _Node(path.next(next), eval);
    return (
      move: MoveRef(uci: legal.uci, san: san),
      share: reply.share,
      node: node..reach = reach * reply.met,
    );
  }

  Iterable<_Node> unexpanded() sync* {
    if (!expanded || owed) yield this;
    for (final child in children) {
      yield* child.node.unexpanded();
    }
  }

  int count() => children.fold(1, (sum, child) => sum + child.node.count());

  SearchNode tree(Side side) {
    final fen = path.fen;
    if (!expanded) return FrontierNode(fen: fen, evalForUs: eval);
    if (terminal case final kind?) {
      return TerminalNode(
        fen: fen,
        evalForUs: eval,
        kind: kind,
        ourTurn: position.turn == side,
      );
    }
    if (children.isEmpty) return HorizonNode(fen: fen, evalForUs: eval);
    if (position.turn == side) {
      return OurNode.over(
        fen: fen,
        evalForUs: eval,
        candidates: [
          for (final child in children)
            CandidateMove(move: child.move, child: child.node.tree(side)),
        ],
      );
    }
    return OpponentNode.over(
      fen: fen,
      evalForUs: eval,
      replies: [
        for (final child in children)
          ReplyMove(
            move: child.move,
            probability: child.share,
            child: child.node.tree(side),
          ),
      ],
    );
  }
}

/// [node], a book built before from [path]'s position, as nodes to go on
/// from. A repetition in the old book may still be playable on this path.
_Node _adopt(SearchNode node, SearchPath path) {
  final built = _Node(
    path,
    node.evaluated ? node.evalForUs : null,
    adopted: true,
  );
  void follow(MoveRef move, double share, SearchNode child) {
    final legal = _legal(legalMovesOf(path.position), move.uci);
    if (legal == null) return;
    final next = path.next(path.position.play(legal.move));
    built.children.add((move: move, share: share, node: _adopt(child, next)));
  }

  switch (node) {
    case FrontierNode():
      return built;
    case TerminalNode():
      built.terminal = terminalKind(path.position, path.history);
      if (built.terminal == null) return built;
    case HorizonNode():
      // A stopped book's file calls every line of full length ended before
      // the book has looked whether the game is.
      built.terminal = terminalKind(path.position, path.history);
    case OurNode(:final candidates):
      for (final candidate in candidates) {
        follow(candidate.move, 1, candidate.child);
      }
    case OpponentNode(:final replies):
      for (final reply in replies) {
        follow(reply.move, reply.probability, reply.child);
      }
  }
  built.expanded = true;
  return built;
}
