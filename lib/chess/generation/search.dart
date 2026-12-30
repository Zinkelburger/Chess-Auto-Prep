import 'package:dartchess/dartchess.dart' show Position;

import '../fen.dart';
import '../pgn/tree_edit.dart' show positionOf;
import 'eval.dart';
import 'legal_moves.dart';
import 'search_config.dart';
import 'search_node.dart';
import 'search_result.dart';
import 'sources.dart';
import 'terminal.dart';

/// Asked before every expansion. Returning true stops the search where it is;
/// it never abandons work in flight, so an evaluation already asked for is
/// still waited for and thrown away.
typedef CancelSignal = bool Function();

/// How far a search has got, told after every expansion: the nodes the tree
/// holds and the deepest ply expanded so far.
typedef SearchProgress = ({int nodes, int depth});

/// How much of the level under way is done, told as each of its positions
/// is: [done] of the [of] positions the level has to expand.
typedef LevelProgress = void Function(int done, int of);

/// The ply no node at or past is expanded, asked before every expansion;
/// null while there is none. The search goes level by level, so a cap set
/// while it runs lets the level under way finish and stops there.
typedef LastPly = int? Function();

/// The tree as it stands, handed out each time the search starts a deeper
/// level — every position above it is expanded, so what it says about the
/// moves near the root is already worth reading — and every
/// [snapshotEvery] within a long level.
typedef SearchSnapshot = void Function(SearchNode tree);

const snapshotEvery = Duration(seconds: 2);

/// Searches from [root] and returns the tree it found.
///
/// The recurrence, all of it, in expected score for [SearchConfig.side]:
/// a finished game is worth 1, 0.5 or 0; a position at the horizon is worth
/// the logistic [expectedScore] of the engine's fixed-depth verdict; one of
/// our positions is worth the best of the moves the loss window admitted, or
/// of the shortlist when [SearchConfig.maxOurMoves] keeps one; one of the
/// opponent's is worth the average of the replies the model makes
/// likely, weighted by it — every reply with positive probability, or the
/// likeliest ones renormalised when [SearchConfig.replyMass] or
/// [SearchConfig.maxReplies] cuts the rest.
///
/// A six-node example, White to move, horizon two, loss limit 200: we play
/// the two moves the window keeps; against the first the opponent has one
/// reply that reaches +80 (worth 0.573) and against the second two replies
/// at −10 and +300, half each (0.491 and 0.751, so 0.621). The second move
/// is worth more, so the root is worth 0.621 and exports that move.
///
/// The shallowest unexpanded node always goes first, so a search that runs
/// out of budget or is cancelled comes back level by level rather than one
/// deep line: every move at the root is answered before any reply to them is,
/// and the root's provisional bounds therefore say something about the whole
/// choice instead of about the one line that happened to be explored.
///
/// Expansions are committed whole. A cancel or a budget that lands in the
/// middle of one leaves the node it was expanding untouched — a frontier
/// node with the engine's estimate and the full [0, 1] bounds — rather than
/// half its legal moves or part of a probability distribution.
Future<SearchResult> buildSearchTree({
  required Position root,
  required SearchConfig config,
  required PositionEvaluator evaluator,
  required OpponentPolicy policy,
  CandidateSource? candidates,
  CancelSignal isCancelled = _neverCancelled,
  LastPly? lastPly,
  void Function(SearchProgress progress)? onProgress,
  LevelProgress? onLevel,
  SearchSnapshot? onSnapshot,
  SearchNode? seed,
}) => _Search(
  config: config,
  evaluator: evaluator,
  policy: policy,
  candidates: candidates,
  isCancelled: isCancelled,
  lastPly: lastPly,
  onProgress: onProgress,
  onLevel: onLevel,
  onSnapshot: onSnapshot,
).run(root, seed);

bool _neverCancelled() => false;

