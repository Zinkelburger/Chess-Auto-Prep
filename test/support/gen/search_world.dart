/// A made-up chess world for the expectimax fuzzers: what the engine, the
/// opponent model and the engine's ranking say at any position, fixed by the
/// position and a seed alone, and the searches to run in it.
library;

import 'package:chess_auto_prep/chess/generation/eval.dart';
import 'package:chess_auto_prep/chess/generation/search_config.dart';
import 'package:chess_auto_prep/chess/generation/sources.dart';
import 'package:dartchess/dartchess.dart';

import '../props.dart';
import 'tree_gen.dart' show searchRoots, stableHash;

/// Placement, side to move, castling rights and en-passant square: what a
/// repetition, a pin and a stored score are all keyed by.
String placementOf(Position position) =>
    position.fen.split(' ').take(4).join(' ');

/// The standard name of a legal move: castling from the e-file is written to
/// the king's own square (`e1g1`), where dartchess writes king onto rook.
String nameOf(Position position, Move move) {
  final normal = move as NormalMove;
  final ownPiece = position.board.bySide(position.turn).has(normal.to);
  if (!ownPiece || normal.from.file != File.e) return normal.uci;
  final file = normal.to > normal.from ? 'g' : 'c';
  return '${normal.from.name}$file${normal.from.name[1]}';
}

/// The same position with the colours changed: the board upside down, White's
/// pieces Black's, and the other side to move.
Position turned(Position position) {
  final fields = position.fen.split(' ');
  String swapCase(String text) => String.fromCharCodes([
    for (final unit in text.codeUnits)
      unit >= 0x61 && unit <= 0x7a
          ? unit - 32
          : unit >= 0x41 && unit <= 0x5a
          ? unit + 32
          : unit,
  ]);
  final castling = fields[2] == '-'
      ? '-'
      : [
          for (final right in 'KQkq'.split(''))
            if (swapCase(fields[2]).contains(right)) right,
        ].join();
  final fen = [
    swapCase(fields[0].split('/').reversed.join('/')),
    if (fields[1] == 'w') 'b' else 'w',
    castling,
    if (fields[3] == '-') '-' else turnedUci(fields[3]),
    fields[4],
    fields[5],
  ].join(' ');
  return Chess.fromSetup(Setup.parseFen(fen));
}

/// A move or a square as it is called on the [turned] board.
String turnedUci(String uci) => uci.replaceAllMapped(
  RegExp('[1-8]'),
  (rank) => '${9 - int.parse(rank[0]!)}',
);

/// How the engine's scores are spread.
enum ScoreStyle { usual, level, extreme }

/// How the opponent's weights are spread.
enum ReplyStyle { many, few, single }

/// The sources of one case. Everything is a function of the position, so
/// asking twice, or in another order, never changes an answer.
final class SearchWorld {
  const SearchWorld({
    required this.seed,
    this.scores = ScoreStyle.usual,
    this.replies = ReplyStyle.many,
    this.shuffles = false,
    this.ranks = true,
    this.unscored = 0,
    this.unmodelled = 0,
    this.upsideDown = false,
  });

  final int seed;
  final ScoreStyle scores;
  final ReplyStyle replies;

  /// Both sides like the move to the lowest square, so pieces step to and
  /// fro and positions repeat.
  final bool shuffles;

  /// Whether there is a ranking to ask for a shortlist.
  final bool ranks;

  /// Percent of positions the engine and the model cannot answer.
  final int unscored;
  final int unmodelled;

  /// Answers as the same world would with the colours changed.
  final bool upsideDown;

  SearchWorld copyWith({
    ScoreStyle? scores,
    ReplyStyle? replies,
    int? unscored,
    int? unmodelled,
    bool? upsideDown,
    bool? ranks,
  }) => SearchWorld(
    seed: seed,
    scores: scores ?? this.scores,
    replies: replies ?? this.replies,
    shuffles: shuffles,
    ranks: ranks ?? this.ranks,
    unscored: unscored ?? this.unscored,
    unmodelled: unmodelled ?? this.unmodelled,
    upsideDown: upsideDown ?? this.upsideDown,
  );

  Position _seen(Position position) => upsideDown ? turned(position) : position;

  String _called(String uci) => upsideDown ? turnedUci(uci) : uci;

  int _hash(String text, int salt) => stableHash(text, seed ^ salt);

