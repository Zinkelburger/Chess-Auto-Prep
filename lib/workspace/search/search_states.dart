import 'package:dartchess/dartchess.dart' show Position, Side;

import '../../chess/explorer_choice.dart';
import '../../chess/fen.dart';
import '../../chess/generation/eval.dart';
import '../../chess/generation/evaluation_source.dart';
import '../../chess/generation/expectimax_options.dart';
import '../../chess/generation/mainline_book.dart';
import '../../chess/generation/search_config.dart';
import '../../chess/generation/search_node.dart';
import '../../chess/generation/search_seed.dart';
import '../../chess/generation/sources.dart';
import '../../chess/opponent_model.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/game_tree.dart';
import '../../chess/pv_text.dart';
import '../../diagnostics/log.dart';
import '../../engines/on_demand_evaluator.dart';
import '../../net/chessdb_moves.dart';
import '../../storage/chapter_files.dart';
import '../../storage/settings.dart';

export '../../chess/generation/expectimax_options.dart'
    show ReplySource, SearchMethod;

/// What a search is asked for: the opponent's model and rating, and how
/// deep to go.
///
/// Interactive searches use the engine shortlist from the root down. A
/// different [rootMoves] still reuses a search: raising it adds only the new
/// root moves. The owner supplies the shared branching and rare-reply settings.
final class SearchRequest {
  const SearchRequest({
    required this.elo,
    this.model = OpponentModel.maia,
    this.depthPlies,
    this.source = EvaluationSource.stockfish,
    this.rootMoves = 4,
    this.candidateMoves = 1,
    this.bothSides = false,
    this.replyFloor = 0.01,
    this.method = SearchMethod.practical,
    this.evalDepth = searchEvalDepth,
    this.replies = ReplySource.maia,
    this.fallbackUnder,
    this.lichess = const ExplorerChoice(source: ExplorerSource.lichess),
  });

  /// The next search as [settings] have it: the Expectimax tab's button
  /// and the Repertoire menu both start this one.
  SearchRequest.of(Settings settings)
    : this(
        elo: settings.opponentElo,
        model: settings.opponentModel,
        depthPlies: settings.expectimax.depth,
        source: settings.expectimax.source,
        rootMoves: settings.expectimax.rootMoves,
        candidateMoves: settings.expectimax.candidateMoves,
        bothSides: settings.expectimax.bothSides,
        replyFloor: settings.expectimax.replyFloor,
        method: settings.expectimax.method,
        evalDepth: settings.expectimax.evalDepth,
        replies: settings.expectimax.replies,
        fallbackUnder: settings.expectimax.maiaFallback
            ? settings.expectimax.fallbackUnder
            : null,
        lichess: settings.explorer.copyWith(source: ExplorerSource.lichess),
      );

  final SearchMethod method;
  final EvaluationSource source;

  /// Our moves kept for the first move of the search.
  final int rootMoves;

  /// Our moves kept at every later move of ours.
  final int candidateMoves;

  /// Whether the board is searched for the other side too, for its values.
  final bool bothSides;
  final double replyFloor;

  /// The engine depth each position is scored at.
  final int evalDepth;

  /// Where the opponent's replies come from.
  final ReplySource replies;

  /// A database with fewer games than this at a position leaves it to
  /// [model]; null never does. Nothing where the model itself replies.
  final int? fallbackUnder;

  /// The Lichess games asked when they are the [replies]: the speeds and
  /// ratings the Explorer tab is narrowed to.
  final ExplorerChoice lichess;

  /// The opponent in one word a saved tree can be matched on: a tree's
  /// replies are never continued from another model, another source,
  /// another narrowing of it or another fallback. `maia`, `dsc`,
  /// `masters+maia<10`, `twic+dsc<10`, `lichess:Blitz,Rapid:2200,2500`.
  String get replyKey {
    final source = switch (replies) {
      ReplySource.lichess =>
        'lichess:${lichess.speedsInOrder.map((s) => s.title).join(',')}:'
            '${lichess.ratingsInOrder.join(',')}',
      ReplySource.maia => model.name,
      _ => replies.name,
    };
    return replies == ReplySource.maia || fallbackUnder == null
        ? source
        : '$source+${model.name}<$fallbackUnder';
  }

  /// Whether the run also searches the board for the other side: asked
  /// for, and never for the mainline book.
  bool get mirrored => bothSides && method == SearchMethod.practical;

