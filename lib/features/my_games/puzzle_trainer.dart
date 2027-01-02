import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../chess/fen.dart';
import '../../chess/pgn/chapter_edits.dart' show playedAlready;
import '../../chess/pgn/game_tree.dart';
import '../../chess/pgn/tree_edit.dart' show positionOf;
import '../../chess/pv_text.dart';
import '../../chess/tactics/puzzle.dart';
import '../../chess/tactics/puzzle_edits.dart';
import '../../chess/tactics/puzzle_run.dart';
import '../../chess/tactics/right_answers.dart';
import '../../engines/engine_supervisor.dart';
import '../../engines/right_answers_check.dart';
import '../../storage/chapter_files.dart';
import '../../storage/settings_store.dart';
import '../../workspace/analysis/engine_analysis.dart';
import '../../workspace/board/board_claim.dart';
import '../../workspace/document/document_session.dart';
import 'puzzle_state.dart';
import 'tactics_set.dart';

/// Puts a game of the set on the board, through the window's door for
/// documents, and answers whether it got there.
typedef OpenPuzzle = Future<bool> Function(ChapterRef set, int game);

/// How long the opponent's reply waits after a right move, so the move just
/// made is seen before the answer to it.
const replyDelay = Duration(milliseconds: 600);

/// How long a solved puzzle stays up before the next one, with auto-advance.
const advanceDelay = Duration(seconds: 3);

/// How long a puzzle is up before its right answers are looked for.
const checkDelay = Duration(milliseconds: 400);

/// A sitting of puzzles over the workspace: the run, the puzzle on the
/// board, and what the user does to it.
///
/// A puzzle is a game of the set with the workspace showing only the moves
/// found so far ([DocumentSession.showOnlyTo]). The board's moves come here
/// instead of into the document; the stored one moves the cursor along the
/// answer and the opponent's reply follows, another that is as good solves
/// the puzzle too, and a wrong one is said and left off the board. The first attempt at each puzzle is written back into
/// its game's headers, in the set format's order.
///
/// Whatever game of the set comes onto the board while a run is going —
/// from the list, the next button, the arrow keys — is the puzzle; another
/// document ends the puzzle on the board but not the run. Once the puzzle
/// has been put down ([putDown]: something else has the board), a game of
/// the set arriving is just a game until a puzzle is asked for again. A
/// puzzle put down comes back as it was left: the moves found, the words
/// about the last one, the clock.
///
/// The puzzles of one game can be played in a sitting of their own
/// ([startGame]). A sitting already under way waits aside with its results
/// and is there to go on with once the game's is over.
final class PuzzleTrainer extends ChangeNotifier {
  PuzzleTrainer({
    required this._set,
    required DocumentSession session,
    required this._analysis,
    required this._settings,
    required this._open,
    this.answersEngine,
    this._now = DateTime.now,
  }) : _session = session,
       _showing = (source: session.source, game: session.game) {
    _session.addListener(_documentChanged);
    _session.anyChange.addListener(_positionChanged);
    _analysis.addListener(_analysisChanged);
  }

  final TacticsSet _set;
  final DocumentSession _session;
  final EngineAnalysis _analysis;
  final SettingsStore _settings;
  final OpenPuzzle _open;
  final DateTime Function() _now;

  /// Starts the small engine that finds every right answer of a puzzle
  /// nobody has looked at yet: one made before the app kept them, or from a
  /// review a file carries.
  final Future<EngineStart> Function()? answersEngine;
  final board = ValueNotifier<BoardClaim?>(null);

  /// The search for the right answers of the puzzle up, begun a moment
  /// after it comes up and kept in the puzzle, so it is made once in its
  /// life and mostly before the solver has moved.
  RightAnswersCheck? _check;
  Timer? _checkTimer;

  /// What the searches found, for a puzzle the file would not take it for.
  final _found = <String, RightAnswers>{};

  /// The move waiting for that search to say whether it is right.
  PvMove? _tried;

  /// A right answer other than the stored one, once accepted.
  PvMove? _alternativeMove;

  PuzzleRun? _run;
  PuzzleUp? _up;

  /// The puzzle put down before it was done with, to come back as it was.
  _Left? _left;

  /// The sittings under way when a game's own was started, latest last.
  final _aside = <({PuzzleRun run, _Left? left})>[];
  Timer? _replyTimer;
  Timer? _advanceTimer;
  PuzzleUp? _replyDue;
  PuzzleUp? _advanceDue;
  bool _suspended = false;

