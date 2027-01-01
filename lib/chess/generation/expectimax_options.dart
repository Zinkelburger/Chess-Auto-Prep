import '../opponent_model.dart';
import 'evaluation_source.dart';

/// What a search builds: expectimax against the human model, or ChessDB's
/// objectively best book (`mainline_book.dart`).
enum SearchMethod {
  practical('Score moves'),
  mainline('Build lines');

  const SearchMethod(this.label);

  final String label;
}

/// Where the search learns which replies the opponent plays and how often:
/// the opponent model, or the games of a database.
enum ReplySource {
  /// The opponent model the settings choose. Its name is the first
  /// model's, which is what settings files and saved trees hold.
  maia('Maia'),

  /// Lichess's masters database: titled players, over the board. Online.
  masters('Lichess masters'),

  /// Lichess's own games, at the speeds and ratings the Explorer tab asks
  /// for. Online.
  lichess('Lichess players'),

  /// The master games on this machine.
  twic('TWIC games');

  const ReplySource(this.label);

  /// What a database is called. The model's own name is [labelWith]'s.
  final String label;

  /// What the source is called when [model] is the opponent model.
  String labelWith(OpponentModel model) => this == maia ? model.label : label;
}

/// How the next search from the board is set: chosen on the Expectimax
/// tab or in Settings, and kept between launches.
final class ExpectimaxOptions {
  const ExpectimaxOptions({
    this.method = SearchMethod.practical,
    this.depth,
    this.rootMoves = 4,
    this.candidateMoves = 1,
    this.bothSides = false,
    this.rareOnceIn = 100,
    this.evalDepth = defaultEvalDepth,
    this.source = EvaluationSource.stockfish,
    this.replies = ReplySource.maia,
    this.maiaFallback = true,
    this.fallbackUnder = 10,
    this.chessDbColumn = true,
  });

  final SearchMethod method;

  /// How many half-moves past the board the search looks; null goes on
  /// until it is paused.
  final int? depth;

  /// Our moves kept for the first move of the search.
  final int rootMoves;

  /// Our moves kept at every later move of ours. One by default: the
  /// choice is compared where the search starts and played on from there,
  /// so the search goes deep along the lines games take instead of wide.
  final int candidateMoves;

  /// Whether the board is searched for the other side as well, for its
  /// column of values. It is a second tree: about twice the work.
  final bool bothSides;

  /// A reply path met less than once in this many games keeps its engine
  /// value and is not searched further. Zero searches every reply.
  final int rareOnceIn;

  /// The engine depth each position is scored at.
  final int evalDepth;
  final EvaluationSource source;

  /// Where the opponent's replies come from.
  final ReplySource replies;

  /// Whether a position the database has fewer than [fallbackUnder] games
  /// at is answered by the opponent model instead. Without it the database answers
  /// wherever it has a game, and the search stops where it has none.
  final bool maiaFallback;
  final int fallbackUnder;

  /// Whether ChessDB is asked about the board's position, for a column beside
  /// the search's own.
  final bool chessDbColumn;

  static const defaults = ExpectimaxOptions();

  /// The moves compared later older settings saved when none was chosen.
  static const _oldDefaultLater = 4;

  /// The range a search's depth may be set to, when it is set at all.
  static const minDepth = 1;
  static const maxDepth = 64;

  /// No position has more legal moves than this.
  static const maxMoves = 218;

  /// The engine depth unless another is asked for, and the range it may be
  /// set to; the shared cache is keyed on the depth.
  static const defaultEvalDepth = 14;
  static const minEvalDepth = 1;
  static const maxEvalDepth = 40;

  /// One game in two is not rare; past this nothing is.
  static const maxRareOnceIn = 100000;

  /// The most games a database may be asked for before it is believed.
  static const maxFallbackUnder = 100000;

  /// The share of games under which a reply path is left unsearched.
  double get replyFloor => rareOnceIn == 0 ? 0 : 1 / rareOnceIn;

  ExpectimaxOptions copyWith({
    SearchMethod? method,
    int? rootMoves,
    int? candidateMoves,
    bool? bothSides,
    int? rareOnceIn,
    int? evalDepth,
    EvaluationSource? source,
    ReplySource? replies,
    bool? maiaFallback,
    int? fallbackUnder,
    bool? chessDbColumn,
  }) => ExpectimaxOptions(
    method: method ?? this.method,
    depth: depth,
    rootMoves: rootMoves ?? this.rootMoves,
    candidateMoves: candidateMoves ?? this.candidateMoves,
    bothSides: bothSides ?? this.bothSides,
    rareOnceIn: rareOnceIn ?? this.rareOnceIn,
    evalDepth: evalDepth ?? this.evalDepth,
    source: source ?? this.source,
    replies: replies ?? this.replies,
    maiaFallback: maiaFallback ?? this.maiaFallback,
    fallbackUnder: fallbackUnder ?? this.fallbackUnder,
    chessDbColumn: chessDbColumn ?? this.chessDbColumn,
  );

