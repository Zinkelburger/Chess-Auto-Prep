import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/chapter.dart';
import '../../chess/pgn/chapter_edit.dart';
import '../../chess/pgn/game_review.dart';
import '../../chess/pgn/game_tree.dart';
import '../../diagnostics/log.dart';
import '../../engines/engine.dart';
import '../../engines/engine_line.dart';
import '../../engines/engine_supervisor.dart';
import '../../engines/fixed_depth.dart';
import '../../storage/chapter_files.dart' show ChapterRef;
import '../analysis/engine_jobs.dart';
import '../document/document_session.dart';
import '../document/session_results.dart' show HandEdits;
import '../latest.dart';

/// A bounded whole-game review. Navigation to another game or an edit cancels
/// it; completed results land as one undoable edit against the exact snapshot.
///
/// Whether the review writes into the game is the user's choice, [annotate]:
/// turning it off takes the review's evaluations, marks and lines back out,
/// turning it on puts the last review back in. The graph shows either way.
///
/// A review is one of the heavy engine jobs ([EngineJobs]): it does not start
/// while another holds the machine, and none starts while it runs.
final class GameReview extends ChangeNotifier {
  GameReview({
    required this.session,
    required this._jobs,
    required this.launch,
  }) {
    session.anyChange.addListener(_follow);
  }
  final DocumentSession session;
  final EngineJobs _jobs;
  final Future<EngineStart> Function() launch;
  Search? _search;
  Object? _chapter;
  bool _disposed = false;
  bool _applying = false;
  final _reviews = Latest();
  bool running = false;
  int completed = 0;
  int total = 0;
  String? problem;
  int depth = 14;
  final List<ReviewValue> _values = [];

  /// Whether a finished review is written into the game.
  bool _annotate = true;

  // A mode switch can change the session's save policy while the engine runs.
  bool _holdEdits = false;

  /// Remember the current Read or Edit policy if the review finishes elsewhere.
  void followReadEdit() => _holdEdits = session.holdsEdits;

  /// The last finished review, for the game it was of, while that game's
  /// main line is still the one it reviewed.
  ({Object? game, List<Fen> fens, List<ReviewValue> values})? _last;

  Object? get _game => (session.source, session.game);

  List<ReviewValue>? get _lastHere {
    final last = _last;
    final tree = session.tree;
    if (last == null || last.game != _game || tree == null) return null;
    final fens = _mainlineFens(tree);
    if (fens.length != last.fens.length) return null;
    for (var ply = 0; ply < fens.length; ply++) {
      if (fens[ply].position != last.fens[ply].position) return null;
    }
    return last.values;
  }

  /// Positions on the main line: the start, then after each move.
  int get positions => switch (session.tree) {
    final tree? => tree.mainLine.length + 1,
    null => 0,
  };

  List<ReviewValue?> get values {
    if (running && identical(session.chapter, _chapter)) {
      return List.unmodifiable(_values);
    }
    final tree = session.tree;
    if (tree == null) return const [];
    final List<ReviewValue?> stored = [
      storedReviewValue(tree.rootComment),
      for (final move in tree.mainLine) storedReviewValue(move.comment),
    ];
    return _lastHere ?? stored;
  }

  /// Whether the game on the board carries this review's annotations.
  bool get annotated {
    final tree = session.tree;
    if (tree == null) return false;
    if (_looked case (final at, final has) when identical(at, tree)) {
      return has;
    }
    final has = hasReview(tree);
    _looked = (tree, has);
    return has;
  }

  /// The tree last looked through for a review, and whether it has one: the
  /// pane asks on every move of the cursor, and looking reads every comment.
  (GameTree, bool)? _looked;

  /// What the switch shows: the game's own state once it has a review in
  /// it, otherwise what the next review will do.
  bool get annotate => annotated || _annotate;

  /// Whether the switch can change anything now.
  bool get canAnnotate =>
      !running &&
      session.readOnly == null &&
      (annotated || _lastHere != null || !values.any((v) => v != null));

  void setAnnotate(bool on) {
    _annotate = on;
    problem = null;
    if (!on && annotated) {
      problem = session.apply(removeReview);
    } else if (on && !annotated) {
      if (_lastHere case final values?) {
        problem = session.apply((now) => annotateGame(now, values));
      }
    }
    notifyListeners();
  }

  void _follow() {
    // Another file ends a review of every game, even if this one comes
    // back before the next position is asked about.
    if (_batchSource case final source? when session.source != source) {
      _batchSource = null;
      stop();
    }
    if (!_applying &&
        _chapter != null &&
        !identical(_chapter, session.chapter)) {
      stop();
      _chapter = null;
      problem = null;
    }
    if (!_disposed) notifyListeners();
  }