/// What one position turned out to be, before anything below it is
/// expanded: the leaf it is for now, or why the engine could not score it.
///
/// The engine answers for a whole node's children at once, so a failure is
/// carried back with its position rather than recorded where it happened;
/// whichever answer arrives first, the search reports the first move in
/// order that failed.
sealed class _Leaf {
  const _Leaf();
}

final class _Scored extends _Leaf {
  const _Scored(this.node);

  final SearchNode node;
}

final class _Unscored extends _Leaf {
  const _Unscored(this.reason);

  final String reason;
}

/// Why the search stopped, once it has.
sealed class _Stop {
  const _Stop();
}

final class _Requested extends _Stop {
  const _Requested(this.reason);

  final StopReason reason;
}

final class _PolicyFailed extends _Stop {
  const _PolicyFailed(this.fen, this.reason);

  final Fen fen;
  final String reason;
}

final class _EvaluationFailed extends _Stop {
  const _EvaluationFailed(this.fen, this.reason);

  final Fen fen;
  final String reason;
}

/// One run of [buildSearchTree]. Everything it mutates — why it stopped and
/// how much of the budget is gone — belongs to the one run and dies with it.
final class _Search {
  _Search({
    required this.config,
    required this.evaluator,
    required this.policy,
    required this.candidates,
    required this.isCancelled,
    required this.lastPly,
    required this.onProgress,
    required this.onLevel,
    required this.onSnapshot,
  });

  final SearchConfig config;
  final PositionEvaluator evaluator;
  final OpponentPolicy policy;
  final CandidateSource? candidates;
  final CancelSignal isCancelled;
  final LastPly? lastPly;
  final void Function(SearchProgress progress)? onProgress;
  final LevelProgress? onLevel;
  final SearchSnapshot? onSnapshot;

  _Stop? _stop;

  /// The deepest ply an expansion has reached.
  int _deepest = 0;

  /// The ply of the level last handed to [onSnapshot].
  int _level = 0;
  final _sinceSnapshot = Stopwatch()..start();

  /// How long the run has held the isolate since it last let it go. Every
  /// caller runs the search on the window's isolate, so restoring a saved
  /// tree and expanding it both hand a turn back after a frame's worth.
  final _sinceYield = Stopwatch()..start();

  /// Nodes in the tree so far, the root included, the way the old builder
  /// counts them.
  int _nodes = 1;

  /// Restored nodes of ours asked for more moves than were saved. Each keeps
  /// its saved moves attached until a top-up of the missing ones is whole.
  final _topUp = <PendingNode>{};

  Future<SearchResult> run(Position root, SearchNode? seed) async {
    final path = SearchPath.root(root);
    final leaf = seed == null ? await _leaf(path) : _Scored(seed);
    if (leaf case _Unscored(:final reason)) {
      _stop = _EvaluationFailed(path.fen, reason);
    }
    final start = seed != null
        ? await _restore(path, seed)
        : leaf is _Scored
        ? PendingNode(path, leaf.node)
        : null;
    if (start != null) await _expandByDepth(start);
    // Stopped with nothing left to do is finished, whenever it was asked.
    if (_stop is _Requested && start != null && _settled(start)) _stop = null;
    // The engine failing on the root position is the one way a search ends
    // with no tree at all; every other failure still hands back what it had.
    final tree = start == null ? null : assembleTree(start);
    return switch (_stop) {
      _PolicyFailed(:final fen, :final reason) => PolicyMissing(
        fen: fen,
        reason: reason,
        tree: tree,
      ),
      _EvaluationFailed(:final fen, :final reason) => EvaluationFailed(
        fen: fen,
        reason: reason,
        tree: tree,
      ),
      _Requested(:final reason) => SearchIncomplete(
        tree: tree!,
        reason: reason,
      ),
      null => SearchComplete(tree!),
    };
  }