  /// Centipawns from the side to move, or null when the engine gives up.
  int? score(Position position) {
    final hash = _hash(placementOf(_seen(position)), 0x11);
    if (hash % 100 < unscored) return null;
    final spread = hash ~/ 128;
    return switch (scores) {
      ScoreStyle.usual => spread % 1201 - 600,
      ScoreStyle.level => (spread % 3 - 1) * 10,
      ScoreStyle.extreme => const [
        -10000,
        -9999,
        -9001,
        -9000,
        -8999,
        -2500,
        -1,
        0,
        1,
        2500,
        8999,
        9000,
        9001,
        9999,
        10000,
      ][spread % 15],
    };
  }

  /// The opponent's weights, which add up to anything but one; a few name
  /// moves nobody can play or are not numbers. Null when the model gives up.
  Map<String, double>? weights(Position position) {
    final seen = _seen(position);
    final key = placementOf(seen);
    final hash = _hash(key, 0x22);
    if (hash % 100 < unmodelled) return null;
    final order = _preferred(seen, 0x33);
    final count = switch (replies) {
      ReplyStyle.many => order.length,
      ReplyStyle.few => 1 + hash ~/ 128 % 3,
      ReplyStyle.single => 1,
    };
    final scale = const [1.0, 0.001, 4096.0][hash ~/ 1024 % 3];
    final weights = <String, double>{
      for (final (index, uci) in order.indexed)
        if (index < count)
          uci: replies == ReplyStyle.many && index > 0 && index % 4 == 0
              ? 0
              : _weight('$key $uci', index) * scale,
      'a1a1': 5000 * scale,
    };
    if (order.length > count) {
      weights[order.last] = const [double.nan, -3.0, 0.0][hash ~/ 4096 % 3];
    }
    return {
      for (final MapEntry(:key, :value) in weights.entries) _called(key): value,
    };
  }

  /// No two moves of a position weigh the same, except in a level world,
  /// where they all do.
  double _weight(String move, int index) => scores == ScoreStyle.level
      ? 1
      : _hash(move, 0x44) % 1000 + 1 + index / 256;

  /// Every legal move, best first, as an engine ranks them.
  List<String>? ranking(Position position) => [
    for (final uci in _preferred(_seen(position), 0x55)) _called(uci),
  ];

  List<String> _preferred(Position seen, int salt) {
    final key = placementOf(seen);
    int rank(String uci) => shuffles
        ? Square.fromName(uci.substring(2, 4))
        : _hash('$key $uci', salt);
    return [for (final move in legalMovesOf(seen)) nameOf(seen, move)]
      ..sort((a, b) {
        final order = rank(a).compareTo(rank(b));
        return order != 0 ? order : a.compareTo(b);
      });
  }

  @override
  String toString() =>
      'world $seed ${scores.name} ${replies.name}'
      '${shuffles ? ' shuffles' : ''}${ranks ? '' : ' unranked'}'
      ' unscored $unscored unmodelled $unmodelled';
}

/// [SearchWorld] as the three sources the search asks.
///
/// [turns] says how many turns of the event queue an answer takes, so that
/// answers can come back in any order; [refuses] makes a source give up on a
/// question, the way an engine that is quit under a run does.
final class WorldSources
    implements PositionEvaluator, OpponentPolicy, CandidateSource {
  WorldSources(this.world, {this.turns, this.refuses});

  final SearchWorld world;
  final int Function(String placement)? turns;
  final bool Function(String placement)? refuses;
  int asked = 0;

  Future<bool> _answers(Position position) async {
    asked++;
    final placement = placementOf(position);
    for (var i = turns?.call(placement) ?? 0; i > 0; i--) {
      await Future<void>.value();
    }
    return !(refuses?.call(placement) ?? false);
  }

  @override
  Future<EvaluationResult> evaluate(Position position) async {
    if (!await _answers(position)) throw StateError('the engine was quit');
    final score = world.score(position);
    return score == null
        ? const EvaluationUnavailable('no score here')
        : Evaluated(Eval(score));
  }

  @override
  Future<PolicyResult> policyFor(Position position) async {
    if (!await _answers(position)) throw StateError('the model was quit');
    final weights = world.weights(position);
    return weights == null
        ? const PolicyUnavailable('no replies here')
        : PolicyFound(Policy(weights));
  }

  @override
  Future<List<String>?> candidates(Position position, int count) async {
    if (!await _answers(position)) return null;
    return world.ranking(position)?.take(count).toList();
  }
}