  /// Set by [putDown] and cleared by the next puzzle asked for, so walking
  /// the set's games in another mode does not put puzzles up behind it.
  bool _parked = false;
  bool _disposed = false;

  /// The document and game the session had on the board when last heard,
  /// so an edit, a flip or an answer hidden is not taken for a game coming.
  ({ChapterRef? source, int? game}) _showing;

  /// The sitting under way, or null.
  PuzzleRun? get run => _run;

  /// The puzzle on the board, or null when none is.
  PuzzleUp? get up => _up;

  /// What the last run came to, until the user closes it or goes on with
  /// another puzzle; null otherwise.
  Recap? get recap => _up == null ? _finished : null;
  Recap? _finished;

  bool get autoAdvance => _settings.value.autoAdvance;

  /// Keeps [on] in the settings, for this sitting and the next launch. The
  /// pane listens here, not to the settings, so this says it changed.
  void setAutoAdvance(bool on) {
    if (!on) {
      _advanceTimer?.cancel();
      _advanceTimer = null;
      _advanceDue = null;
    }
    if (on == autoAdvance) return;
    unawaited(_settings.update(_settings.value.copyWith(autoAdvance: on)));
    notifyListeners();
  }

  /// Pauses delayed work while shutdown drains accepted writes. The current
  /// puzzle, answer frontier and run stay intact if the close is cancelled.
  void suspend() {
    if (_disposed || _suspended) return;
    _suspended = true;
    _stopTimers();
    _withdraw();
    _stopChecking();
    notifyListeners();
  }

  /// Restarts a pending delay only for the exact puzzle state it belonged to.
  /// The full delay runs again, so cancelling close never jumps immediately.
  void resume() {
    if (_disposed || !_suspended) return;
    _suspended = false;
    _armReply();
    _armAdvance();
    _lookForAnswers();
  }

  /// Starts a run over the puzzles not solved yet, or over the whole list
  /// when [first] is one that is, from [first] when given: the ones above it
  /// come after the last.
  Future<void> start({Puzzle? first}) async {
    if (_disposed || _suspended) return;
    final solved =
        first != null && _set.standingOf(first) == PuzzleStanding.solved;
    final queue = [
      for (final puzzle in solved ? _set.queue : _set.toPlay) puzzle.fen,
    ];
    if (first != null && !queue.contains(first.fen)) queue.insert(0, first.fen);
    if (queue.isEmpty) return;
    await _begin(PuzzleRun(queue: queue), first: first?.fen);
  }

  /// Starts a sitting of just the puzzles of the user's game [gameId], in
  /// the order they were played, or goes on with the one under way. Another
  /// sitting waits aside until this one is over.
  Future<void> startGame(String gameId) async {
    if (_disposed || _suspended) return;
    final queue = [for (final puzzle in _set.ofGame(gameId)) puzzle.fen];
    if (queue.isEmpty) return;
    if (listEquals(_run?.queue, queue)) return continueSession();
    await _beginOver(PuzzleRun(queue: queue));
  }

  /// Puts [puzzle] up now, in the run under way or in a new one from it.
  Future<void> show(Puzzle puzzle) async {
    if (_disposed || _suspended) return;
    if (_run == null) return start(first: puzzle);
    await _bringUp(puzzle.fen);
  }

  /// The puzzles are in front of the user again: the sitting that was put
  /// down goes on where it was, unless a recap is being read.
  void comeBack() {
    if (_disposed || _up != null || recap != null) return;
    _parked = false;
    unawaited(continueSession());
  }

  /// The set is on its way to the board, whose puzzle takes the sitting up
  /// again as it arrives.
  void expect() {
    if (recap == null) _parked = false;
  }

  /// Returns to a parked session without discarding its results. It waits on
  /// while the set cannot be read, which says nothing of its puzzles.
  Future<void> continueSession() async {
    if (_disposed || _suspended || _run == null || _up != null) return;
    if (_set.state is SetLoading || _set.state is SetUnreadable) return;
    final run = _run!;
    final available = {for (final puzzle in _set.puzzles) puzzle.fen};
    final wanted = _left?.up.puzzle.fen ?? run.seen.lastOrNull;
    final next = available.contains(wanted)
        ? wanted
        : run.queue.where(available.contains).firstOrNull;
    if (next == null) return end();
    await _bringUp(next);
  }