  /// These options with [depth], which may be none.
  ExpectimaxOptions withDepth(int? depth) => ExpectimaxOptions(
    method: method,
    depth: depth,
    rootMoves: rootMoves,
    candidateMoves: candidateMoves,
    bothSides: bothSides,
    rareOnceIn: rareOnceIn,
    evalDepth: evalDepth,
    source: source,
    replies: replies,
    maiaFallback: maiaFallback,
    fallbackUnder: fallbackUnder,
    chessDbColumn: chessDbColumn,
  );

  Map<String, Object?> toJson() => {
    'method': method.name,
    'depth': depth,
    'rootMoves': rootMoves,
    'laterMoves': candidateMoves,
    'bothSides': bothSides,
    'rareOnceIn': rareOnceIn,
    'evalDepth': evalDepth,
    'source': source.name,
    'replies': replies.name,
    'maiaFallback': maiaFallback,
    'fallbackUnder': fallbackUnder,
    'chessDbColumn': chessDbColumn,
  };

  /// Reads [value]; a field that is missing, of the wrong type or out of
  /// range keeps its default. Moves compared later are read from `laterMoves`; older
  /// settings wrote `candidateMoves`, saved whether or not it was chosen,
  /// so its old default of four is not taken as a choice, but any other
  /// count is the user's and is kept.
  factory ExpectimaxOptions.fromJson(Object? value) {
    if (value is! Map<String, Object?>) return defaults;
    int number(String key, int fallback, int min, int max) {
      final n = value[key];
      return n is int && n >= min && n <= max ? n : fallback;
    }

    final depth = value['depth'];
    final rare = number('rareOnceIn', defaults.rareOnceIn, 0, maxRareOnceIn);
    return ExpectimaxOptions(
      method:
          SearchMethod.values.asNameMap()[value['method']] ?? defaults.method,
      depth: depth is int && depth >= minDepth && depth <= maxDepth
          ? depth
          : null,
      rootMoves: number('rootMoves', defaults.rootMoves, 1, maxMoves),
      candidateMoves: value.containsKey('laterMoves')
          ? number('laterMoves', defaults.candidateMoves, 1, maxMoves)
          : switch (number('candidateMoves', _oldDefaultLater, 1, maxMoves)) {
              _oldDefaultLater => defaults.candidateMoves,
              final chosen => chosen,
            },
      bothSides: value['bothSides'] is bool
          ? value['bothSides'] as bool
          : defaults.bothSides,
      rareOnceIn: rare == 1 ? defaults.rareOnceIn : rare,
      evalDepth: number(
        'evalDepth',
        defaults.evalDepth,
        minEvalDepth,
        maxEvalDepth,
      ),
      source:
          EvaluationSource.values.asNameMap()[value['source']] ??
          defaults.source,
      replies:
          ReplySource.values.asNameMap()[value['replies']] ?? defaults.replies,
      maiaFallback: value['maiaFallback'] is bool
          ? value['maiaFallback'] as bool
          : defaults.maiaFallback,
      fallbackUnder: number(
        'fallbackUnder',
        defaults.fallbackUnder,
        1,
        maxFallbackUnder,
      ),
      chessDbColumn: value['chessDbColumn'] is bool
          ? value['chessDbColumn'] as bool
          : defaults.chessDbColumn,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ExpectimaxOptions &&
      method == other.method &&
      depth == other.depth &&
      rootMoves == other.rootMoves &&
      candidateMoves == other.candidateMoves &&
      bothSides == other.bothSides &&
      rareOnceIn == other.rareOnceIn &&
      evalDepth == other.evalDepth &&
      source == other.source &&
      replies == other.replies &&
      maiaFallback == other.maiaFallback &&
      fallbackUnder == other.fallbackUnder &&
      chessDbColumn == other.chessDbColumn;

  @override
  int get hashCode => Object.hash(
    method,
    depth,
    rootMoves,
    candidateMoves,
    bothSides,
    rareOnceIn,
    evalDepth,
    source,
    replies,
    maiaFallback,
    fallbackUnder,
    chessDbColumn,
  );
}
