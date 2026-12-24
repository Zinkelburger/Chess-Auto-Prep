import 'dart:async';

import 'package:dartchess/dartchess.dart' show Position, Side;
import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/generation/draft_chapter.dart' show chapterPins;
import '../../chess/generation/evaluation_source.dart';
import '../../chess/generation/mainline_book.dart';
import '../../chess/generation/search.dart';
import '../../chess/generation/search_config.dart';
import '../../chess/generation/search_node.dart';
import '../../chess/generation/search_result.dart';
import '../../chess/pgn/chapter.dart' show Chapter;
import '../../chess/pgn/game_tree.dart' show GameTree;
import '../../chess/pgn/tree_edit.dart' show positionOf;
import '../../diagnostics/log.dart';
import '../../storage/chapter_files.dart';
import '../../storage/generation_trees.dart';
import '../../storage/pending_writes.dart';
import '../../storage/pgn_document_store.dart' as store;
import '../analysis/engine_jobs.dart';
import '../document/document_session.dart';
import '../document/generated_draft.dart';
import '../explorer/opening_names.dart';
import '../latest.dart';
import 'fill_lines.dart';
import 'fill_states.dart';
import 'finds.dart';
import 'search_opponents.dart';
import 'search_tree_saver.dart';
import 'search_trees.dart';

/// The expectimax search from the board: the Search tab.
///
/// Owns the one run at a time, its progress and the tree it built, which
/// the Search tab reads as the board moves: a search only gets the values.
/// Reads the [DocumentSession] for the position, the line to it and the
/// side at the bottom of the board when the run starts, then works from that
/// snapshot: a run stays where it was started, so the user may go on
/// reading and moving about the board meanwhile, and the tree so far is
/// shown as each level of it is done. Holds the machine ([EngineJobs]) for
/// the length of the run, so it never shares one with the board's engine
/// or an audit.
///
/// On a repertoire chapter the values can then be turned into lines: a
/// draft chapter written through the store as a new file beside it. The
/// chapter itself is never touched.
final class FillGaps extends ChangeNotifier {
  FillGaps({
    required this._session,
    required this._jobs,
    required store.PgnDocumentStore documents,
    required this._tools,
    this._keepTree,
    this._loadTree,
    PendingWrites? pendingWrites,
    this.finds,
    this.openings,
    this._clock = DateTime.now,
  }) : _store = documents,
       _pending = pendingWrites ?? PendingWrites() {
    _board = _boardNow;
    _session.anyChange.addListener(_boardChanged);
    _jobs.addListener(_jobsChanged);
  }

  final DocumentSession _session;
  final EngineJobs _jobs;
  final store.PgnDocumentStore _store;
  final FillToolsFactory _tools;
  final TreeKeeper? _keepTree;
  final TreeLoader? _loadTree;
  final DateTime Function() _clock;

  /// Lets the way out wait for a tree or draft still being written. A write
  /// that fails retains its destination and frozen content until a retry
  /// succeeds. An uncertain write must never become a second publication.
  final PendingWrites _pending;

  /// Where what each stopped run points out is kept: the Positions list.
  final Finds? finds;

  /// Names a draft's lines after their openings; unnamed without it.
  final OpeningNames? openings;

  FillState _state = const FillIdle();
  late final _trees = SearchTrees(session: _session, load: _loadTree);
  LinesState? _lines;
  late final _drafts = FillLines(
    owner: this,
    jobs: _jobs,
    store: _store,
    tools: _tools,
    pending: _pending,
    engineDepths: _engineDepths,
    bestLines: _bestLines,
    clock: _clock,
    closed: () => _disposed,
    openings: openings,
  );
  late final _keeper = SearchTreeSaver(
    pending: _pending,
    keep: _keepTree,
    changed: () {
      if (!_disposed) notifyListeners();
    },
  );
  String? get treeSaveProblem => _keeper.problem;
  bool get canRetryTree => _keeper.canRetry;
  Future<void> retryTree() => _keeper.retry();
  void discardTreeSave() => _keeper.discard();