  /// The failed and skipped puzzles of the last run that can be played
  /// again: one deleted since is not among them.
  List<Fen> get retry {
    final again = _finished?.retry ?? const <Fen>[];
    if (_set.state is! SetReady) return again;
    final held = {for (final puzzle in _set.puzzles) puzzle.fen};
    return [...again.where(held.contains)];
  }

  /// Plays [retry]; with none left the recap is put away.
  Future<void> retryMistakes() async {
    if (_disposed || _suspended) return;
    final again = retry;
    if (again.isEmpty) return closeRecap();
    await _beginOver(PuzzleRun(queue: again));
  }

  /// Puts the recap away.
  void closeRecap() {
    _finished = null;
    notifyListeners();
  }

  /// Ends the run and shows what it came to. A sitting this one was started
  /// over is the one under way again, put down as it was left.
  void end() {
    final run = _run;
    if (run == null) return;
    _cancelTimers();
    _stopChecking();
    _finished = run.recap;
    final before = _aside.isEmpty ? null : _aside.removeLast();
    _run = before?.run;
    if (_run == null) _set.hold(on: false);
    _left = before?.left;
    if (before != null) _parked = true;
    if (_up != null) {
      _up = null;
      _session.showOnlyTo(null);
    }
    notifyListeners();
  }

  /// Takes the puzzle off the board and keeps the run: something else has
  /// the board now, and nothing played on it is judged. [continueSession]
  /// puts the puzzle back as it is now; one clicked in the list comes up in
  /// the same run.
  void putDown() {
    _parked = true;
    if (_up == null) return;
    _setDown();
    _session.showOnlyTo(null);
    notifyListeners();
  }

  /// Notes the puzzle up as it stands and takes it down.
  void _setDown() {
    final up = _up;
    if (up == null) return;
    final alternative = up.finished ? _alternativeMove : null;
    // First, so a check under way is noted as called off.
    _cancelTimers();
    _stopChecking();
    // Taking the move off the board tells the window, which may have put the
    // puzzle down for that already.
    _left = (
      up: _up ?? _left?.up ?? up,
      cursor: _set.isOpen && _session.game == up.puzzle.index
          ? _session.cursor.value
          : up.frontier,
      alternative: alternative,
      at: _now(),
    );
    _up = null;
  }

  /// A move made on the board. On a puzzle it is judged; anywhere else it
  /// goes into the document as usual.
  void play(String uci) {
    if (_disposed || _suspended) return;
    final up = _up;
    if (up == null || !_set.isOpen) return _session.playMove(uci);
    if (up.waiting) return;
    final reached = playedAlready(
      _session.chapter!,
      at: _session.cursor.value,
      uci: uci,
    );
    if (up.finished) {
      // Once found or shown, the answer can be walked on the board; nothing
      // else is played into the set.
      if (reached != null) _session.cursor.goTo(reached);
      return;
    }
    if (_session.cursor.value != up.frontier) return;
    if (reached == up.frontier.mainChild) return _advance(up);
    final move = pvMoves(_session.cursor.fen, [uci]).firstOrNull;
    if (move != null) _judge(up, move);
  }

  /// Whether [move], which is not the stored answer, answers too. Mate always
  /// does and the game's own move never does; for the rest the puzzle knows
  /// every right move, or is being looked at now.
  void _judge(PuzzleUp up, PvMove move) {
    if (positionOf(move.after)?.isCheckmate ?? false) return _accept(up, move);
    if (up.found == 0 && move.san == up.puzzle.played) return _missed(up, move);
    final right = _rightAnswers(up.puzzle)?[up.found ~/ 2];
    if (right != null) {
      if (right.contains(move.san)) return _accept(up, move);
      if (!right.contains(moreAnswers)) return _missed(up, move);
    }
    _tried = move;
    _showAlternative(move);
    _up = up.copyWith(feedback: const CheckingAnswer(), waiting: true);
    notifyListeners();
    if (right != null) {
      unawaited(_judgeAlone(up, move));
    } else if (_check == null) {
      unawaited(_findAnswers());
    }
  }

  void _accept(PuzzleUp up, PvMove move) {
    _alternativeMove = move;
    _solved(
      up,
      feedback: AlternativeSolved(
        move.san,
        best: up.puzzle.answer[up.found],
        mateIn: up.found == 0 ? mateMissed(up.puzzle.note) : null,
      ),
    );
    _showAlternative(move);
  }