  /// Reuses complete expansions and scores, while rebuilding path history.
  /// A deeper resume turns old horizon leaves into frontier leaves.
  ///
  /// A saved node nobody scored — the C builder never scores its root or
  /// the replies it attaches — is scored here when the restored tree will
  /// value it where it stands; one whose saved moves come back with it is
  /// valued from them and stays unscored.
  Future<PendingNode> _restore(SearchPath path, SearchNode saved) async {
    if (_holding) await _letGo();
    if (saved.fen != path.fen && !_samePosition(saved.fen, path.fen)) {
      throw const FormatException('Saved search position is not this one.');
    }
    final kind = terminalKind(path.position, path.history);
    final beyond =
        (config.horizonPlies != null && path.ply >= config.horizonPlies!) ||
        path.reach < config.replyFloor;
    // A draw by repetition was one on the path that led to it, and its level
    // score is the draw's: on another path no engine has spoken yet.
    var eval = saved.evaluated && saved is! TerminalNode
        ? saved.evalForUs
        : null;
    if (kind == null && eval == null && (beyond || !_hasMoves(saved))) {
      // A stopped search leaves the rest unscored for the next resume.
      if (!_stopping()) eval = await _scored(path);
      if (eval == null) {
        return PendingNode(path, FrontierNode(fen: path.fen, evalForUs: null));
      }
    }
    final leaf = kind != null
        ? _terminal(path, kind)
        : beyond
        ? HorizonNode(fen: path.fen, evalForUs: eval)
        : FrontierNode(fen: path.fen, evalForUs: eval);
    final pending = PendingNode(path, leaf);
    if (path.ply > _deepest) _deepest = path.ply;
    if (kind != null || beyond) return pending;
    final legal = {
      for (final move in legalMovesOf(path.position)) move.uci: move,
    };
    Future<PendingNode> child(MoveRef move, SearchNode node, double share) {
      final named = legal[move.uci];
      if (named == null) {
        throw const FormatException('Saved search contains an illegal move.');
      }
      _nodes++;
      return _restore(_play(path, named, share: share).$2, node);
    }

    final pinned = saved is OurNode
        ? _pinned(path, legal.values.toList())
        : const <NamedMove>[];
    // A saved choice the pins have since replaced is made again.
    if (saved is OurNode &&
        pinned.isNotEmpty &&
        !_comparesPins(path) &&
        !_sameMoves(saved.candidates, pinned)) {
      return pending;
    }
    pending.expansion = switch (saved) {
      OurNode(:final candidates) => OurMoves([
        for (final c in candidates) (c.move, await child(c.move, c.child, 1)),
      ]),
      OpponentNode(:final replies, :final repliesFrom) => Replies([
        for (final r in replies)
          (r.move, r.probability, await child(r.move, r.child, r.probability)),
      ], from: repliesFrom),
      _ => null,
    };
    if (saved is OurNode &&
        config.maxOurMoves != null &&
        path.ply < 2 &&
        _owesMoves(path, saved, pinned, legal: legal.length)) {
      _topUp.add(pending);
    }
    return pending;
  }

  /// Whether [saved], now one of the first moves of the search, holds fewer
  /// moves than one searched there afresh: a deeper shortlist promoted to
  /// the root, a root asked for more moves, a pin it lacks, or pins alone,
  /// which were played there without asking the engine for its own best. The
  /// saved ones stay attached meanwhile, so a stop before the top-up is
  /// whole keeps them.
  bool _owesMoves(
    SearchPath path,
    OurNode saved,
    List<NamedMove> pinned, {
    required int legal,
  }) {
    final held = {for (final c in saved.candidates) c.move.uci};
    final pins = {for (final pin in pinned) pin.uci};
    return held.length < legal &&
        (held.length < (config.ourMovesAt(path.ply) ?? legal) ||
            !held.containsAll(pins) ||
            pins.containsAll(held));
  }

  static bool _hasMoves(SearchNode saved) => switch (saved) {
    OurNode(:final candidates) => candidates.isNotEmpty,
    OpponentNode(:final replies) => replies.isNotEmpty,
    _ => false,
  };