  void stop() {
    _reviews.cancel();
    final search = _search;
    if (search != null) unawaited(search.stop());
  }

  /// Whether what is on the board may be reviewed: not a lesson or a puzzle,
  /// whose files the mode only follows and whose answers it would tell.
  bool get _reviewable =>
      session.shownTo == null &&
      (session.isScratch || session.handEdits != HandEdits.none);

  Future<void> start() async {
    if (_disposed || running) return;
    followReadEdit();
    session.snapshot();
    final chapter = session.chapter;
    if (chapter == null || !_reviewable) return;
    if (chapter.game == null && chapter.lines.length != 1) {
      problem = 'Open a single game to review.';
      notifyListeners();
      return;
    }
    final positions = _mainlineFens(chapter.tree);
    if (!_jobs.take(this, 'reviewing the game', kind: EngineJobKind.review)) {
      problem = _jobs.blockingMessage;
      notifyListeners();
      return;
    }
    final ticket = _reviews.begin();
    final requestedDepth = depth;
    final writeAnnotations = annotate;
    _chapter = chapter;
    running = true;
    completed = 0;
    total = positions.length;
    problem = null;
    _values.clear();
    notifyListeners();
    bool current() => ticket.current && identical(session.chapter, chapter);
    await _withEngine('game review', current, (engine) async {
      for (final fen in positions) {
        if (!current()) return;
        final value = await _evaluate(engine, fen, requestedDepth);
        if (!current()) return;
        _values.add(value);
        completed++;
        notifyListeners();
      }
      if (!current()) return;
      final values = List<ReviewValue>.unmodifiable(_values);
      _last = (game: _game, fens: positions, values: values);
      _applying = true;
      try {
        problem = session.readOnly != null
            ? null
            : session.apply(
                writeAnnotations
                    ? (now) => annotateGame(now, values)
                    : removeReview,
                hold: _holdEdits,
              );
        _chapter = session.chapter;
      } finally {
        _applying = false;
      }
    });
  }

  /// Runs [review] with an engine of its own, and says when it could not
  /// finish while it is still [current]. However it ends the engine is let
  /// go, the machine is free for another job, and nothing is running.
  Future<void> _withEngine(
    String what,
    bool Function() current,
    Future<void> Function(Engine engine) review,
  ) async {
    Engine? engine;
    try {
      switch (await launch()) {
        case StartFailed(:final reason):
          throw EngineFailure(reason);
        case Started(engine: final started):
          engine = started;
          await review(started);
      }
    } on Object catch (error) {
      if (current()) {
        log.w(what, error);
        problem = 'The $what could not finish: $error';
      }
    }
    _search = null;
    try {
      await engine?.quit();
    } on Object catch (error) {
      log.w('close the $what engine', error);
      if (!_disposed) problem = 'The review engine could not close cleanly.';
    }
    _batchSource = null;
    batch = null;
    running = false;
    _jobs.release(this);
    if (!_disposed) notifyListeners();
  }

  /// While every game of the file is being reviewed: which one of how many.
  ({int game, int of})? batch;

  /// The file every game of which is being reviewed.
  ChapterRef? _batchSource;

  /// The games of the open file a review of them all would cover: each one
  /// read whole, with moves, that carries no review yet.
  ///
  /// None while the file's moves are still on their way from another
  /// isolate; listeners hear when they arrive. Kept per chapter, whose games
  /// never change: an edit or a review is another chapter.
  List<int> get unreviewedGames {
    final chapter = session.chapter;
    if (chapter == null || chapter.lines.length < 2) return const [];
    if (_unreviewed case (final at, final games) when identical(at, chapter)) {
      return games;
    }
    if (movesBeingRead(chapter.lines) case final reading?) {
      if (!identical(_awaitingMoves, chapter)) {
        _awaitingMoves = chapter;
        void arrived() {
          if (_disposed || !identical(session.chapter, chapter)) return;
          notifyListeners();
        }

        unawaited(reading.then((_) => arrived(), onError: (_) => arrived()));
      }
      return const [];
    }
    // The games of a very large file are not read to count them: reviewing
    // them all would take weeks.
    if (manyUnread(chapter.lines)) return const [];
    final games = List<int>.unmodifiable([
      for (final (index, line) in chapter.lines.indexed)
        if (line.isWhole &&
            line.tree != null &&
            line.tree!.children.isNotEmpty &&
            !hasReview(line.tree!))
          index,
    ]);
    _unreviewed = (chapter, games);
    return games;
  }

  (Chapter, List<int>)? _unreviewed;

  /// The chapter whose moves a listener is waiting for, so one is added.
  Chapter? _awaitingMoves;