  void discardDraftSave() {
    if (!_drafts.discard()) return;
    _lines = const LinesFailed(
      'Draft save abandoned. Any file already written was kept.',
    );
    if (!_disposed) notifyListeners();
  }

  bool get canDiscardDraft => _lines is LinesFailed && _drafts.saving;

  /// The run under way, from its start until its tools are handed back and
  /// what it found is saved; null between runs. It searches while the
  /// [state] is [FillRunning]; after that it only saves and lets go.
  _Run? _underway;
  bool _disposed = false;

  FillState get state => _state;

  /// Whether the run under way was asked to stop, either kind, or the
  /// owner has gone.
  bool get _stopping =>
      _disposed ||
      switch (_state) {
        FillRunning(:final stopping) => stopping,
        _ => false,
      };

  /// Whether what the run under way finds is to be thrown away: it was
  /// cancelled, or the owner has gone.
  bool get _discarded =>
      _disposed ||
      switch (_state) {
        FillRunning(:final cancelling) => cancelling,
        _ => false,
      };

  /// The tree of the last run, as far as it has got: filled in while the
  /// run goes and kept until the next one starts.
  FillFound? get found => _trees.found;

  /// What became of turning the last run into lines, once asked.
  LinesState? get lines => _lines;

  bool get running => _state is FillRunning;

  final _engineDepths = <String, int>{};

  /// The engine's best line from each position it scored this session,
  /// by four-field position: what a drafted line that stops mid-fight is
  /// continued with.
  final _bestLines = <String, List<String>>{};

  int? engineDepthAt(Fen fen) => _engineDepths[fen.position];

  // One ticket for every delayed start, whether it is loading a saved
  // tree or waiting for the previous root to be saved. New intent overtakes
  // both paths, even if navigation returns to the same position (ABA).
  final _starts = Latest();

  /// The engine as the run under way asks it: one for both of its sides.
  EngineAnswers? _answers;
  CandidateAnswers? _shortlists;

  /// The method, engine source and depth the cached scores and lines were
  /// found with: those of the last run started.
  (SearchMethod, EvaluationSource, int)? _scope;
  (Object?, Fen, Side)? _board;
  (Object?, Fen, Side) get _boardNow => (
    _session.source ?? _session.analysisPage,
    _session.cursor.fen,
    _session.orientation,
  );

  /// The board's position in the newest tree searched for [side], the
  /// bottom of the board unless another is asked for.
  SearchNode? nodeAtBoard({FillRequest? request, Side? side}) =>
      _trees.nodeAtBoard(request: request, side: side);

  /// Whether a search that covers the board has done all [request] asks
  /// there, so going on would add nothing.
  bool doneAtBoard(FillRequest request) => _trees.doneAtBoard(request);

  /// A running search stays where it was started while the board moves
  /// within its document; it stops, keeping what it has, when the document
  /// or the side at the bottom changes, or a puzzle hides the moves.
  void _boardChanged() {
    final next = _boardNow;
    if (next == _board) return;
    _starts.cancel();
    final sameDocument = next.$1 == _board?.$1 && next.$3 == _board?.$3;
    _board = next;
    if (running && (!sameDocument || _session.shownTo != null)) {
      finish();
      _releaseSoon();
    }
  }

  /// Whether a search can start now: a position is on the board and not
  /// hidden, no search is running and no other engine job holds the
  /// machine.
  bool get canStart =>
      !_disposed &&
      !_jobs.heldByOther(this) &&
      _underway == null &&
      !_drafts.saving &&
      !canRetryTree &&
      _lines is! LinesWriting &&
      _session.chapter != null &&
      _session.shownTo == null;