  /// The engine's score for [path] for our side, or null when it has none
  /// to give, which stops the search.
  Future<Eval?> _scored(SearchPath path) async {
    switch (await evaluationOf(evaluator, path.position)) {
      case EvaluationUnavailable(:final reason):
        // An engine quit because the search was stopped has not failed.
        if (!_stopping()) _stop = _EvaluationFailed(path.fen, reason);
        return null;
      case Evaluated(:final eval):
        return eval.forUs(config.side, path.position.turn);
    }
  }

  /// Whether [saved] is [fen] written another way. The C builder writes the
  /// en passant square after every double pawn push; this app writes it only
  /// where a pawn can take there.
  bool _samePosition(Fen saved, Fen fen) {
    final position = positionOf(saved);
    return position != null && fenOf(position) == fen;
  }

  /// The node for [path] before anything below it is expanded: a finished
  /// game, a horizon leaf, or a frontier node carrying the evaluation its
  /// parent's loss window is about to compare.
  ///
  /// The horizon is two things: the ply the search was asked to stop at,
  /// and the reach below which a reply is not worth preparing for
  /// ([SearchConfig.replyFloor]). A position past either is valued where it
  /// stands.
  Future<_Leaf> _leaf(SearchPath path) async {
    final kind = terminalKind(path.position, path.history);
    if (kind != null) return _Scored(_terminal(path, kind));
    final evaluation = await evaluationOf(evaluator, path.position);
    switch (evaluation) {
      case EvaluationUnavailable(:final reason):
        return _Unscored(reason);
      case Evaluated(:final eval):
        final forUs = eval.forUs(config.side, path.position.turn);
        final horizon = config.horizonPlies;
        final beyond =
            (horizon != null && path.ply >= horizon) ||
            path.reach < config.replyFloor;
        return _Scored(
          beyond
              ? HorizonNode(fen: path.fen, evalForUs: forUs)
              : FrontierNode(fen: path.fen, evalForUs: forUs),
        );
    }
  }

  /// The leaves for [frames], asked for together.
  ///
  /// The engine is the slow part of a build and one node's children do not
  /// depend on each other, so the whole set goes out at once. The answers are
  /// read back in move order, so a run that loses the engine on two of them
  /// reports the first of the two, every time.
  Future<List<PendingNode>?> _leavesOf(List<SearchPath> paths) async {
    final leaves = await Future.wait(paths.map(_leaf));
    if (_stopping()) return null;
    final pendings = <PendingNode>[];
    for (final (index, leaf) in leaves.indexed) {
      if (leaf case _Unscored(:final reason)) {
        _stop ??= _EvaluationFailed(paths[index].fen, reason);
        return null;
      }
      pendings.add(PendingNode(paths[index], (leaf as _Scored).node));
    }
    return pendings;
  }

  /// [named] played: the name the tree will hold it under, and the path its
  /// child is searched in.
  (MoveRef, SearchPath) _play(
    SearchPath path,
    NamedMove named, {
    double share = 1,
  }) {
    final (after, san) = path.position.makeSan(named.move);
    return (MoveRef(uci: named.uci, san: san), path.next(after, share: share));
  }

  /// A finished game needs no engine, but the loss window and the tie-break
  /// still rank it against ordinary moves, so it carries the score an engine
  /// would report there: a mate for whoever gave it, zero for a draw.
  TerminalNode _terminal(SearchPath path, TerminalKind kind) {
    final ourTurn = path.position.turn == config.side;
    final mate = ourTurn ? -mateBaseCp : mateBaseCp;
    return TerminalNode(
      fen: path.fen,
      evalForUs: Eval(kind == TerminalKind.checkmate ? mate : 0),
      kind: kind,
      ourTurn: ourTurn,
    );
  }