  bool get _book => method == SearchMethod.mainline;

  /// Whether a tree [other] built can be gone on from for this. A mainline
  /// book goes on from any: it asks none of what the rest set, and gains
  /// the replies a lower [replyFloor] or a greater depth follows.
  bool compatibleWith(SearchRequest other) =>
      method == other.method &&
      (_book ||
          replyKey == other.replyKey &&
              evalDepth == other.evalDepth &&
              elo == other.elo &&
              source == other.source &&
              candidateMoves == other.candidateMoves &&
              replyFloor == other.replyFloor);

  /// How far a mainline book branches on the opponent's replies.
  int get branchPlies => depthPlies ?? MainlineConfig.defaultBranchPlies;

  /// The half-moves no line goes past; null has no limit. A mainline book's
  /// lines run on past the depth it branches to.
  int? get linePlies => _book ? MainlineConfig.fullLinePlies : depthPlies;

  /// The rating the opponent's replies are predicted for.
  final int elo;

  /// The network that predicts them, wherever one is asked.
  final OpponentModel model;

  /// How many half-moves past the board the search plays out; null goes on
  /// until the user stops it. The mainline book branches on the
  /// opponent's choices this far and runs on past it.
  final int? depthPlies;

  /// What a saved tree names as its evaluation source, so a resume never
  /// mixes a book into an expectimax search or one source into another.
  String get treeSource => _book ? 'chessDbMainline' : source.name;

  /// The rating a saved tree records: none for the book, which asks no
  /// model.
  int get treeRating => _book ? 0 : elo;

  /// The expectimax search this request asks for, playing [side], on top of
  /// the [seeded] positions a resumed tree already holds, with the moves
  /// already decided on as [pins].
  SearchConfig expectimaxFor(
    Side side, {
    int seeded = 0,
    Map<String, Set<String>> pins = const {},
  }) => SearchConfig(
    side: side,
    pins: pins,
    horizonPlies: depthPlies,
    lossLimitCp: null,
    maxOurMoves: candidateMoves,
    rootMoves: rootMoves,
    replyFloor: replyFloor,
    replyMass: searchReplyMass,
    maxReplies: searchMaxReplies,
    nodeBudget: searchNodeBudget + seeded,
  );
}

/// The first of [trees], newest first, [request] can go on from for
/// [side], playing the chapter's moves [pins]; or, when there is none, why
/// the newest cannot.
Future<SearchSeed> savedSeed(
  Stream<String> trees,
  SearchRequest request,
  Side side, {
  Map<String, Set<String>> pins = const {},
}) async {
  NoSeed? refused;
  // The book keeps every master reply it found; only an expectimax search
  // cuts its replies to the likeliest.
  final book = request.method == SearchMethod.mainline;
  try {
    await for (final text in trees) {
      final decoded =
          await readSearchSeed(
            text,
            opponentRating: request.treeRating,
            side: side,
            evaluationSource: request.treeSource,
            replySource: book ? null : request.replyKey,
            evalDepth: book ? null : request.evalDepth,
            candidateMoves: request.candidateMoves,
            replyFloor: request.replyFloor,
            replyMass: book ? null : searchReplyMass,
            maxReplies: book ? null : searchMaxReplies,
            pins: pins,
          ).catchError((Object error) {
            log.w('resume search', error);
            return const NoSeed(_unreadableTree);
          });
      switch (decoded) {
        case SeedFound():
          return decoded;
        case NoSeed():
          refused ??= decoded;
      }
    }
  } on Object catch (error) {
    log.w('resume search', error);
    refused ??= const NoSeed(_unreadableTree);
  }
  return refused ??
      const NoSeed('No saved search starts at this board position.');
}

const _unreadableTree = 'The saved search could not be read.';

/// The engine depth a search scores positions at unless the settings ask
/// for another; the shared cache is keyed on the depth.
const searchEvalDepth = ExpectimaxOptions.defaultEvalDepth;

/// One user-started search adds at most this many positions, under the interactive branching policy.
const searchNodeBudget = 25000;

/// The opponent's replies a search keeps at each of its positions: the
/// likeliest until they cover this share of Maia's distribution, at most
/// [searchMaxReplies], renormalised. Maia gives every legal move some weight,
/// and the 30-odd it barely expects would otherwise cost an engine
/// evaluation each.
const searchReplyMass = 0.9;
const searchMaxReplies = 5;