  static String _key(Puzzle puzzle) =>
      '${puzzle.fen.value} ${puzzle.answer.join(' ')}';

  /// Every right answer of [puzzle], or null when nobody has looked.
  RightAnswers? _rightAnswers(Puzzle puzzle) =>
      _found[_key(puzzle)] ?? puzzle.right;

  /// Looks for the right answers of the puzzle up soon, unless they are
  /// known: not at once, so stepping through puzzles starts no engines.
  void _lookForAnswers() {
    final up = _up;
    if (up == null || up.finished || _check != null) return;
    if (_rightAnswers(up.puzzle) != null || answersEngine == null) return;
    _checkTimer?.cancel();
    _checkTimer = Timer(checkDelay, () => unawaited(_findAnswers()));
  }

  Future<void> _findAnswers() async {
    _checkTimer?.cancel();
    _checkTimer = null;
    final puzzle = _up?.puzzle;
    if (puzzle == null) return;
    final launch = answersEngine;
    if (launch == null) return _notChecked('No engine available.');
    final check = _check = RightAnswersCheck(launch);
    final (:answers, :problem) = await check.find(
      puzzle.fen,
      puzzle.answer,
      mate: missedMate(puzzle.note),
    );
    if (_disposed || !identical(_check, check)) return;
    _check = null;
    // Not one turn for each move to find: the answer cannot be played out.
    if (answers == null || answers.length != puzzle.movesToFind) {
      return _notChecked(
        problem.isEmpty ? 'The answer could not be read.' : problem,
      );
    }
    _keepAnswers(puzzle, answers);
    final (tried, waiting) = (_tried, _up);
    if (tried == null || waiting == null) return;
    _tried = null;
    board.value = null;
    _judge(waiting.copyWith(waiting: false), tried);
  }

  /// Compares [move] with the best one there: it is not among the answers
  /// known, and there may be more. A right one is known from then on.
  Future<void> _judgeAlone(PuzzleUp up, PvMove move) async {
    final launch = answersEngine;
    if (launch == null) return _notChecked('No engine available.');
    final (puzzle, turn) = (up.puzzle, up.found ~/ 2);
    _stopChecking();
    final check = _check = RightAnswersCheck(launch);
    final (:right, :problem) = await check.judge(
      _session.cursor.fen,
      move,
      mate: turn == 0 && missedMate(puzzle.note),
    );
    if (_disposed || !identical(_check, check)) return;
    _check = null;
    if (right == null) return _notChecked(problem);
    if (right) {
      _keepAnswers(puzzle, [
        for (final (at, moves) in _rightAnswers(puzzle)!.indexed)
          at == turn
              ? [
                  ...moves.where((san) => san != moreAnswers),
                  move.san,
                  moreAnswers,
                ]
              : moves,
      ]);
    }
    final waiting = _up;
    if (_tried == null || waiting == null) return;
    _tried = null;
    board.value = null;
    final tried = waiting.copyWith(waiting: false);
    right ? _accept(tried, move) : _missed(tried, move);
  }

  /// Keeps [answers] with [puzzle] and in its file.
  void _keepAnswers(Puzzle puzzle, RightAnswers answers) {
    _found[_key(puzzle)] = answers;
    final up = _up;
    if (up == null || !_set.isOpen) return;
    _session.apply(
      (set) => writeAnswers(
        set,
        index: up.puzzle.index,
        fen: up.puzzle.fen,
        right: answers,
      ),
    );
  }

  /// Nobody could say whether the move tried is right: it is not graded, and
  /// trying again looks again.
  void _notChecked(String reason) {
    if (_tried == null) return;
    _tried = null;
    board.value = null;
    _up = _up?.copyWith(feedback: AnswerNotChecked(reason), waiting: false);
    notifyListeners();
  }

  void _showAlternative(PvMove move) {
    board.value = BoardClaim(
      fen: move.after,
      orientation: _session.orientation,
      onMove: null,
      lastMove: move.uci,
    );
  }

  /// Analyze the accepted move without adding it to the stored answer.
  void inspectAlternative() {
    final move = _alternativeMove;
    final up = _up;
    if (move == null || up == null || !up.finished) return;
    _alternativeMove = null;
    board.value = null;
    _session.cursor.showCommentLine(up.frontier, [move], 0);
  }

  // The engine's switch must inspect the same position as Analyze.
  void _analysisChanged() {
    if (!_disposed && _analysis.enabled) inspectAlternative();
  }