  /// Expands the shallowest unexpanded nodes first, a level at a time, until
  /// the horizon is reached everywhere or the search stops.
  ///
  /// The levels are what make an unfinished answer worth having: work is
  /// spent evenly across the tree, so what comes back is the whole choice
  /// seen shallowly rather than one line seen deeply. Within a level the
  /// positions games reach most often go first, so a search stopped in the
  /// middle of one has answered the likeliest lines of it.
  Future<void> _expandByDepth(PendingNode start) async {
    var level = [start];
    while (level.isNotEmpty && !_stopping()) {
      final next = <PendingNode>[];
      final owed = level.where(_unexpanded).length;
      var done = 0;
      for (final pending in _mostReachedFirst(level)) {
        if (_stopping()) break;
        if (_unexpanded(pending)) onLevel?.call(done++, owed);
        if (_holding) await _letGo();
        final topUp = _topUp.contains(pending);
        if (pending.expansion case final expanded? when !topUp) {
          next.addAll(expanded.children);
          continue;
        }
        if (pending.leaf is! FrontierNode) continue;
        // Every node still waiting is at least this deep.
        if (lastPly?.call() case final last? when pending.path.ply >= last) {
          _stop ??= const _Requested(StopReason.levelDone);
          break;
        }
        // The first node of a new level means every level above it is done.
        if (onSnapshot != null &&
            (pending.path.ply > _level ||
                _sinceSnapshot.elapsed > snapshotEvery)) {
          _level = pending.path.ply;
          _sinceSnapshot.reset();
          onSnapshot!(assembleTree(start));
        }
        final expansion = topUp
            ? await _ourMoves(
                pending.path,
                saved: pending.expansion as OurMoves?,
              )
            : pending.path.position.turn == config.side
            ? await _ourMoves(pending.path)
            : await _replies(pending.path);
        if (expansion == null) continue;
        _topUp.remove(pending);
        pending.expansion = expansion;
        next.addAll(expansion.children);
        if (pending.path.ply + 1 > _deepest) _deepest = pending.path.ply + 1;
        onProgress?.call((nodes: _nodes, depth: _deepest));
      }
      level = next;
    }
  }

  /// Whether [pending] is still to be expanded: a position neither finished
  /// nor past the horizon that has no moves yet, or is owed more of them.
  bool _unexpanded(PendingNode pending) =>
      _topUp.contains(pending) ||
      (pending.expansion == null && pending.leaf is FrontierNode);

  /// Whether nothing is left to expand at [pending] or anywhere below it.
  bool _settled(PendingNode pending) =>
      !_unexpanded(pending) &&
      (pending.expansion?.children.every(_settled) ?? true);

  /// [level] with the positions reached most often first; those reached
  /// alike keep the order they were found in.
  List<PendingNode> _mostReachedFirst(List<PendingNode> level) {
    final ordered = level.indexed.toList()
      ..sort((a, b) {
        final byReach = b.$2.path.reach.compareTo(a.$2.path.reach);
        return byReach != 0 ? byReach : a.$1.compareTo(b.$1);
      });
    return [for (final (_, pending) in ordered) pending];
  }