  /// Whether the last run can be written as lines: it is over, and there
  /// is a chapter to draft them beside ([_draftsBeside]).
  bool get canMakeLines =>
      !_disposed &&
      _state is FillDone &&
      _draftsBeside != null &&
      _lines is! LinesWriting &&
      _lines is! LinesWritten &&
      _lines is! LinesAdded;

  /// The draft [draft] gave its lines to their chapter and is gone: the
  /// row that offered to open it has nothing to open, and the same lines
  /// are not made a second time from the same search.
  void draftAdded(ChapterRef draft) {
    if (_disposed) return;
    if (_lines case LinesWritten(
      draft: final written,
    ) when written.path == draft.path && written.section == draft.section) {
      _lines = const LinesAdded();
      notifyListeners();
    }
  }

  /// Whether the last run was made on another document than the one on the
  /// board, so what became of it says nothing about this board. An analysis
  /// board saved as a chapter is still the board that was searched.
  bool get isElsewhere {
    final found = _trees.found;
    if (found == null) return false;
    return switch (found.target.document) {
      ChapterRef(:final path, :final section) =>
        _session.source?.path != path || _session.source?.section != section,
      final page =>
        (_session.source != null || page != _session.analysisPage) &&
            _draftsBeside == null,
    };
  }

  /// The chapter the last run's lines are drafted beside: the repertoire
  /// chapter it was started on, for the chapter's side, when this app may
  /// write it. A run started anywhere else takes the chapter now on the
  /// board when that holds the line the run started from, as an analysis
  /// board saved into a repertoire after its search does.
  (Chapter, ChapterRef)? get _draftsBeside {
    final found = _trees.found;
    if (found == null) return null;
    if (found.chapter case final own?) return own;
    final target = found.target;
    final chapter = _session.chapter;
    final source = _session.source;
    if (chapter == null ||
        source == null ||
        chapter.game != null ||
        chapter.side != target.side ||
        _session.orientation != target.side ||
        _session.readOnly != null ||
        chapter.tree.rootFen != target.rootFen) {
      return null;
    }
    final line = chapter.tree.lineTo(target.cursor);
    if (line.length != target.sans.length) return null;
    for (var i = 0; i < line.length; i++) {
      if (line[i].san != target.sans[i]) return null;
    }
    return (chapter, source);
  }

  /// Starts a run, or answers why it did not: the one sentence the screen
  /// shows. Null when it started.
  Future<String?> start(
    FillRequest request, {
    SearchNode? seed,
    SearchNode? mirrorSeed,
  }) async {
    if (_busy() case final busy?) return busy;
    final chapter = _session.chapter;
    final tree = _session.tree;
    if (chapter == null || tree == null) return 'Nothing is on the board.';
    if (_session.shownTo != null) return 'Finish the puzzle first.';
    final root = positionOf(_session.cursor.fen);
    if (root == null) return 'The position on the board cannot be searched.';
    final target = _boardTarget(chapter, tree);
    // A board searched on is the player's: the next line looked at does not
    // take it over under the run.
    if (_session.isScratch) _session.analysisPage.passing = false;
    _starts.cancel();
    seed ??= _trees.seedAtBoard(request, target.side, target.pins);
    final mirror = request.mirrored ? target.mirror : null;
    if (mirror != null) {
      mirrorSeed ??=
          _trees.seedAtBoard(request, mirror.side, mirror.pins) ??
          mirrorStart(seed);
    }
    _trees.remember();
    final scope = (request.method, request.source, request.evalDepth);
    if (_scope != scope) {
      // Scores' depths and principal variations share one evaluation scope.
      // A cached score in the next run may supply neither; retaining an old
      // line would silently draft with a different source or depth.
      _engineDepths.clear();
      _bestLines.clear();
    }
    _scope = scope;
    _underway = _Run();
    _trees.found = seed == null
        ? null
        : FillFound(target: target, request: request, tree: seed);
    _trees.mirror = mirror == null || mirrorSeed == null
        ? null
        : FillFound(target: mirror, request: request, tree: mirrorSeed);
    _lines = null;
    _drafts.forget();
    _set(
      FillRunning(
        nodes: _held(seed, request) ?? 1,
        depth: _reached(seed, request),
        of: request.linePlies,
      ),
    );
    _jobs.take(this, 'searching', kind: EngineJobKind.search);
    try {
      await _run(request, target, root, seed, mirrorSeed);
    } on Object catch (error) {
      log.w('search ${target.label}', error);
      _set(
        const FillFailed('The search could not finish. Try starting it again.'),
      );
    } finally {
      await _finishRun();
    }
    return null;
  }