  void _positionChanged() {
    if (_disposed || board.value == null) return;
    if (_session.cursor.value != _up?.frontier) {
      _withdraw();
      notifyListeners();
    }
  }

  /// Takes back the move being checked, or the other answer on the board.
  void _withdraw() {
    _alternativeMove = null;
    board.value = null;
    if (_tried != null) _notChecked('Check cancelled. Try again.');
  }

  void _stopChecking() {
    _checkTimer?.cancel();
    _checkTimer = null;
    final check = _check;
    _check = null;
    if (check != null) unawaited(check.cancel());
  }

  void _advance(PuzzleUp up) {
    final path = up.frontier.mainChild;
    _session.showOnlyTo(path);
    _session.cursor.goTo(path);
    final next = up.advanced(path);
    if (next.found >= next.puzzle.answer.length) return _solved(next);
    _up = next.copyWith(
      feedback: Correct(next.userMovesFound, next.puzzle.movesToFind),
      waiting: true,
    );
    _replyDue = _up;
    _armReply();
    notifyListeners();
  }

  /// The opponent's move of the answer, then the solver's turn again — or
  /// the end, for an answer that finishes on the opponent's move.
  void _reply() {
    final up = _up;
    if (up == null || _disposed || _suspended) return;
    final path = up.frontier.mainChild;
    _session.showOnlyTo(path);
    _session.cursor.goTo(path);
    final next = up.advanced(path).copyWith(waiting: false);
    if (next.found >= next.puzzle.answer.length) return _solved(next);
    _up = next;
    notifyListeners();
  }

  void _solved(PuzzleUp up, {Feedback feedback = const Solved()}) {
    _up = up.copyWith(feedback: feedback, waiting: false, finished: true);
    _record(up, Outcome.solved);
    _session.showOnlyTo(null);
    if (autoAdvance) {
      _advanceDue = _up;
      _armAdvance();
    }
    notifyListeners();
  }

  void _missed(PuzzleUp up, PvMove move) {
    _up = up.copyWith(feedback: Incorrect(move.san));
    _record(up, Outcome.failed);
    notifyListeners();
  }

  /// Shows the rest of the answer and steps to its next move. Nothing is
  /// written, then or when the puzzle is played again after a reset or a
  /// step back: a revealed puzzle counts as skipped.
  void showSolution() {
    if (_disposed || _suspended) return;
    final up = _up;
    if (up == null || up.finished) return;
    _cancelTimers();
    _run = _run?.revealedAt(up.puzzle.fen);
    final rest =
        _session.tree?.lineTo(_session.tree!.endOfLineFrom(up.frontier)) ??
        const [];
    _up = up.copyWith(
      feedback: Revealed([for (final node in rest.skip(up.found)) node.san]),
      waiting: false,
      finished: true,
    );
    _session.showOnlyTo(null);
    _session.cursor.goTo(up.frontier.mainChild);
    notifyListeners();
  }

  /// Back to the puzzle's position with the answer hidden again. The
  /// attempt already made still stands.
  void reset() {
    if (_disposed || _suspended) return;
    final up = _up;
    if (up == null) return;
    _cancelTimers();
    // The rating just given stays: up.puzzle still holds the file's old one.
    _up = PuzzleUp.start(
      up.puzzle,
      at: _now(),
      decided: up.decided,
    ).copyWith(stars: up.stars);
    _session.showOnlyTo(const NodePath.root());
    _session.cursor.goTo(const NodePath.root());
    notifyListeners();
  }

  /// The next puzzle of the run, or the recap after the last.
  Future<void> next() async {
    if (_disposed || _suspended) return;
    final run = _run;
    if (run == null) return;
    _cancelTimers();
    var following = run.after(_up?.puzzle.fen);
    // A puzzle deleted since the run began is passed over. Only a set that
    // was read can say a puzzle is gone: one that is loading or could not
    // be read has no puzzles, and would end the sitting.
    if (_set.state is SetReady) {
      while (following != null &&
          _set.puzzles.every((p) => p.fen != following)) {
        following = run.after(following);
      }
    }
    if (following == null) return end();
    await _bringUp(following);
  }

  /// The puzzle shown before the one on the board in this run, or null.
  Fen? get _before {
    final run = _run;
    final current = _up?.puzzle.fen;
    if (run == null) return null;
    final at = current == null ? run.seen.length : run.seen.indexOf(current);
    return at > 0 ? run.seen[at - 1] : null;
  }