  /// Our turn: play every legal move, evaluate what it reaches, and keep the
  /// ones the window admits. Null when the search stopped part-way, so that
  /// nothing is attached and the node stays as it was instead of half an
  /// enumeration.
  ///
  /// With [saved], the moves it already holds keep their subtrees and only
  /// the missing ones are evaluated.
  Future<Expansion?> _ourMoves(SearchPath path, {OurMoves? saved}) async {
    final all = legalMovesOf(path.position);
    final pinned = _pinned(path, all);
    final limit = config.ourMovesAt(path.ply);
    // A pinned position plays its pins alone, except at the first move of a
    // shortlisted search, where they are set beside the engine's best.
    final legal = await _shortlisted(
      path,
      pinned.isEmpty || _comparesPins(path) ? all : pinned,
      limit: limit,
      pinned: pinned,
    );
    if (legal == null) return null;
    final have = {
      if (saved != null)
        for (final (move, child) in saved.admitted) move.uci: child,
    };
    final played = [for (final named in legal) _play(path, named)];
    final missing = [
      for (final (move, child) in played)
        if (!have.containsKey(move.uci)) child,
    ];
    if (!_fits(missing.length)) return null;
    final evaluated = await _leavesOf(missing);
    if (evaluated == null || _stopping()) return null;
    var index = 0;
    final pendings = [
      for (final (move, _) in played) have[move.uci] ?? evaluated[index++],
    ];
    var admitted = admittedMoves([
      for (final (index, (move, _)) in played.indexed)
        CandidateMove(move: move, child: pendings[index].leaf),
    ], lossLimitCp: config.lossLimitCp);
    // Without an engine to rank them, every move was scored and the best are
    // kept. A shortlist is the ranking: a pin that scores above one of its
    // moves is set beside it, not put in its place.
    if (limit case final count? when candidates == null) {
      admitted = [...admitted]..sort(_byScore);
      // A pin is ours whatever the engine ranks it.
      final pins = {for (final pin in pinned) pin.uci};
      admitted = [
        ...admitted.take(count),
        ...admitted.skip(count).where((c) => pins.contains(c.move.uci)),
      ];
    }
    // Moves are told apart by their name, never by the identity of the
    // candidate the window handed back.
    final kept = {for (final candidate in admitted) candidate.move.uci};
    // Saved moves were counted when they were restored.
    _nodes += kept.where((uci) => !have.containsKey(uci)).length;
    for (final MapEntry(key: uci, value: child) in have.entries) {
      if (!kept.contains(uci)) _nodes -= nodesIn(assembleTree(child));
    }
    return OurMoves([
      for (final (index, (move, _)) in played.indexed)
        if (kept.contains(move.uci)) (move, pendings[index]),
    ]);
  }

  static int _byScore(CandidateMove a, CandidateMove b) {
    final byScore = b.evalForUs.cp.compareTo(a.evalForUs.cp);
    return byScore != 0 ? byScore : a.move.uci.compareTo(b.move.uci);
  }

  /// [legal] cut to the engine's [limit] best, with the [pinned] moves it
  /// left out put back after them; [legal] itself where there is no
  /// shortlist to ask, nothing to cut, or a pinned position plays its pins
  /// alone. Null when the engine could not rank them, or the search stopped
  /// meanwhile.
  Future<List<NamedMove>?> _shortlisted(
    SearchPath path,
    List<NamedMove> legal, {
    required int? limit,
    required List<NamedMove> pinned,
  }) async {
    final shortlist = candidates;
    if (shortlist == null ||
        limit == null ||
        (pinned.isNotEmpty && !_comparesPins(path)) ||
        legal.length <= limit) {
      return legal;
    }
    List<String>? ranked;
    try {
      ranked = await shortlist.candidates(path.position, limit);
    } catch (error) {
      if (!_stopping()) _stop = _EvaluationFailed(path.fen, '$error');
      return null;
    }
    if (_stopping()) return null;
    final selected = legal
        .where(
          (move) =>
              ranked?.any((uci) => uci == move.uci || uci == move.move.uci) ==
              true,
        )
        .toList();
    if (selected.length != limit) {
      _stop = _EvaluationFailed(
        path.fen,
        'The engine could not rank the candidate moves.',
      );
      return null;
    }
    return [
      ...selected,
      for (final pin in pinned)
        if (!selected.contains(pin)) pin,
    ];
  }

  /// The moves of [legal] pinned at [path]'s position; none when it has no
  /// pin, or none of them is legal there. A pin names a move in the model's
  /// spelling or in dartchess's — castling is `e1g1` to one and `e1h1` to
  /// the other — so both are tried.
  List<NamedMove> _pinned(SearchPath path, List<NamedMove> legal) {
    final pinned = config.pins[path.fen.position];
    if (pinned == null || pinned.isEmpty) return const [];
    return [
      for (final named in legal)
        if (pinned.contains(named.uci) || pinned.contains(named.move.uci))
          named,
    ];
  }