  /// How deep a search that goes on from [seed] already is, no deeper than
  /// it is asked to go. A mainline book may go on from its first moves,
  /// however long its lines are, and says where once it has looked.
  static int _reached(SearchNode? seed, FillRequest request) {
    if (request.method == SearchMethod.mainline) return 0;
    final plies = seed == null ? 0 : pliesIn(seed);
    final asked = _within(request);
    return asked == null || plies < asked ? plies : asked;
  }

  /// How many of [seed]'s positions a search for [request] keeps.
  static int? _held(SearchNode? seed, FillRequest request) =>
      seed == null ? null : nodesIn(seed, plies: _within(request));

  /// The half-moves [request] goes no deeper than.
  static int? _within(FillRequest request) => request.linePlies;

  /// Why a search cannot start now, whatever is on the board; null when
  /// nothing stands in its way.
  String? _busy() {
    if (_disposed) return 'The search owner is closed.';
    if (_underway != null) return 'A search is already running.';
    if (_jobs.heldByOther(this)) return _jobs.blockingMessage;
    if (canRetryTree) return 'Finish saving the previous search tree first.';
    if (_drafts.saving || _lines is LinesWriting) {
      return 'Finish saving the accepted draft first.';
    }
    return null;
  }

  /// The line on the board as a search's target, with its chapter when the
  /// search may draft lines into it: a repertoire the user may write, for
  /// the side it is played from.
  FillTarget _boardTarget(Chapter chapter, GameTree tree) {
    final side = _session.orientation;
    final source = _session.source;
    final repertoire =
        source != null && chapter.game == null && chapter.side == side;
    return FillTarget(
      rootFen: tree.rootFen,
      cursor: _session.cursor.value,
      sans: [for (final move in tree.lineTo(_session.cursor.value)) move.san],
      side: side,
      chapter: repertoire && _session.readOnly == null
          ? (chapter, source)
          : null,
      document: source ?? _session.analysisPage,
      keptBeside: _session.readOnly == null ? source : null,
      pins: repertoire ? chapterPins(chapter) : const {},
    );
  }

  /// Continue the newest tree from this board whose settings match, including
  /// after restart: values of different settings are never mixed. With
  /// [orAfresh], the Expectimax button, a board with nothing to continue is
  /// searched from nothing.
  Future<String?> resume(FillRequest request, {bool orAfresh = false}) async {
    if (!canStart) return 'Finish the current search or save first.';
    final ticket = _starts.begin();
    final board = _boardNow;
    final side = _session.orientation;
    bool moved() => ticket.overtaken || board != _boardNow || !canStart;
    String changed() => board != _boardNow
        ? 'The board changed while loading the search.'
        : 'The search request changed while loading the saved tree.';
    final target = switch ((_session.chapter, _session.tree)) {
      (final chapter?, final tree?) => _boardTarget(chapter, tree),
      _ => null,
    };
    final seed = await _trees.seedFor(request, side, target);
    if (moved()) return changed();
    final mirror = request.mirrored
        ? await _trees.seedFor(request, side.opposite, target)
        : null;
    if (moved()) return changed();
    final mirrorSeed = mirror is SearchNode ? mirror : null;
    if (seed is SearchNode) {
      return start(request, seed: seed, mirrorSeed: mirrorSeed);
    }
    if (!orAfresh) return seed as String;
    log.i('search afresh: $seed');
    return start(request, mirrorSeed: mirrorSeed);
  }