/// What a search needs and where it comes from: an engine and the model, or
/// why there are none.
sealed class SearchTools {
  const SearchTools();
}

final class SearchToolsReady extends SearchTools {
  const SearchToolsReady({
    required this.evaluator,
    required this.policy,
    this.candidates,
    this.continuations,
    required this.release,
  });

  final PositionEvaluator evaluator;
  final OpponentPolicy policy;
  final CandidateSource? candidates;

  /// The engine with nothing in front of it, whose answers carry its best
  /// line: what a drafted line the search stopped mid-fight is continued
  /// with when the run itself did not score its last position (the cache
  /// keeps scores, not lines). Null where no engine is behind the tools.
  final PositionEvaluator? continuations;

  /// Hands the engine back; called once, when the run is over or cancelled.
  final Future<void> Function() release;
}

/// What the mainline book is built from: ChessDB's moves, for this run,
/// and the replies masters played ([practiceAt], most played first); none
/// there, and the book is ChessDB's mainline alone. The [engine] answers
/// where ChessDB knows nothing.
final class BookReady extends SearchTools {
  const BookReady({
    required this.chessDb,
    required this.practiceAt,
    required this.engine,
  });

  final ChessDbMoves chessDb;
  final Future<List<PracticeMove>> Function(Fen fen) practiceAt;
  final OnDemandEvaluator engine;

  /// The engine's best move at [position] and its score; null when it could
  /// not say. What it expects after the move goes into [lines] by the
  /// position the move leads to, as the book's line often ends there.
  Future<ScoredBookMove?> engineAt(
    Position position, {
    required Map<String, List<String>> lines,
  }) async {
    final answer = await evaluationOf(engine, position);
    if (answer case Evaluated(:final eval, pv: [final best, ...final rest])) {
      final after = pvMoves(Fen(position.fen), [best]).firstOrNull?.after;
      if (after != null && rest.isNotEmpty) lines[after.position] = rest;
      return (uci: best, cp: eval.cp);
    }
    return null;
  }

  /// Ends the run's ChessDB lookups and its engine; called once, when the
  /// run is over.
  Future<void> release() async {
    chessDb.close();
    await engine.quit();
  }
}

final class SearchToolsUnavailable extends SearchTools {
  const SearchToolsUnavailable(this.reason);

  /// A sentence for the screen.
  final String reason;
}

typedef SearchToolsFactory = Future<SearchTools> Function(SearchRequest);

sealed class SearchState {
  const SearchState();
}

final class SearchIdle extends SearchState {
  const SearchIdle();
}

final class SearchRunning extends SearchState {
  const SearchRunning({
    required this.nodes,
    required this.depth,
    required this.of,
    this.cancelling = false,
    this.finishing = false,
    this.lastPly,
    this.levelShare,
    this.thinking = false,
  });

  final int nodes;
  final int depth;

  /// How much of the depth under way is done, from 0 to 1; null before the
  /// search says, and for the mainline book.
  final double? levelShare;

  /// Whether a mainline book waits for Stockfish at a position ChessDB does
  /// not know, which takes a minute or more.
  final bool thinking;

  /// The depth asked for, or how long a mainline book's lines run; null when
  /// the search goes on until stopped.
  final int? of;
  final bool cancelling;

  /// The depth the search was asked to stop at once it is done there; null
  /// until it is.
  final int? lastPly;

  /// Asked to stop and keep what it has: the expansion under way is
  /// finished, then the tree as it stands is read.
  final bool finishing;

  /// Whether a stop has been asked for, either kind.
  bool get stopping => cancelling || finishing;

  SearchRunning copyWith({
    int? nodes,
    int? depth,
    bool? cancelling,
    bool? finishing,
    int? lastPly,
    double? levelShare,
    bool? thinking,
  }) => SearchRunning(
    nodes: nodes ?? this.nodes,
    depth: depth ?? this.depth,
    of: of,
    cancelling: cancelling ?? this.cancelling,
    finishing: finishing ?? this.finishing,
    lastPly: lastPly ?? this.lastPly,
    levelShare: levelShare ?? this.levelShare,
    thinking: thinking ?? this.thinking,
  );
}

/// The run is over and its tree is in `BoardSearch.found`: [depth] half-moves
/// deep over [nodes] positions, the whole way when [complete].
/// [budgetReached], [sourceLost] and [stoppedBy] say why it stopped short:
/// the position or request budget, ChessDB no longer answering the mainline
/// book, or the engine or the model giving up on one position.
final class SearchDone extends SearchState {
  const SearchDone({
    required this.nodes,
    required this.depth,
    required this.complete,
    this.budgetReached = false,
    this.sourceLost = false,
    this.stoppedBy,
  });