  /// Whether the pins at [path] are compared with the engine's shortlist
  /// rather than played alone: at the first move of a shortlisted search,
  /// which is the position the user asked about.
  bool _comparesPins(SearchPath path) =>
      path.ply < 2 && config.ourMovesAt(path.ply) != null;

  /// The opponent's turn: take the model's distribution over the legal
  /// replies and keep the likeliest ones the config allows, renormalised
  /// ([likeliestReplies]); every reply with positive probability when it
  /// sets no cut. Null on the
  /// same terms as [_ourMoves], so a budget can never leave part of a
  /// probability distribution behind.
  Future<Expansion?> _replies(SearchPath path) async {
    final legal = legalMovesOf(path.position);
    final result = await policyOf(policy, path.position);
    if (_stopping()) return null;
    final shares = switch (result) {
      PolicyFound(:final policy) => policy.sharesOver(
        legal.map((named) => named.uci),
      ),
      PolicyUnavailable() => null,
    };
    if (shares == null) {
      _stop ??= _PolicyFailed(path.fen, _policyReason(result));
      return null;
    }
    final played = _repliesPlayed(
      path,
      legal,
      likeliestReplies(shares, mass: config.replyMass, most: config.maxReplies),
    );
    if (!_fits(played.length)) return null;
    final pendings = await _leavesOf([
      for (final (_, _, child) in played) child,
    ]);
    if (pendings == null || _stopping()) return null;
    _nodes += pendings.length;
    return Replies([
      for (final (index, (move, share, _)) in played.indexed)
        (move, share, pendings[index]),
    ], from: result is PolicyFound ? result.from : null);
  }

  /// Every reply in [shares], played, with the share it holds of the
  /// opponent's move.
  List<(MoveRef, double, SearchPath)> _repliesPlayed(
    SearchPath path,
    List<NamedMove> legal,
    Map<String, double> shares,
  ) {
    final played = <(MoveRef, double, SearchPath)>[];
    for (final named in legal) {
      final share = shares[named.uci];
      if (share == null) continue;
      final (move, child) = _play(path, named, share: share);
      played.add((move, share, child));
    }
    return played;
  }

  /// Whether [candidates] are exactly the moves of [pinned].
  bool _sameMoves(List<CandidateMove> candidates, List<NamedMove> pinned) =>
      candidates.length == pinned.length &&
      candidates.every(
        (candidate) => pinned.any((pin) => pin.uci == candidate.move.uci),
      );

  String _policyReason(PolicyResult result) => switch (result) {
    PolicyUnavailable(:final reason) => reason,
    PolicyFound() => 'the opponent model gave no legal move any weight',
  };

  /// Whether the run has held the isolate for a frame's worth.
  bool get _holding => _sinceYield.elapsedMilliseconds >= 16;

  /// Lets the window draw before the run goes on.
  Future<void> _letGo() async {
    await Future<void>.delayed(Duration.zero);
    _sinceYield.reset();
  }

  /// True when nothing more may be expanded. Asking the caller is the only
  /// place cancellation is noticed, so every expansion passes through here.
  bool _stopping() {
    if (_stop == null && isCancelled()) {
      _stop = const _Requested(StopReason.cancelled);
    }
    return _stop != null;
  }

  /// True when [count] more nodes still fit in the budget, and otherwise
  /// stops the search.
  ///
  /// [count] is the most the expansion could attach — every legal move of
  /// one of our positions, before the loss window has seen any of them — and
  /// it is asked before the first evaluation of that expansion, so the budget
  /// is never spent on work the search then refuses to attach. The moves the
  /// window rejects are not charged, so a search can finish under budget with
  /// room the next expansion could not use.
  bool _fits(int count) {
    final budget = config.nodeBudget;
    if (budget != null && _nodes + count > budget) {
      _stop ??= const _Requested(StopReason.nodeBudget);
      return false;
    }
    return true;
  }
}