  Future<void> _run(
    FillRequest request,
    FillTarget target,
    Position root,
    SearchNode? seed,
    SearchNode? mirrorSeed,
  ) async {
    _answers = null;
    _shortlists = null;
    final tools = await _toolsFor(request, target);
    if (tools == null) return;
    // Asked for, the other side is searched beside this one, on the same
    // engine, and stops with it unless this one ran its whole depth.
    SearchResult? ended;
    final mirroring = tools is! FillReady || !request.mirrored
        ? null
        : _buildMirror(
            tools,
            request,
            target.mirror,
            root,
            mirrorSeed,
            stopped: () => ended != null && ended is! SearchComplete,
          );
    final (config, result) = await _build(tools, request, target, root, seed);
    ended = result;
    final mirror = await mirroring;
    await _released();
    if (_disposed) return;
    if (_discarded) {
      _trees.found = _trees.mirror = null;
      _set(const FillIdle());
      return;
    }
    final (tree, stoppedBy, why) = _treeOf(
      result,
      database: request.replies != ReplySource.maia,
    );
    if (tree == null) {
      _endEmpty(result, request, target, why!);
      return;
    }
    _show(target, request, tree, complete: result is SearchComplete);
    // A mirror with no move under the board has nothing to show or keep.
    final other = switch (mirror == null ? null : _treeOf(mirror.$2).$1) {
      final OurNode tree => tree,
      final OpponentNode tree => tree,
      _ => null,
    };
    if (other == null) {
      _trees.mirror = null;
    } else {
      _show(target.mirror, request, other, mirror: true);
    }
    final reached = _state is FillRunning ? (_state as FillRunning).depth : 0;
    if (why != null) log.w('search ${target.label}', why);
    log.i(
      'search ${target.label}: ${nodesIn(tree)} positions${_askedOf(tools)}',
    );
    final done = FillDone(
      nodes: nodesIn(tree),
      depth: result is SearchComplete ? request.linePlies ?? reached : reached,
      complete: result is SearchComplete,
      budgetReached:
          result is SearchIncomplete && result.reason == StopReason.nodeBudget,
      sourceLost:
          result is SearchIncomplete &&
          result.reason == StopReason.sourceUnavailable,
      stoppedBy: stoppedBy,
    );
    await _publish(target, request, tree, config, result, done, [
      if (other != null) (other, mirror!.$1, mirror.$2 is SearchComplete),
    ]);
  }

  /// Ends a run that has no tree. One stopped while the board itself was being
  /// scored has nothing to keep, and the engine quit under the question has
  /// not failed.
  void _endEmpty(
    SearchResult result,
    FillRequest request,
    FillTarget target,
    String why,
  ) {
    if (_stopping) {
      _set(const FillIdle());
      return;
    }
    log.w('search ${target.label}', why);
    _set(FillFailed(_notBegun(result, request.method)));
  }

  /// What a mainline book cost in questions, for the log; nothing to say of
  /// a search.
  static String _askedOf(FillToolsResult tools) => switch (tools) {
    BookReady(:final chessDb, :final engine) =>
      ', ${chessDb.requests} questions to ChessDB, ${engine.asked} to Stockfish',
    _ => '',
  };

  /// The run's engine or book, kept to be released; null when there is
  /// none, or the run was given up while it started.
  Future<FillToolsResult?> _toolsFor(
    FillRequest request,
    FillTarget target,
  ) async {
    final tools = await _tools(request);
    final Future<void> Function() release;
    switch (tools) {
      case FillUnavailable(:final reason):
        if (!_disposed) _failed('search ${target.label}', reason);
        return null;
      case FillReady(release: final done):
        release = done;
      case BookReady(:final engine):
        release = tools.release;
        _underway!.interrupt = engine.quit;
    }
    // Disposed or cancelled while the engine was starting: dispose and
    // cancel had nothing to release then, so this engine is let go here or
    // its process outlives the run.
    _underway!.release = release;
    if (_discarded) {
      await _released();
      _set(const FillIdle());
      return null;
    }
    return tools;
  }