  final int nodes;
  final int depth;
  final bool complete;
  final bool budgetReached;
  final bool sourceLost;

  /// A few words for the status line when the engine or the model could not
  /// answer one position; the position and the reason go to the log. The
  /// tree above it is kept.
  final String? stoppedBy;
}

final class SearchFailed extends SearchState {
  const SearchFailed(this.reason);

  /// A sentence for the screen; the log has the same one.
  final String reason;
}

/// What became of turning a chapter's search into lines.
sealed class LinesState {
  const LinesState();
}

final class LinesWriting extends LinesState {
  const LinesWriting();
}

/// The lines are in the draft chapter [draft].
final class LinesWritten extends LinesState {
  const LinesWritten({required this.draft, required this.lines});

  final ChapterRef draft;
  final int lines;
}

/// The draft's lines were added to the chapter they were made for, and
/// the draft is gone: nothing is left to open, or to make again.
final class LinesAdded extends LinesState {
  const LinesAdded();
}

final class LinesFailed extends LinesState {
  const LinesFailed(this.reason);

  final String reason;
}

/// Where a run began: the document's root and the moves from it to the
/// board, the side searched for, and — when the run can become lines —
/// the chapter as it was and its file.
final class SearchTarget {
  const SearchTarget({
    required this.rootFen,
    required this.cursor,
    required this.sans,
    required this.side,
    this.chapter,
    this.document,
    this.keptBeside,
    this.pins = const {},
  });

  final Fen rootFen;
  final NodePath cursor;
  final List<String> sans;
  final Side side;
  final (Chapter, ChapterRef)? chapter;

  /// What was on the board: the file, or the analysis board's own page.
  final Object? document;

  /// The file the search's tree is kept beside, which is where Resume looks
  /// for it: the file on the board, whichever side the search plays and
  /// whether or not it may draft lines there.
  final ChapterRef? keptBeside;

  /// The moves the repertoire chapter on the board already plays for
  /// [side], by position: the search plays them rather than choosing again,
  /// and at its first move sets them beside the engine's best.
  final Map<String, Set<String>> pins;

  /// How the log names the run.
  String get label => chapter?.$2.path ?? 'the board';

  /// The same start searched for the other side, for its values alone: it
  /// is never written as lines, and plays none of the chapter's moves.
  SearchTarget get mirror => SearchTarget(
    rootFen: rootFen,
    cursor: cursor,
    sans: sans,
    side: side.opposite,
  );
}

/// [seed]'s position as the search for the other side starts from it: not
/// expanded, with the score the engine already gave it, which is the same
/// fact from the other side.
SearchNode? mirrorStart(SearchNode? seed) => seed == null || !seed.evaluated
    ? null
    : FrontierNode(fen: seed.fen, evalForUs: Eval(-seed.evalForUs.cp));

/// The tree of the last run, where it was started and what it was asked.
final class SearchFound {
  const SearchFound({
    required this.target,
    required this.request,
    required this.tree,
    this.complete = false,
  });

  final SearchTarget target;
  final SearchRequest request;

  /// The search tree from the position the run started at.
  final SearchNode tree;

  /// Whether the run did all it was asked.
  final bool complete;

  Side get side => target.side;

  /// The chapter the run can be written into as lines, and its file.
  (Chapter, ChapterRef)? get chapter => target.chapter;

  /// The node for the position reached from [root] by [sans], or null when
  /// that position is not in the search: another document, a line that
  /// leaves the tree, or a position before the one the run started at.
  SearchNode? at(Fen root, List<String> sans) {
    if (root != target.rootFen || sans.length < target.sans.length) {
      return null;
    }
    for (final (i, san) in target.sans.indexed) {
      if (sans[i] != san) return null;
    }
    SearchNode node = tree;
    for (final san in sans.skip(target.sans.length)) {
      final next = switch (node) {
        OurNode(:final candidates) =>
          candidates.where((c) => c.move.san == san).firstOrNull?.child,
        OpponentNode(:final replies) =>
          replies.where((r) => r.move.san == san).firstOrNull?.child,
        _ => null,
      };
      if (next == null) return null;
      node = next;
    }
    return node;
  }
}
