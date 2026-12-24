import 'dart:async';

import 'package:flutter/foundation.dart' show Listenable;

import '../chess/generation/evaluation_source.dart';
import '../engines/engine_supervisor.dart';
import '../engines/fixed_depth.dart';
import '../engines/on_demand_evaluator.dart';
import '../net/chessdb_moves.dart';
import '../net/search_evaluator.dart';
import '../storage/document_repository.dart'
    show DocumentChange, DocumentChangeKind;
import '../storage/eval_cache.dart' show CachedEvaluator;
import '../storage/my_games_files.dart';
import '../storage/settings.dart';
import '../workspace/analysis/engine_analysis.dart';
import '../workspace/analysis/engine_jobs.dart';
import '../workspace/book/board_book.dart';
import '../workspace/book/books.dart';
import '../workspace/book/gap_hunt.dart';
import '../workspace/book/repertoire_catalog.dart';
import '../workspace/book/repertoire_shelf.dart';
import '../workspace/book/repertoire_tree.dart';
import '../workspace/book/replies.dart';
import '../workspace/document/collection_analysis.dart';
import '../workspace/document/document_saver.dart';
import '../workspace/document/document_session.dart';
import '../workspace/explorer/explorer.dart';
import '../workspace/explorer/file_filter.dart';
import '../workspace/explorer/game_fetcher.dart';
import '../workspace/explorer/local_games.dart';
import '../workspace/explorer/opening_names.dart';
import '../workspace/explorer/whole_games.dart';
import '../workspace/review/chapter_audit.dart';
import '../workspace/review/game_review.dart';
import '../workspace/review/solitaire.dart';
import '../workspace/search/fill_gaps.dart';
import '../workspace/search/fill_states.dart';
import '../workspace/search/finds.dart';
import '../workspace/search/search_opponents.dart';
import '../workspace/workspace.dart';
import 'environment.dart';

/// Builds the [Workspace] over the [AppEnvironment] and keeps its owners in step
/// with the rest of the app: the engine follows the settings, and a change
/// to the repertoire files makes what was read from them be read again.
final class WorkspaceWiring {
  WorkspaceWiring(
    this._env, {
    required this._session,
    required this._saver,
    required this._catalog,
    required this._filter,
    required GamesCache games,
    required this._books,
    required this._masterGamesChanged,
  }) : _gamesCache = games {
    _catalog.addListener(_filesChanged);
    _saver.addListener(_saveAnswered);
    _env.store.addListener(_corpusChanged);
  }

  final AppEnvironment _env;
  final Listenable _masterGamesChanged;
  final DocumentSession _session;
  final DocumentSaver _saver;
  final RepertoireCatalog _catalog;
  final FileFilter _filter;
  final GamesCache _gamesCache;
  final Books _books;

  late final workspace = Workspace(
    jobs: _jobs,
    session: _session,
    inspection: _inspection,
    review: _review,
    solitaire: _solitaire,
    audit: _audit,
    boardBook: _boardBook,
    saver: _saver,
    settings: _env.settings,
    analysis: _analysis,
    explorer: _explorer,
    games: _games,
    replies: _replies,
    gaps: _gaps,
    shelf: _shelf,
    books: _books,
    tree: _tree,
    fill: _fill,
    finds: _finds,
    myGamesTree: _myGamesTree,
    openings: _openings,
    coresAvailable: _env.coresAvailable,
  );

  late final _openings = OpeningNames(_env.openingBook);

  late final _analysis = EngineAnalysis(
    _session,
    _env.startAnalysisEngine,
    multiPv: _env.settings.value.engineLines,
    elsewhere: _tree.board,
    switched: (on) => unawaited(
      _env.settings.update(_env.settings.value.copyWith(engineOn: on)),
    ),
  );

  late final _review = GameReview(
    session: _session,
    jobs: _jobs,
    launch: _env.startJobEngine,
  );

  late final _solitaire = Solitaire(
    _session,
    _analysis,
    launch: _env.startEngine,
    jobs: _jobs,
  );

  late final _boardBook = BoardBook(
    session: _session,
    shelf: _shelf,
    books: _books,
  );

  late final _inspection = CollectionAnalysis(
    source: _session,
    store: _env.store,
    launch: _env.startAnalysisEngine,
    sourceEngine: _analysis,
    multiPv: _env.settings.value.engineLines,
  );