  /// The same search for the other side, or null when it could not be made:
  /// its values are an extra, so its failure is logged and never the run's.
  Future<(SearchConfig, SearchResult)?> _buildMirror(
    FillReady tools,
    FillRequest request,
    FillTarget target,
    Position root,
    SearchNode? seed, {
    required CancelSignal stopped,
  }) async {
    try {
      return await _build(
        tools,
        request,
        target,
        root,
        seed,
        mirror: true,
        stopped: () => _stopping || _state is! FillRunning || stopped(),
      );
    } on Object catch (error) {
      log.w('search ${target.label} for ${target.side.name}', error);
      return null;
    }
  }

  /// The tree [tools] build from [root], or from [seed]: the expectimax
  /// search, or the mainline book; and the settings it is saved under.
  Future<(SearchConfig, SearchResult)> _build(
    FillToolsResult tools,
    FillRequest request,
    FillTarget target,
    Position root,
    SearchNode? seed, {
    bool mirror = false,
    CancelSignal? stopped,
  }) async {
    int? lastPly() => switch (_state) {
      FillRunning(:final lastPly) => lastPly,
      _ => null,
    };
    if (tools case BookReady(:final chessDb)) {
      final book = MainlineConfig(
        side: target.side,
        branchPlies: request.branchPlies,
        replyFloor: request.replyFloor,
        pins: target.pins,
      );
      return (
        SearchConfig(
          side: target.side,
          horizonPlies: book.linePlies,
          lossLimitCp: null,
          pins: target.pins,
        ),
        await buildMainlineBook(
          root: root,
          seed: seed,
          config: book,
          movesAt: chessDb.bookAt,
          practiceAt: tools.practiceAt,
          engineAt: (position) async {
            _thinking(true);
            final move = await tools.engineAt(position, lines: _bestLines);
            _thinking(false);
            return move;
          },
          isCancelled: () => _stopping,
          lastPly: lastPly,
          onProgress: _progress,
          onSnapshot: (tree) => _show(target, request, tree),
        ),
      );
    }
    final engine = tools as FillReady;
    final config = request.expectimaxFor(
      target.side,
      seeded: _held(seed, request) ?? 0,
      pins: target.pins,
    );
    final shortlist = engine.candidates;
    return (
      config,
      await buildSearchTree(
        root: root,
        seed: seed,
        config: config,
        evaluator: _answers ??= EngineAnswers(
          engine.evaluator,
          depths: _engineDepths,
          lines: _bestLines,
        ),
        policy: engine.policy,
        candidates: shortlist == null
            ? null
            : _shortlists ??= CandidateAnswers(shortlist),
        isCancelled: stopped ?? () => _stopping,
        lastPly: lastPly,
        onProgress: mirror ? null : _progress,
        onLevel: mirror ? null : _levelProgress,
        onSnapshot: (tree) => _show(target, request, tree, mirror: mirror),
      ),
    );
  }

  /// Shows the run as done at once, then keeps its tree beside the chapter
  /// and its positions in the Positions list in the background.
  Future<void> _publish(
    FillTarget target,
    FillRequest request,
    SearchNode tree,
    SearchConfig config,
    SearchResult result,
    FillDone done,
    List<(SearchNode, SearchConfig, bool)> mirrors,
  ) async {
    _set(done);
    final source = target.keptBeside;
    final saving = <Future<void>>[
      if (finds?.record(
            tree,
            rootFen: target.rootFen,
            prefix: target.sans,
            side: target.side,
            elo: request.elo,
          )
          case final recording?)
        recording.then<void>((_) {}),
      if (source != null && _keepTree != null)
        () async {
          for (final (tree, config, complete) in [
            ...mirrors,
            (tree, config, result is SearchComplete),
          ]) {
            await _keeper.save(source, tree, config, complete, request);
          }
        }(),
    ];
    final work = Future.wait(saving).then<void>(
      (_) {},
      onError: (Object error) => log.w('save search results', error),
    );
    _pending.watch(this, work);
    await work;
  }