/// Roots beside [searchRoots]: kings with one square to go to and fro on,
/// en passant for either side, a promotion with a capture, and the fifty
/// moves running out part way down.
const worldRoots = [
  ...searchRoots,
  'k7/p7/P7/8/8/p7/P7/K7 w - - 0 1',
  'k7/p7/P7/8/8/p7/P7/K7 b - - 3 9',
  '4k3/8/8/8/3p4/8/2P1P3/4K3 w - - 0 1',
  '4k3/2p1p3/8/3P4/8/8/8/4K3 b - - 0 1',
  '1n2k3/P7/8/8/8/8/8/4K3 w - - 0 1',
  '4k3/8/8/8/8/8/4P3/4K3 w - - 97 60',
  '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1',
];

/// Where [SearchWorld.shuffles] repeats a position within eight half-moves.
const shuffleRoots = [
  'k7/p7/P7/8/8/p7/P7/K7 w - - 0 1',
  'k7/p7/P7/8/8/p7/P7/K7 b - - 3 9',
  '4k3/8/8/8/8/8/4P3/4K3 b - - 0 1',
];

/// One search to run.
final class SearchCase {
  const SearchCase({
    required this.root,
    required this.config,
    required this.world,
    this.dice = 0,
  });

  final String root;
  final SearchConfig config;
  final SearchWorld world;

  /// Seeds whatever else a law picks: where to stop, which position to go
  /// on from.
  final int dice;

  Position get start => Chess.fromSetup(Setup.parseFen(root));

  SearchCase copyWith({
    String? root,
    SearchConfig? config,
    SearchWorld? world,
  }) => SearchCase(
    root: root ?? this.root,
    config: config ?? this.config,
    world: world ?? this.world,
    dice: dice,
  );

  @override
  String toString() {
    final c = config;
    return 'SearchCase($root for ${c.side.name}, horizon ${c.horizonPlies}, '
        'loss ${c.lossLimitCp}, ours ${c.maxOurMoves}, first ${c.rootMoves}, '
        'floor ${c.replyFloor}, mass ${c.replyMass}, most ${c.maxReplies}, '
        'pins ${c.pins}, $world, dice $dice)';
  }
}

/// [config] with some settings changed; the nullable ones are functions so
/// null can be asked for.
SearchConfig configWith(
  SearchConfig config, {
  Side? side,
  int? Function()? horizon,
  int? Function()? loss,
  int? Function()? budget,
  int? Function()? ours,
  int? Function()? first,
  double? floor,
  double? Function()? mass,
  int? Function()? most,
  Map<String, Set<String>>? pins,
}) => SearchConfig(
  side: side ?? config.side,
  horizonPlies: horizon == null ? config.horizonPlies : horizon(),
  lossLimitCp: loss == null ? config.lossLimitCp : loss(),
  nodeBudget: budget == null ? config.nodeBudget : budget(),
  maxOurMoves: ours == null ? config.maxOurMoves : ours(),
  rootMoves: first == null ? config.rootMoves : first(),
  replyFloor: floor ?? config.replyFloor,
  replyMass: mass == null ? config.replyMass : mass(),
  maxReplies: most == null ? config.maxReplies : most(),
  pins: pins ?? config.pins,
);

/// Searches of every kind the app and its tests ask for: exhaustive with a
/// loss window, shortlisted as the Expectimax tab runs them, and long narrow
/// ones that repeat positions.
const Generator<SearchCase> searchCases = Generator(
  _sample,
  shrinker: _simpler,
);

SearchCase _sample(Rand rand) {
  final shuffles = rand.chance(25);
  final shortlisted = shuffles || rand.chance(65);
  final root = rand.pick(shuffles ? shuffleRoots : worldRoots);
  final world = SearchWorld(
    seed: rand.between(0, 1 << 30),
    scores: rand.chance(60) ? ScoreStyle.usual : rand.pick(ScoreStyle.values),
    replies: shuffles && rand.chance(80)
        ? ReplyStyle.single
        : rand.pick(ReplyStyle.values),
    shuffles: shuffles,
    ranks: !rand.chance(15),
    unscored: rand.chance(12) ? 8 : 0,
    unmodelled: rand.chance(12) ? 8 : 0,
  );
  final later = shortlisted ? (rand.chance(60) ? 1 : 2) : null;
  final config = SearchConfig(
    side: rand.nextBool() ? Side.white : Side.black,
    horizonPlies: shuffles
        ? rand.between(6, 11)
        : rand.between(1, shortlisted ? 5 : 3),
    lossLimitCp: shortlisted && rand.chance(75)
        ? null
        : rand.pick(const [null, 0, 50, 200]),
    maxOurMoves: later,
    rootMoves: later == null || rand.chance(8) ? null : rand.between(later, 4),
    replyFloor: rand.pick(const [0.0, 0.0, 0.01, 0.05, 0.3]),
    replyMass: rand.pick(const [null, 0.9, 0.9, 0.5, 1.0]),
    maxReplies: rand.pick(const [null, 5, 5, 2, 1]),
  );
  final made = SearchCase(
    root: root,
    config: config,
    world: world,
    dice: rand.between(0, 1 << 30),
  );
  return rand.chance(35)
      ? made.copyWith(config: configWith(config, pins: pinsFor(made, rand)))
      : made;
}