  late final _fileTree = FileTree(filter: _filter);
  late final _myGamesTree = MyGamesTree(
    accounts: _env.accounts,
    cache: _gamesCache,
  );
  late final _databases = ExplorerDatabases(
    lichess: _env.lichessExplorer,
    book: _env.masterBook,
    thisFile: _fileTree,
    myGames: _myGamesTree,
    whole: WholeGames(corpus: _env.masterCorpus, path: _env.masterGames),
    twicChanged: _masterGamesChanged,
  );
  late final _explorer = Explorer(
    session: _session,
    settings: _env.settings,
    databases: _databases,
    debounce: _env.explorerDelay,
  );
  late final _games = GameFetcher(
    databases: _databases,
    documents: _env.store,
    collections: _env.folders.collections,
  );

  late final _answers = RepertoireAnswers(
    files: _env.chapterFiles,
    documents: _env.store,
  );
  late final _replyModel = ReplyModel(
    models: _env.models,
    settings: _env.settings,
  );
  late final _gaps = GapHunt(
    session: _session,
    model: _replyModel,
    settings: _env.settings,
    answers: _answers,
  );
  late final _replies = Replies(
    session: _session,
    model: _replyModel,
    settings: _env.settings,
    gaps: _gaps,
  );

  /// The one heavy engine job at a time: a search, its lines, an audit, a
  /// game review, a tournament.
  late final _jobs = EngineJobs(
    _analysis,
    analysisTab: _inspection.engine,
    boardCores: () =>
        _env.settings.value.boardCoresBesideJob(_env.coresAvailable),
  );

  /// For owners outside the workspace whose engines are one of the jobs.
  EngineJobs get jobs => _jobs;

  late final _audit = ChapterAudit(
    session: _session,
    jobs: _jobs,
    launch: _env.startJobEngine,
    evalCache: _env.evalCache,
    store: _env.audits,
    model: _replyModel,
    settings: _env.settings,
    answers: _answers,
    lookups: _env.lookups,
  );

  late final _shelf = RepertoireShelf(
    files: _env.chapterFiles,
    documents: _env.store,
  );
  late final _tree = RepertoireTree(
    session: _session,
    shelf: _shelf,
    books: _books,
  );

  late final _fill = FillGaps(
    session: _session,
    jobs: _jobs,
    documents: _env.store,
    tools: _fillTools,
    keepTree: _env.keepTree,
    loadTree: _env.loadTree,
    pendingWrites: _env.pendingWrites,
    finds: _finds,
    openings: _openings,
    clock: _env.now,
  );

  late final _finds = Finds(
    store: _env.finds,
    clock: _env.now,
    pendingWrites: _env.pendingWrites,
  );

  /// A second Stockfish for the fill, with the pane's table and all but the
  /// few cores the pane's own engine keeps for the run. Quitting it when the
  /// run ends costs nothing the pane has to rebuild.
  Future<FillToolsResult> _fillTools(FillRequest request) async {
    if (request.method == SearchMethod.mainline) return _bookTools();
    final started = await _env.startJobEngine();
    if (started is StartFailed) return FillUnavailable(started.reason);
    final engine = (started as Started).engine;
    final local = CachedEvaluator(
      FixedDepthEvaluator(engine, depth: request.evalDepth),
      _env.evalCache(),
      depth: request.evalDepth,
    );
    final remote = request.source == EvaluationSource.stockfish
        ? null
        : SearchEvaluator(
            source: request.source,
            fallback: local,
            minDepth: request.evalDepth,
            run: _env.lookups.run(),
          );
    return FillReady(
      evaluator: remote ?? local,
      candidates: FixedDepthCandidates(engine, depth: request.evalDepth),
      policy: opponentFor(
        request,
        models: _env.models,
        explorer: _env.lichessExplorer,
        book: _env.masterBook,
      ),
      continuations: FixedDepthEvaluator(engine, depth: request.evalDepth),
      release: () async {
        remote?.close();
        await engine.quit();
      },
    );
  }

  /// ChessDB through the environment's one client, a run of its own, the
  /// master games on this machine for the opponent's replies, and a
  /// Stockfish that starts only if ChessDB does not know a position.
  FillToolsResult _bookTools() => BookReady(
    chessDb: ChessDbMoves(_env.lookups.run()),
    practiceAt: MastersPlayed(_env.masterBook).at,
    engine: OnDemandEvaluator(
      _env.startJobEngine,
      depth: bookEngineDepth,
      enough: bookEngineEnough,
    ),
  );