  void _show(
    FillTarget target,
    FillRequest request,
    SearchNode tree, {
    bool mirror = false,
    bool complete = false,
  }) {
    if (_discarded) return;
    final found = FillFound(
      target: target,
      request: request,
      tree: tree,
      complete: complete,
    );
    if (mirror) {
      _trees.mirror = found;
    } else {
      _trees.found = found;
    }
    notifyListeners();
  }

  /// The tree [result] holds, whole or cut short, and, when the engine or
  /// the model stopped it, a few words for the status line and the full
  /// reason with the position for the log. The tree is null only when the
  /// board itself could not be scored. A [database] of games says why in a
  /// sentence the user can act on (log in, no connection, no games here),
  /// so that is what the status line says.
  (SearchNode?, String?, String?) _treeOf(
    SearchResult result, {
    bool database = false,
  }) => switch (result) {
    SearchIncomplete(:final tree, reason: StopReason.unscored) => (
      tree,
      'Stockfish could not answer where ChessDB had nothing',
      'Stockfish gave no answer at a position ChessDB does not know',
    ),
    SearchIncomplete(:final tree, reason: StopReason.unanswered) => (
      tree,
      'ChessDB left some positions unanswered; Resume asks again',
      'ChessDB left some positions unanswered',
    ),
    SearchComplete(:final tree) ||
    SearchIncomplete(:final tree) => (tree, null, null),
    PolicyMissing(:final fen, :final reason, :final tree) => (
      tree,
      database ? reason : 'the opponent model could not answer',
      'The opponent model could not answer at ${fen.value}: $reason',
    ),
    EvaluationFailed(:final fen, :final reason, :final tree) => (
      tree,
      'the engine could not score a position',
      'The engine could not score ${fen.value}: $reason',
    ),
  };

  /// Why there is no tree at all, for the screen: the board itself could not
  /// be answered. The position is on the board and need not be named.
  static String _notBegun(SearchResult result, SearchMethod method) =>
      switch (result) {
        EvaluationFailed(:final reason) when method == SearchMethod.mainline =>
          reason,
        EvaluationFailed(:final reason) =>
          'The engine could not score this position: $reason',
        PolicyMissing(:final reason) =>
          'The opponent model could not answer here: $reason',
        SearchComplete() || SearchIncomplete() => 'Nothing was found here.',
      };

  /// Writes the last run's best lines, and the traps on them, into a draft
  /// chapter beside the one it was started on. The chapter is read as it
  /// was when the run started: what it already plays is left out.
  Future<void> makeLines() async {
    final found = _trees.found;
    final drafting = _draftsBeside;
    if (found == null || drafting == null || !canMakeLines) return;
    final (chapter, source) = drafting;
    _lines = const LinesWriting();
    notifyListeners();
    final work = _drafts.write(found, chapter, source).catchError((
      Object error,
    ) {
      log.w('generate repertoire lines', error);
      return (const DraftNotWritten('The draft could not be prepared.'), 0);
    });
    _pending.watch(this, work);
    final (result, lines) = await work;
    if (_disposed) return;
    if (!identical(_trees.found, found)) {
      log.i('lines from ${source.path}: written for a search since replaced');
      return;
    }
    switch (result) {
      case DraftWritten(:final ref):
        log.i('lines from ${source.path}: $lines in ${ref.path}');
        _lines = LinesWritten(draft: ref, lines: lines);
      case DraftNotWritten(:final reason):
        log.w('lines from ${source.path}', reason);
        _lines = LinesFailed(reason);
    }
    notifyListeners();
  }