  /// Whether every game can be reviewed now: the review writes into each,
  /// so the file must take edits and the switch must be on.
  bool get canReviewAll =>
      !running &&
      annotate &&
      session.readOnly == null &&
      _reviewable &&
      unreviewedGames.isNotEmpty;

  /// Reviews every game of the open file that has no review, one after
  /// another, writing each into its game as it ends: one undoable edit per
  /// game. Moving between the games goes on while it runs; another file or
  /// Stop ends it, keeping what was written. A game whose main line the user
  /// changed meanwhile, or whose edit was refused, is left as it is and
  /// [problem] counts it.
  Future<void> startAll() async {
    if (_disposed || running) return;
    followReadEdit();
    session.snapshot();
    final source = session.source;
    final chapter = session.chapter;
    if (source == null || chapter == null || !_reviewable) return;
    final games = [
      for (final index in unreviewedGames)
        (index: index, fens: _mainlineFens(chapter.lines[index].tree!)),
    ];
    if (games.isEmpty) return;
    if (!_jobs.take(this, 'reviewing the games', kind: EngineJobKind.review)) {
      problem = _jobs.blockingMessage;
      notifyListeners();
      return;
    }
    final ticket = _reviews.begin();
    final requestedDepth = depth;
    running = true;
    problem = null;
    // Not one game's review: moving to another game does not end it.
    _chapter = null;
    _batchSource = source;
    bool current() => ticket.current && session.source == source;
    var unwritten = 0;
    await _withEngine('review of the games', current, (engine) async {
      for (final (number, game) in games.indexed) {
        if (!current()) return;
        batch = (game: number + 1, of: games.length);
        completed = 0;
        total = game.fens.length;
        notifyListeners();
        final values = <ReviewValue>[];
        for (final fen in game.fens) {
          if (!current()) return;
          values.add(await _evaluate(engine, fen, requestedDepth));
          completed++;
          notifyListeners();
        }
        if (!current()) return;
        if (_writeInto(game.index, game.fens, values)) continue;
        // The next game going well does not make up for this one.
        unwritten++;
        problem = unwritten == 1
            ? 'One game changed and was not annotated. Analyze the games again.'
            : '$unwritten games changed and were not annotated. '
                  'Analyze the games again.';
      }
    });
  }

  /// Writes the review of game [index], read at [fens], into it. False when
  /// the file did not take the edit, which the log says why, or the game is
  /// no longer the one reviewed.
  bool _writeInto(int index, List<Fen> fens, List<ReviewValue> values) {
    var same = false;
    _applying = true;
    try {
      final refused = session.apply((now) {
        same = _sameMainline(now, index, fens);
        return same
            ? annotateGame(now, values, game: index)
            : const ChapterUnchanged();
      }, hold: _holdEdits);
      return same && refused == null;
    } finally {
      _applying = false;
    }
  }

  /// Whether game [index] of [chapter] still has the main line [fens] were
  /// read from: a review of positions the game no longer reaches is not
  /// written into it.
  static bool _sameMainline(Chapter chapter, int index, List<Fen> fens) {
    final tree = index < chapter.lines.length
        ? chapter.lines[index].tree
        : null;
    if (tree == null) return false;
    final now = _mainlineFens(tree);
    if (now.length != fens.length) return false;
    for (var ply = 0; ply < now.length; ply++) {
      if (now[ply].position != fens[ply].position) return false;
    }
    return true;
  }

  /// The start, then the position after each move of [tree]'s main line.
  static List<Fen> _mainlineFens(GameTree tree) => [
    tree.rootFen,
    for (final move in tree.mainLine) move.fen,
  ];

  Future<ReviewValue> _evaluate(Engine engine, Fen fen, int depth) async {
    final search = _search = engine.analyse(fen, multiPv: 1, depth: depth);
    EngineLine? verdict;
    await for (final line in search.lines) {
      if (line.multiPv == 1) verdict = line;
    }
    _search = null;
    if (verdict == null ||
        (verdict.depth < depth &&
            verdict.score is! MateIn &&
            verdict.pv.isNotEmpty)) {
      throw const EngineFailure(
        'The engine stopped before finishing a position.',
      );
    }
    final white = fen.whiteToMove ? verdict.score : verdict.score.negated;
    final eval = white is MateIn
        ? '#${white.mating ? '' : '-'}${white.moves.abs()}'
        : white.text;
    return ReviewValue(packedCp(white).cp, eval, verdict.pv);
  }

  void goTo(int ply) => session.cursor.goTo(NodePath.of(List.filled(ply, 0)));

  @override
  void dispose() {
    _disposed = true;
    _reviews.close();
    stop();
    session.anyChange.removeListener(_follow);
    super.dispose();
  }
}