  bool get hasPrevious => _before != null;

  /// Back to the puzzle shown before this one. An attempt already made at
  /// it still stands, so trying it again writes nothing.
  Future<void> previous() async {
    if (_disposed || _suspended) return;
    final before = _before;
    if (before == null) return;
    _cancelTimers();
    await _bringUp(before);
  }

  /// Rates the puzzle on the board, 1 to 5; 0 takes the rating away. One
  /// star hides it from the queue from now on; a run never shows a puzzle
  /// twice, so the run under way is not changed.
  void rate(int stars) {
    if (_disposed || _suspended) return;
    final up = _up;
    if (up == null) return;
    _cancelTimers(keepAccepted: true);
    final refusal = _session.apply(
      (set) => ratePuzzle(
        set,
        index: up.puzzle.index,
        fen: up.puzzle.fen,
        stars: stars,
      ),
    );
    _up = up.copyWith(stars: stars, saveProblem: () => refusal);
    notifyListeners();
  }

  /// Begins [run] with the one under way, if any, kept for after it.
  Future<void> _beginOver(PuzzleRun run) {
    if (_run case final under?) {
      _setDown();
      _aside.add((run: under, left: _left));
    }
    return _begin(run);
  }

  Future<void> _begin(PuzzleRun run, {Fen? first}) async {
    _finished = null;
    _left = null;
    _run = run;
    _set.hold(on: true);
    notifyListeners();
    await _bringUp(first ?? run.queue.first);
  }

  /// Puts the puzzle at [fen] on the board: another game of the set when
  /// the set is open, through the window's door when it is not. The session
  /// says when it got there, and [_documentChanged] takes it from there.
  Future<void> _bringUp(Fen fen) async {
    if (_disposed || _suspended) return;
    _parked = false;
    final puzzle = _set.puzzles.where((p) => p.fen == fen).firstOrNull;
    if (puzzle == null) return;
    if (_set.isOpen && _session.game != null) {
      if (_session.game == puzzle.index) return _putUp(puzzle);
      return _session.showGame(puzzle.index);
    }
    await _open(_set.ref, puzzle.index);
  }

  /// The session changed. A game of the set arriving while a run is going
  /// is the puzzle; any other document, or a game of the set that is no
  /// puzzle, takes it away. When the puzzle up is deleted the sitting goes
  /// on with its next one, not with the game that took its place in the file.
  void _documentChanged() {
    final showing = (source: _session.source, game: _session.game);
    final puzzle = _puzzleShown(showing.game);
    final up = _up;
    final same = up != null && puzzle != null && _same(up.puzzle, puzzle);
    // A file read again shows its game whole: the answer goes back.
    if (same && !up.finished && _session.shownTo == null) {
      _session.showOnlyTo(up.frontier);
      _session.cursor.goTo(up.frontier);
    }
    if (showing == _showing && (up == null || same)) {
      return;
    }
    final sameSource = showing.source == _showing.source;
    _showing = showing;
    if (puzzle != null && _run != null && !_parked) {
      // The same puzzle at another index, as when an earlier one is
      // deleted: it keeps its progress, answer and engine.
      if (up != null && sameSource && same) {
        // A reply or an advance waiting on it stays due.
        final moved = up.copyWith(puzzle: puzzle);
        if (identical(_replyDue, up)) _replyDue = moved;
        if (identical(_advanceDue, up)) _advanceDue = moved;
        _up = moved;
        notifyListeners();
        return;
      }
      if (up != null && sameSource && !_holds(up.puzzle)) {
        unawaited(next());
        return;
      }
      return _putUp(puzzle);
    }
    if (_up == null) return;
    // A mode switch can replace the document before putDown runs.
    _setDown();
    notifyListeners();
  }

  /// Whether the set on the board still has [puzzle]. Positions are compared,
  /// not headers: one written by hand may leave its move counters out.
  bool _holds(Puzzle puzzle) => (_session.chapter?.lines ?? const []).any(
    (line) => line.tree?.rootFen == puzzle.fen,
  );

  /// Whether [a] and [b] ask the same thing: another puzzle can be set at
  /// the same position, and the answer tells them apart.
  static bool _same(Puzzle a, Puzzle b) =>
      a.fen == b.fen && listEquals(a.answer, b.answer);