  /// Stops the run where it is and forgets it. The engine is handed back at
  /// once so an evaluation in flight comes back empty rather than being
  /// waited for.
  void cancel() {
    _starts.cancel();
    if (_state case final FillRunning running) {
      _set(running.copyWith(cancelling: true));
      _releaseSoon();
    }
  }

  /// Stops the search after the expansion under way and keeps what it has
  /// found: the search goes level by level, so what it has is every move
  /// to the depth it reached. Nothing to do once a stop is asked for.
  void finish() {
    _starts.cancel();
    if (_state case final FillRunning running when !running.stopping) {
      _set(running.copyWith(finishing: true));
      if (_underway?.interrupt case final interrupt?) unawaited(interrupt());
    }
  }

  /// Lets the level under way finish, every position at the depth the
  /// search has reached scored, then stops and keeps the tree. Asked again
  /// it changes nothing: the level it named is the one it stops after.
  void finishLevel() {
    _starts.cancel();
    if (_state case final FillRunning running
        when !running.stopping && running.lastPly == null) {
      // Before the first expansion is done there is no level to finish but
      // the first.
      _set(running.copyWith(lastPly: running.depth < 1 ? 1 : running.depth));
    }
  }

  /// Every path awaits the same release, including a cancellation that began
  /// cleanup before the search's last engine answer arrived.
  Future<void> _released() => _underway?.released() ?? Future.value();

  void _releaseSoon() {
    unawaited(
      _released().catchError((Object error) {
        // The active run still observes this failure and reports it. Detached
        // cancel/dispose must also consume it, rather than create a zone error.
        log.w('release search tools', error);
      }),
    );
  }

  Future<void> _finishRun() async {
    try {
      await _released();
    } on Object catch (error) {
      log.w('release search tools', error);
      _set(
        const FillFailed(
          'The search tools could not close cleanly. Try starting the search again.',
        ),
      );
    } finally {
      _underway?.ended.complete();
      _underway = null;
      _jobs.release(this);
      if (!_disposed) notifyListeners();
    }
  }

  void _progress(SearchProgress progress) {
    if (_state case final FillRunning running) {
      _set(running.copyWith(nodes: progress.nodes, depth: progress.depth));
    }
  }

  void _thinking(bool thinking) {
    if (_state case final FillRunning running) {
      _set(running.copyWith(thinking: thinking));
    }
  }

  void _levelProgress(int done, int of) {
    if (_state case final FillRunning running when of > 0) {
      _set(running.copyWith(levelShare: done / of));
    }
  }

  void _failed(String action, String reason) {
    log.w(action, reason);
    _set(FillFailed(reason));
  }

  void _set(FillState state) {
    if (_disposed) return;
    _state = state;
    notifyListeners();
  }

  /// Another job took or gave back the machine: whether a search may
  /// start has changed.
  void _jobsChanged() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _session.anyChange.removeListener(_boardChanged);
    _jobs.removeListener(_jobsChanged);
    _disposed = true;
    _starts.close();
    _releaseSoon();
    super.dispose();
  }
}

/// One run, from its start until its tools are handed back and what it
/// found is saved.
final class _Run {
  /// Completes when the run is over: what a search following the board
  /// waits for before it starts again.
  final ended = Completer<void>();

  /// Hands the run's engine or book back; null until the tools have
  /// started.
  Future<void> Function()? release;
  Future<void>? _releasing;

  /// Gives up a question too long for a pause to wait for: the mainline
  /// book's engine thinks for a minute where a search's takes a moment.
  Future<void> Function()? interrupt;

  /// The one release of the run's tools, however many paths ask for it.
  Future<void> released() {
    if (_releasing case final releasing?) return releasing;
    final done = release;
    release = null;
    if (done == null) return Future.value();
    return _releasing = Future<void>.sync(done);
  }
}