/// Moves a chapter of [made]'s side might hold: a few games played out from
/// the root along moves the search is likely to look at, castling in either
/// spelling, now and then a move that is not legal there.
Map<String, Set<String>> pinsFor(SearchCase made, Rand rand) {
  final pins = <String, Set<String>>{};
  for (var game = rand.between(1, 3); game > 0; game--) {
    var at = made.start;
    for (var ply = 0; ply < (made.config.horizonPlies ?? 4); ply++) {
      final moves = {for (final m in legalMovesOf(at)) nameOf(at, m): m};
      if (moves.isEmpty) break;
      final ours = at.turn == made.config.side;
      final order = made.world.ranking(at)!;
      final uci = ours
          ? order[rand.nextInt(rand.chance(70) ? 1 : order.length)]
          : rand.pick(_likely(made.world, at, order));
      if (ours && rand.chance(60)) {
        final pinned = pins.putIfAbsent(placementOf(at), () => {})
          ..add(rand.nextBool() ? uci : moves[uci]!.uci);
        if (rand.chance(20)) pinned.add(rand.pick(order));
        if (rand.chance(8)) pinned.add('h1h1');
      }
      at = at.play(moves[uci]!);
    }
  }
  return pins;
}

/// The replies of [legal] the model gives any weight, or all of them.
List<String> _likely(SearchWorld world, Position at, List<String> legal) {
  final weights = world.weights(at) ?? const {};
  final likely = [
    for (final uci in legal)
      if ((weights[uci] ?? 0) > 0) uci,
  ];
  return likely.isEmpty ? legal : likely;
}

/// [pins] with every castling move under both its names, as a chapter's are.
Map<String, Set<String>> bothNames(Map<String, Set<String>> pins) => {
  for (final MapEntry(key: placement, value: moves) in pins.entries)
    placement: {...moves, ..._otherNames(placement, moves)},
};

Iterable<String> _otherNames(String placement, Set<String> moves) sync* {
  final position = Chess.fromSetup(Setup.parseFen('$placement 0 1'));
  for (final move in legalMovesOf(position)) {
    final names = {move.uci, nameOf(position, move)};
    if (names.any(moves.contains)) yield* names;
  }
}

Iterable<SearchCase> _simpler(SearchCase made) sync* {
  final SearchCase(:config, :world) = made;
  SearchCase with_(SearchConfig next) => made.copyWith(config: next);
  final horizon = config.horizonPlies;
  if (horizon != null && horizon > 1) {
    yield with_(configWith(config, horizon: () => horizon ~/ 2));
    yield with_(configWith(config, horizon: () => horizon - 1));
  }
  if (config.pins.isNotEmpty) {
    yield with_(configWith(config, pins: const {}));
    for (final key in config.pins.keys) {
      yield with_(configWith(config, pins: {...config.pins}..remove(key)));
    }
  }
  if (config.replyFloor != 0) yield with_(configWith(config, floor: 0));
  if (config.replyMass != null) {
    yield with_(configWith(config, mass: () => null));
  }
  if (config.maxReplies != null) {
    yield with_(configWith(config, most: () => null));
  }
  if (config.lossLimitCp != null) {
    yield with_(configWith(config, loss: () => null));
  }
  if (world.unscored + world.unmodelled > 0) {
    yield made.copyWith(world: world.copyWith(unscored: 0, unmodelled: 0));
  }
  if (world.scores != ScoreStyle.usual) {
    yield made.copyWith(world: world.copyWith(scores: ScoreStyle.usual));
  }
  if (world.replies != ReplyStyle.single) {
    yield made.copyWith(world: world.copyWith(replies: ReplyStyle.single));
  }
}