  /// The puzzle the session has at [game] of the set, or null.
  Puzzle? _puzzleShown(int? game) {
    final lines = _set.isOpen ? _session.chapter?.lines : null;
    if (game == null || lines == null || game >= lines.length) return null;
    return puzzleOf(lines[game], game);
  }

  void _putUp(Puzzle puzzle) {
    _cancelTimers();
    _stopChecking();
    final left = switch (_left) {
      final left? when _same(left.up.puzzle, puzzle) => left,
      _ => null,
    };
    _left = null;
    _finished = null;
    final up = left == null
        ? PuzzleUp.start(
            puzzle,
            at: _now(),
            decided: _run?.outcomes[puzzle.fen],
          )
        : left.up.copyWith(
            puzzle: puzzle,
            // The time it was put down for is none of the solver's.
            startedAt: left.up.startedAt.add(_now().difference(left.at)),
          );
    _up = up;
    _run = _run?.shown(puzzle.fen);
    _session.showOnlyTo(up.finished ? null : up.frontier);
    if (left != null) _putBack(up, left);
    // The engine would read the answer out; the user turns it back on.
    if (!up.finished && _analysis.enabled) unawaited(_analysis.disable());
    _lookForAnswers();
    notifyListeners();
  }

  /// The board, the reply still owed and the other answer accepted, as
  /// they were when [up] was put down. A solve seen before does not bring
  /// the next puzzle up: the user came back to this one.
  void _putBack(PuzzleUp up, _Left left) {
    _session.cursor.goTo(left.cursor);
    if (up.waiting) {
      _replyDue = up;
      _armReply();
    }
    if (left.alternative case final move?) {
      _alternativeMove = move;
      if (left.cursor == up.frontier) _showAlternative(move);
    }
  }

  /// Writes the first attempt at [up]'s puzzle into its game, and counts it
  /// in the run. A puzzle already decided, or whose answer was shown first,
  /// has had its attempt: nothing more is written.
  void _record(PuzzleUp up, Outcome outcome) {
    final run = _run;
    if (run == null || !run.counts(up.puzzle.fen)) return;
    final took = _now().difference(up.startedAt).inMilliseconds / 1000;
    _run = run.decided(up.puzzle.fen, outcome, took);
    final refusal = _session.apply(
      (set) => recordAttempt(
        set,
        index: up.puzzle.index,
        fen: up.puzzle.fen,
        solved: outcome == Outcome.solved,
        seconds: took,
        now: _now(),
      ),
    );
    _up = (_up ?? up).copyWith(decided: outcome, saveProblem: () => refusal);
  }

  void _armReply() {
    final target = _replyDue;
    if (_disposed || _suspended || target == null) return;
    if (!identical(_up, target)) {
      _replyDue = null;
      return;
    }
    _replyTimer = Timer(replyDelay, () {
      _replyTimer = null;
      // Read when it fires: the puzzle can have moved to another index.
      final due = _replyDue;
      _replyDue = null;
      if (!_disposed && !_suspended && due != null && identical(_up, due)) {
        _reply();
      }
    });
  }

  void _armAdvance() {
    final target = _advanceDue;
    if (_disposed || _suspended || target == null) return;
    if (!autoAdvance || !identical(_up, target)) {
      _advanceDue = null;
      return;
    }
    _advanceTimer = Timer(advanceDelay, () {
      _advanceTimer = null;
      final due = _advanceDue;
      _advanceDue = null;
      if (!_disposed &&
          !_suspended &&
          autoAdvance &&
          due != null &&
          identical(_up, due)) {
        unawaited(next());
      }
    });
  }

  void _cancelTimers({bool keepAccepted = false}) {
    if (!keepAccepted || _tried != null) _withdraw();
    _stopTimers();
    _replyDue = null;
    _advanceDue = null;
  }

  void _stopTimers() {
    _replyTimer?.cancel();
    _replyTimer = null;
    _advanceTimer?.cancel();
    _advanceTimer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimers();
    _stopChecking();
    _session.removeListener(_documentChanged);
    _session.anyChange.removeListener(_positionChanged);
    _analysis.removeListener(_analysisChanged);
    board.dispose();
    super.dispose();
  }
}

/// A puzzle put down: how far it was, the move the board was on, the other
/// answer that had been accepted, and when.
typedef _Left = ({
  PuzzleUp up,
  NodePath cursor,
  PvMove? alternative,
  DateTime at,
});