  /// Applies engine settings without launching analysis. Each app session
  /// starts off; the workspace switch or E enables it on demand.
  Future<void> start() async {
    final s = _env.settings.value;
    _engineRunsWith = _runsWith(s);
    _analysis
      ..setLines(s.engineLines)
      ..showThreat(s.engineThreat);
    _inspection.engine
      ..setLines(s.engineLines)
      ..showThreat(s.engineThreat);
    _env.settings.addListener(_engineSettings);
    // The switch as it was left: a mode that hides an answer turns the
    // engine off for itself when the answer comes up.
    if (s.engineOn) unawaited(_analysis.enable());
  }

  /// What the engine was last started with, so a settings change that
  /// touches neither which engine it is, its threads nor its table does not
  /// restart it.
  (String, int, int)? _engineRunsWith;

  static (String, int, int) _runsWith(Settings s) =>
      (s.analysisEngine, s.engineCores, s.engineMemoryMb);

  /// More lines at once, or a new process for another engine, new threads
  /// or a new table.
  void _engineSettings() {
    final s = _env.settings.value;
    _analysis
      ..setLines(s.engineLines)
      ..showThreat(s.engineThreat);
    _inspection.engine
      ..setLines(s.engineLines)
      ..showThreat(s.engineThreat);
    final wanted = _runsWith(s);
    if (_engineRunsWith != wanted) {
      _engineRunsWith = wanted;
      unawaited(_analysis.restart());
      unawaited(_inspection.engine.restart());
    }
  }

  /// The repertoire files were listed anew: what the gaps and the explorer's Book
  /// read from them is read again.
  int _catalogInputs = -1;
  void _filesChanged() {
    if (_catalogInputs == _catalog.inputsRevision) return;
    _catalogInputs = _catalog.inputsRevision;
    final change = _catalog.admittedChange;
    final all = change == null;
    final source = _session.source;
    final repertoire = source == null
        ? null
        : _catalog.repertoireOf(source.path);
    if (!all && _mayBeOwnSave(change)) {
      // One the saver never answered for cannot be proven its own.
      if (_landing != null) _gaps.refreshAnswers();
      _landing = change;
      _saveAnswered();
    } else if (all || (repertoire != null && change.touches(repertoire))) {
      _gaps.refreshAnswers();
    } else if (change.folder) {
      _answers.forget();
    } else {
      // Another repertoire's chapter: read again when a chapter beside it
      // is next walked.
      _answers.forgetFile(change.path);
      if (change.movedTo case final to?) _answers.forgetFile(to);
    }
    final inputs = _books.inputs(_books.active);
    if (all || inputs.any(change.touches)) {
      _tree.forget();
    } else {
      // The shelf holds every book, not only the one in use: a book taken
      // up next, or a game checked against it, reads the change.
      _shelf.forget();
    }
  }

  /// A save of the open chapter, admitted before the saver has its answer.
  DocumentChange? _landing;

  /// A commit to the open chapter's own file may be this session's autosave,
  /// which the store announces while the saver still awaits it.
  bool _mayBeOwnSave(DocumentChange change) =>
      change.kind == DocumentChangeKind.saved &&
      !change.folder &&
      change.movedTo == null &&
      change.revision != null &&
      change.path == _session.source?.path;

  /// Decides on [_landing] once the saver can say whose commit it was. Its
  /// own receipt changed nothing the live tree does not already answer for,
  /// so only that file's other chapters are read again; any other write to
  /// the file reads the whole repertoire again.
  void _saveAnswered() {
    final change = _landing;
    if (change == null) return;
    if (identical(_saver.lastReceipt?.committed, change.revision)) {
      _landing = null;
      _answers.forgetFile(change.path);
    } else if (_saver.state is! Saving) {
      _landing = null;
      _gaps.refreshAnswers();
    }
  }

  /// Download timestamps are not the source: revoke the corpus at its actual
  /// committed PGN boundary, including creations and folder relocations.
  void _corpusChanged() {
    final change = _env.store.lastChange;
    if (change != null && change.touches(_gamesCache.folder)) {
      _myGamesTree.forget();
    }
  }

  void dispose() {
    _env.store.removeListener(_corpusChanged);
    _env.settings.removeListener(_engineSettings);
    _catalog.removeListener(_filesChanged);
    _saver.removeListener(_saveAnswered);
    _fill.dispose();
    _audit.dispose();
    _jobs.dispose();
    _openings.dispose();
    _finds.dispose();
    _review.dispose();
    _solitaire.dispose();
    _boardBook.dispose();
    _inspection.dispose();
    _analysis.dispose();
    _replies.dispose();
    _gaps.dispose();
    _explorer.dispose();
    _fileTree.dispose();
    _myGamesTree.dispose();
    _tree.dispose();
    _shelf.dispose();
    _games.dispose();
  }
}