/// The moves worth preparing: every one whose fixed-depth evaluation is
/// within [lossLimitCp] centipawns of our best move's, or all of them when
/// there is no limit.
///
/// The search enumerates *every* legal move at one of our positions,
/// promotions to all four pieces included, evaluates each of them at the same
/// fixed depth, and then throws away only the ones this window rejects.
/// Nothing else narrows our side of the tree: not how often a move is played,
/// not how many lines it would cost, not what the engine ranked it.
///
/// Example: with a 200 centipawn limit, moves scoring +30, −150 and −400 from
/// our side give a best of +30, so +30 and −150 are kept — they lose at most
/// 180 — and −400 is not. The window is plain centipawns, so a forced mate
/// (±10000) admits only the other mates.
///
/// [candidates] must not be empty; a position with no legal move is a
/// terminal, not an empty choice.
List<CandidateMove> admittedMoves(
  List<CandidateMove> candidates, {
  required int? lossLimitCp,
}) {
  if (lossLimitCp == null) return candidates;
  final best = candidates
      .map((candidate) => candidate.evalForUs.cp)
      .reduce((a, b) => a > b ? a : b);
  return [
    for (final candidate in candidates)
      if (candidate.evalForUs.cp >= best - lossLimitCp) candidate,
  ];
}

/// A node while the search is still working: the leaf it is for now, and
/// what it turned into once it was expanded.
///
/// This is the one thing in the search that changes after it is made. The
/// queue has to hand out places in the tree before their subtrees exist, and
/// the tree it hands to the caller is built from these at the end, so nothing
/// mutable ever leaves the run.
final class PendingNode {
  PendingNode(this.path, this.leaf);

  final SearchPath path;
  final SearchNode leaf;

  PendingNode? parent;
  SearchNode? cached;
  Expansion? _expansion;
  Expansion? get expansion => _expansion;
  set expansion(Expansion? value) {
    _expansion = value;
    if (value != null) {
      for (final child in value.children) {
        child.parent = this;
      }
    }
    for (PendingNode? node = this; node != null; node = node.parent) {
      node.cached = null;
    }
  }
}

/// What one expanded node turned into: the moves we may play, or the replies
/// the opponent may answer with.
sealed class Expansion {
  const Expansion();

  Iterable<PendingNode> get children;
}

final class OurMoves extends Expansion {
  const OurMoves(this.admitted);

  final List<(MoveRef, PendingNode)> admitted;

  @override
  Iterable<PendingNode> get children => admitted.map((entry) => entry.$2);
}

final class Replies extends Expansion {
  const Replies(this.replies, {this.from});

  final List<(MoveRef, double, PendingNode)> replies;

  /// Who gave the shares, where a database is the opponent.
  final RepliesFrom? from;

  @override
  Iterable<PendingNode> get children => replies.map((entry) => entry.$3);
}

/// What an engine said about [node], or null when nothing has scored it:
/// [SearchNode.evalForUs] reads an unscored node as level, which is not a
/// score to keep.
Eval? _scoreOf(SearchNode node) => node.evaluated ? node.evalForUs : null;

/// Builds the immutable tree out of the finished scaffolding, bottom up. A
/// node nothing was expanded into stays the leaf it already was, and one
/// nothing scored stays unscored.
SearchNode assembleTree(PendingNode pending) =>
    pending.cached ??= switch (pending.expansion) {
      null => pending.leaf,
      OurMoves(:final admitted) => OurNode.over(
        fen: pending.leaf.fen,
        evalForUs: _scoreOf(pending.leaf),
        candidates: [
          for (final (move, child) in admitted)
            CandidateMove(move: move, child: assembleTree(child)),
        ],
      ),
      Replies(:final replies, :final from) => OpponentNode.over(
        fen: pending.leaf.fen,
        evalForUs: _scoreOf(pending.leaf),
        repliesFrom: from,
        replies: [
          for (final (move, probability, child) in replies)
            ReplyMove(
              move: move,
              probability: probability,
              child: assembleTree(child),
            ),
        ],
      ),
    };
